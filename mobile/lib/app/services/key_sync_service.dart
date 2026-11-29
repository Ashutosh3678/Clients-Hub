import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/public_key_bundle.dart';
import 'api_config.dart';
import 'api_service.dart';
import 'crypto_account_service.dart';
import 'secure_vault_service.dart';

/// Phase 4B — Client Public Key Registration & Synchronization Service.
///
/// Responsibilities:
/// - Registers the physical device with the backend (strictly 1 active device per user).
/// - Publishes public identity keys, fallback key, and one-time prekeys (OTKs).
/// - Signs the key bundle using the account's Ed25519 signing key.
/// - Checks remaining server-side OTK counts and triggers replenishment when low.
/// - Claims recipient key bundles and non-destructively retrieves device identities.
/// - Cryptographically verifies bundle signatures using Ed25519 public keys.
/// - Enforces Trust-On-First-Use (TOFU) and detects identity key changes.
/// - Rejects revoked devices and prevents silent identity replacement.
///
/// Security Invariants:
/// - NEVER uploads or transmits private keys, pickle keys, or account pickles.
/// - NEVER trusts a server-returned public key without validating format and Ed25519 signature.
/// - NEVER silently overwrites a previously observed identity key for a user.
class KeySyncService {
  KeySyncService({
    http.Client? httpClient,
    CryptoAccountService? cryptoAccountService,
    SecureVaultService? vault,
  })  : _httpClient = httpClient ?? http.Client(),
        _cryptoAccount = cryptoAccountService ?? CryptoAccountService.instance,
        _vault = vault ?? SecureVaultService.instance;

  static final KeySyncService instance = KeySyncService();

  final http.Client _httpClient;
  final CryptoAccountService _cryptoAccount;
  final SecureVaultService _vault;

  static const int defaultOtkBatchSize = 25;
  static const int defaultReplenishmentThreshold = 10;
  static const Duration _timeout = Duration(seconds: 30);

  // ── Device ID Management ───────────────────────────────────────────────────

  /// Retrieve or generate a persistent, unique device identifier for [userId].
  /// Format: `dev_{userId}_{randomHex}` (8 to 128 alphanumeric characters).
  Future<String> getOrCreateDeviceId(String userId) async {
    final existing = await _vault.readCryptoDeviceId(userId);
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final rng = Random.secure();
    final randomHex = List.generate(8, (_) => rng.nextInt(16).toRadixString(16)).join();
    // Clean userId to alphanumeric
    final cleanUid = userId.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
    final newDeviceId = 'dev_${cleanUid}_$randomHex';
    await _vault.writeCryptoDeviceId(userId, newDeviceId);
    return newDeviceId;
  }

  // ── Device Registration ────────────────────────────────────────────────────

  /// Register or update the current device for the authenticated user.
  /// Enforces strictly ONE active messaging device per account.
  Future<Map<String, dynamic>> registerDevice({
    required String userId,
    required String token,
    required String deviceId,
    String platform = 'android',
    String deviceName = 'Mobile Device',
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/devices/register');
    final response = await _httpClient
        .post(
          uri,
          headers: _headers(token: token),
          body: jsonEncode({
            'deviceId': deviceId,
            'platform': platform,
            'deviceName': deviceName,
          }),
        )
        .timeout(_timeout);

    final body = _decodeResponse(response);
    return body;
  }

  // ── Public Key Publishing ──────────────────────────────────────────────────

  /// Publishes or updates the active device's public key bundle.
  ///
  /// Uploads:
  /// - Ed25519 public signing key
  /// - Curve25519 public identity key
  /// - Signed bundle signature binding userId, deviceId, curve25519, and ed25519
  /// - Fallback Curve25519 prekey
  /// - Batch of One-Time Curve25519 Prekeys (OTKs)
  Future<Map<String, dynamic>> publishKeyBundle({
    required String userId,
    required String deviceId,
    required String token,
    int otkCount = defaultOtkBatchSize,
  }) async {
    // 1. Verify crypto account is ready
    final curveKey = _cryptoAccount.curve25519IdentityKey;
    final edKey = _cryptoAccount.ed25519IdentityKey;
    if (curveKey == null || edKey == null) {
      throw const CryptoAccountNotReadyException(
        'CryptoAccountService must have an account ready before publishing keys.',
      );
    }

    // 2. Generate and sign fallback key
    final fbKeyEntry = await _cryptoAccount.generateAndStoreSignedFallbackKey(
      userId: userId,
      deviceId: deviceId,
    );

    // 3. Generate and sign OTKs
    final otksList = await _cryptoAccount.generateAndStoreSignedOneTimeKeys(
      count: otkCount,
      userId: userId,
      deviceId: deviceId,
    );

    // 4. Cryptographically sign the identity bundle statement
    final bundleSignature = _cryptoAccount.signIdentityBundle(
      userId: userId,
      deviceId: deviceId,
    );

    // 5. Publish to backend
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/keys/publish');
    final response = await _httpClient
        .post(
          uri,
          headers: _headers(token: token, deviceId: deviceId),
          body: jsonEncode({
            'identityKeys': {
              'ed25519': edKey,
              'curve25519': curveKey,
            },
            'bundleSignature': bundleSignature,
            'fallbackKey': {
              'keyId': fbKeyEntry['keyId'],
              'publicKey': fbKeyEntry['publicKey'],
              'signature': fbKeyEntry['signature'],
            },
            'oneTimeKeys': otksList,
          }),
        )
        .timeout(_timeout);

    final resBody = _decodeResponse(response);

    // 6. Record last sync state in vault
    await _vault.writeSyncMetadata(userId, deviceId, {
      'lastPublishedAt': DateTime.now().toIso8601String(),
      'publishedOtkCount': otksList.length,
      'hasFallbackKey': true,
    });

    return resBody;
  }

  // ── OTK Count & Replenishment ──────────────────────────────────────────────

  /// Check server-side remaining OTK count and replenish if below [threshold].
  Future<Map<String, dynamic>> checkAndReplenishOneTimeKeys({
    required String userId,
    required String deviceId,
    required String token,
    int threshold = defaultReplenishmentThreshold,
    int batchSize = defaultOtkBatchSize,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/keys/counts');
    final response = await _httpClient
        .get(
          uri,
          headers: _headers(token: token, deviceId: deviceId),
        )
        .timeout(_timeout);

    final resBody = _decodeResponse(response);
    final remaining = resBody['remainingOneTimeKeys'] as int? ?? 0;
    final hasFallback = resBody['hasFallbackKey'] as bool? ?? false;

    bool replenished = false;
    if (remaining < threshold || !hasFallback) {
      debugPrint(
        '[KeySyncService] Low OTKs ($remaining < $threshold). Replenishing $batchSize keys...',
      );
      await publishKeyBundle(
        userId: userId,
        deviceId: deviceId,
        token: token,
        otkCount: batchSize,
      );
      replenished = true;
    }

    return {
      'remainingOneTimeKeys': remaining,
      'hasFallbackKey': hasFallback,
      'replenished': replenished,
    };
  }

  // ── Key Bundle Claiming (for Inbound/Outbound Olm Sessions) ─────────────────

  /// Atomically claim an active key bundle and one-time key for [targetUserId].
  ///
  /// Steps:
  /// 1. Calls backend atomic claim endpoint.
  /// 2. Validates schema and key formats.
  /// 3. Cryptographically verifies Ed25519 bundle signature.
  /// 4. Validates TOFU (Trust-On-First-Use) and detects identity key changes.
  /// 5. Returns validated [PublicKeyBundle].
  Future<PublicKeyBundle> claimKeyBundle({
    required String currentUserId,
    required String currentDeviceId,
    required String targetUserId,
    required String token,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/keys/claim/$targetUserId');
    final response = await _httpClient
        .post(
          uri,
          headers: _headers(token: token, deviceId: currentDeviceId),
          body: jsonEncode({}),
        )
        .timeout(_timeout);

    final resBody = _decodeResponse(response);
    final data = resBody['data'] as Map<String, dynamic>?;
    if (data == null) {
      throw const KeyBundleMalformedException('Server returned empty data payload.');
    }

    final bundle = PublicKeyBundle.fromJson(data);

    // Cryptographic & Format Validations
    _validateKeyFormats(bundle.identityKeys, bundle.claimedOneTimeKey);

    // 1. Verify Ed25519 bundle signature binding identity keys to user and device
    CryptoAccountService.verifyBundleSignature(
      userId: bundle.userId,
      deviceId: bundle.deviceId,
      curve25519IdentityKey: bundle.identityKeys.curve25519,
      ed25519IdentityKey: bundle.identityKeys.ed25519,
      bundleSignature: bundle.bundleSignature,
    );

    // 2. Verify prekey cryptographic signature against the authenticated Ed25519 identity
    if (bundle.claimedOneTimeKey == null) {
      throw const KeyBundleMalformedException(
        'Server returned key bundle without a claimed prekey.',
      );
    }

    final claimedKey = bundle.claimedOneTimeKey!;
    if (bundle.isFallback) {
      CryptoAccountService.verifyFallbackSignature(
        userId: bundle.userId,
        deviceId: bundle.deviceId,
        ed25519IdentityKey: bundle.identityKeys.ed25519,
        keyId: claimedKey.keyId,
        publicKey: claimedKey.publicKey,
        signature: claimedKey.signature,
      );
    } else {
      CryptoAccountService.verifyOtkSignature(
        userId: bundle.userId,
        deviceId: bundle.deviceId,
        ed25519IdentityKey: bundle.identityKeys.ed25519,
        keyId: claimedKey.keyId,
        publicKey: claimedKey.publicKey,
        signature: claimedKey.signature,
      );
    }

    // 3. Verify / Update TOFU Trust
    await _verifyAndRecordTofuTrust(
      currentUserId: currentUserId,
      targetUserId: targetUserId,
      targetDeviceId: bundle.deviceId,
      ed25519Key: bundle.identityKeys.ed25519,
      curve25519Key: bundle.identityKeys.curve25519,
    );

    return bundle;
  }

  // ── Non-Destructive Device Identity Lookup ──────────────────────────────────

  /// Look up a specific device's public identity keys without consuming an OTK.
  /// Used for verifying inbound message senders and Safety Numbers.
  Future<DeviceIdentity> getDeviceIdentity({
    required String currentUserId,
    required String currentDeviceId,
    required String targetDeviceId,
    required String token,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/keys/devices/$targetDeviceId');
    final response = await _httpClient
        .get(
          uri,
          headers: _headers(token: token, deviceId: currentDeviceId),
        )
        .timeout(_timeout);

    final resBody = _decodeResponse(response);
    final data = resBody['data'] as Map<String, dynamic>?;
    if (data == null) {
      throw const KeyBundleMalformedException('Server returned empty data payload.');
    }

    final identity = DeviceIdentity.fromJson(data);

    // Validate formats
    _validateKeyFormats(identity.identityKeys, null);

    // Verify signature
    CryptoAccountService.verifyBundleSignature(
      userId: identity.userId,
      deviceId: identity.deviceId,
      curve25519IdentityKey: identity.identityKeys.curve25519,
      ed25519IdentityKey: identity.identityKeys.ed25519,
      bundleSignature: identity.bundleSignature,
    );

    // Verify / Update TOFU Trust
    await _verifyAndRecordTofuTrust(
      currentUserId: currentUserId,
      targetUserId: identity.userId,
      targetDeviceId: identity.deviceId,
      ed25519Key: identity.identityKeys.ed25519,
      curve25519Key: identity.identityKeys.curve25519,
    );

    return identity;
  }

  // ── Trust-On-First-Use (TOFU) & Identity Change Handling ────────────────────

  /// Explicitly trust a new/changed identity key after out-of-band or UI confirmation.
  Future<void> trustNewIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required String ed25519Key,
    required String curve25519Key,
  }) async {
    final trusted = TrustedIdentity(
      userId: targetUserId,
      deviceId: targetDeviceId,
      ed25519Key: ed25519Key,
      curve25519Key: curve25519Key,
      firstObservedAt: DateTime.now(),
      lastVerifiedAt: DateTime.now(),
    );
    await _vault.writeTrustedIdentity(
      currentUserId,
      targetUserId,
      trusted.toJson(),
    );
    debugPrint(
      '[KeySyncService] Explicitly trusted new identity for user $targetUserId ($targetDeviceId).',
    );
  }

  Future<void> _verifyAndRecordTofuTrust({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required String ed25519Key,
    required String curve25519Key,
  }) async {
    final existingData =
        await _vault.readTrustedIdentity(currentUserId, targetUserId);

    if (existingData == null) {
      // First observation: Trust on First Use (TOFU)
      await trustNewIdentity(
        currentUserId: currentUserId,
        targetUserId: targetUserId,
        targetDeviceId: targetDeviceId,
        ed25519Key: ed25519Key,
        curve25519Key: curve25519Key,
      );
      return;
    }

    final existing = TrustedIdentity.fromJson(existingData);

    // Detect Identity Key Changes!
    if (existing.ed25519Key != ed25519Key ||
        existing.curve25519Key != curve25519Key) {
      debugPrint(
        '[KeySyncService] SECURITY WARNING: Identity key changed for user $targetUserId! '
        'Expected Ed25519: ${existing.ed25519Key}, Got: $ed25519Key.',
      );
      throw IdentityKeyChangedException(
        userId: targetUserId,
        deviceId: targetDeviceId,
        oldEd25519Key: existing.ed25519Key,
        newEd25519Key: ed25519Key,
        oldCurve25519Key: existing.curve25519Key,
        newCurve25519Key: curve25519Key,
      );
    }

    // Still matches: update lastVerifiedAt
    final updated = TrustedIdentity(
      userId: targetUserId,
      deviceId: targetDeviceId,
      ed25519Key: existing.ed25519Key,
      curve25519Key: existing.curve25519Key,
      firstObservedAt: existing.firstObservedAt,
      lastVerifiedAt: DateTime.now(),
    );
    await _vault.writeTrustedIdentity(
      currentUserId,
      targetUserId,
      updated.toJson(),
    );
  }

  // ── Internal Helpers ───────────────────────────────────────────────────────

  Map<String, String> _headers({String? token, String? deviceId}) {
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (deviceId != null && deviceId.isNotEmpty) 'x-device-id': deviceId,
    };
  }

  Map<String, dynamic> _decodeResponse(http.Response response) {
    Map<String, dynamic> payload;
    try {
      payload = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException(
        'Unexpected non-JSON response from server.',
        statusCode: response.statusCode,
      );
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return payload;
    }

    final code = payload['code'] as String? ?? '';
    final message = payload['message'] as String? ?? 'Request failed.';

    if (response.statusCode == 403 &&
        (code == 'DEVICE_REVOKED' || code == 'DEVICE_NOT_FOUND')) {
      throw DeviceRevokedException(message);
    }
    if (response.statusCode == 404 && code == 'NO_ACTIVE_DEVICE') {
      throw NoActiveDeviceException(message);
    }
    if (response.statusCode == 409 && code == 'PREKEYS_EXHAUSTED') {
      throw PrekeysExhaustedException(message);
    }
    if (response.statusCode == 429 || code == 'RATE_LIMIT_EXCEEDED') {
      throw RateLimitExceededException(message);
    }

    throw ApiException(message, statusCode: response.statusCode);
  }

  void _validateKeyFormats(
    DeviceIdentityKeys identityKeys,
    OneTimeKey? otk,
  ) {
    if (identityKeys.ed25519.trim().isEmpty ||
        identityKeys.curve25519.trim().isEmpty) {
      throw const KeyBundleMalformedException('Identity keys cannot be empty.');
    }
    // Verify valid base64 character sets (allowing unpadded standard or url-safe)
    final base64Regex = RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$');
    if (!base64Regex.hasMatch(identityKeys.ed25519.trim()) ||
        !base64Regex.hasMatch(identityKeys.curve25519.trim())) {
      throw const KeyBundleMalformedException('Identity keys must be valid base64.');
    }

    if (otk != null) {
      if (otk.keyId.trim().isEmpty ||
          otk.publicKey.trim().isEmpty ||
          otk.signature.trim().isEmpty) {
        throw const KeyBundleMalformedException(
          'Prekey must include valid non-empty keyId, publicKey, and signature.',
        );
      }
      if (!base64Regex.hasMatch(otk.publicKey.trim()) ||
          !base64Regex.hasMatch(otk.signature.trim())) {
        throw const KeyBundleMalformedException(
          'Prekey and signature must be valid base64 strings.',
        );
      }
    }
  }
}
