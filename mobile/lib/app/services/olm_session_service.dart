import 'dart:math';

import 'package:flutter/foundation.dart';
// ignore: depend_on_referenced_packages
import 'package:vodozemac/vodozemac.dart';

import '../models/public_key_bundle.dart';
import 'crypto_account_service.dart';
import 'secure_vault_service.dart';

/// Phase 4C — Genuine 1:1 Olm Session Establishment & Lifecycle Management Service.
///
/// Responsibilities:
/// - Outbound Olm session establishment using recipient's authenticated Curve25519
///   identity key and signed prekey (OTK or Fallback key).
/// - Inbound Olm PreKeyMessage processing using the local Vodozemac account,
///   establishing the inbound Olm session and decrypting initial content.
/// - Encrypted session persistence using hardware-backed [SecureVaultService]
///   and native Vodozemac encrypted pickles with 32-byte AES keys.
/// - In-memory session tracking, lookup, restoration, and eviction on logout.
/// - Strict context isolation scoped to (currentUserId, currentDeviceId, remoteUserId, remoteDeviceId).
///
/// Security Invariants:
/// - NEVER establishes an outbound session with an unsigned or unverified prekey.
/// - NEVER establishes a session when the recipient identity fails bundle verification.
/// - NEVER silently accepts a changed identity without TOFU verification.
/// - NEVER persists plaintext session data or leaks raw private keys.
/// - NEVER allows User B to restore or access User A's sessions on the same device.
///
/// REVOCATION LIMITATION (Phase 4D concern):
/// Backend device revocation prevents new outbound sessions to revoked devices
/// (OTK claim is blocked by requireActiveDevice middleware). However, Olm sessions
/// that were established BEFORE a device was revoked remain in [SecureVaultService]
/// and are NOT automatically invalidated by Phase 4C. Session invalidation on
/// revocation requires explicit out-of-band signaling (Phase 4D scope).
class OlmSessionService {
  OlmSessionService._({
    CryptoAccountService? cryptoAccountService,
    SecureVaultService? vault,
  })  : _cryptoAccount = cryptoAccountService ?? CryptoAccountService.instance,
        _vault = vault ?? SecureVaultService.instance;

  static final OlmSessionService instance = OlmSessionService._();

  /// Visible for testing to inject mock vault or account service.
  factory OlmSessionService.withDependencies({
    CryptoAccountService? cryptoAccountService,
    SecureVaultService? vault,
  }) {
    return OlmSessionService._(
      cryptoAccountService: cryptoAccountService,
      vault: vault,
    );
  }

  final CryptoAccountService _cryptoAccount;
  final SecureVaultService _vault;

  /// In-memory cache of active sessions.
  /// Key format: length-prefixed canonical `(currentUserId, currentDeviceId, remoteUserId, remoteDeviceId)`
  final Map<String, Session> _sessionCache = {};

  // ── Cache Key Builder ──────────────────────────────────────────────────────

  String _cacheKey({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) {
    return '${currentUserId.length}:$currentUserId|${currentDeviceId.length}:$currentDeviceId|${remoteUserId.length}:$remoteUserId|${remoteDeviceId.length}:$remoteDeviceId';
  }

  // ── Outbound Session Establishment ─────────────────────────────────────────

  /// Establishes a genuine outbound Olm session with a remote device.
  ///
  /// Steps:
  /// 1. Verifies that the local cryptographic account is ready.
  /// 2. Validates recipient context and key bundle format.
  /// 3. Authenticates the recipient's identity bundle signature.
  /// 4. Authenticates the prekey signature (OTK or Fallback key).
  /// 5. Validates TOFU (Trust-On-First-Use) identity key consistency.
  /// 6. Invokes native Vodozemac `createOutboundSession`.
  /// 7. Generates a random 32-byte AES key and pickles the session.
  /// 8. Persists the encrypted pickle, pickle key, and metadata in [SecureVaultService].
  /// 9. Adds the session to the in-memory cache and returns it.
  ///
  /// Throws [OlmSessionSecurityException] on invalid signatures, identity mismatch, or missing prekeys.
  /// Throws [CryptoAccountNotReadyException] if local account is not loaded.
  Future<Session> createOutboundSession({
    required String currentUserId,
    required String currentDeviceId,
    required String recipientUserId,
    required String recipientDeviceId,
    required PublicKeyBundle keyBundle,
  }) async {
    // 1. Verify local account readiness
    if (!_cryptoAccount.isReady) {
      throw const CryptoAccountNotReadyException(
        'Local cryptographic account is not loaded. Call loadOrCreateAccount() first.',
      );
    }

    // 2. Validate recipient context
    if (recipientUserId.trim().isEmpty || recipientDeviceId.trim().isEmpty) {
      throw const OlmSessionSecurityException(
        'Recipient userId and deviceId cannot be empty.',
      );
    }

    if (keyBundle.userId != recipientUserId ||
        keyBundle.deviceId != recipientDeviceId) {
      throw OlmSessionSecurityException(
        'Key bundle target mismatch: bundle has (${keyBundle.userId}, ${keyBundle.deviceId}), '
        'expected ($recipientUserId, $recipientDeviceId).',
      );
    }

    // 3. Authenticate recipient identity bundle signature
    try {
      CryptoAccountService.verifyBundleSignature(
        userId: keyBundle.userId,
        deviceId: keyBundle.deviceId,
        curve25519IdentityKey: keyBundle.identityKeys.curve25519,
        ed25519IdentityKey: keyBundle.identityKeys.ed25519,
        bundleSignature: keyBundle.bundleSignature,
      );
    } catch (e) {
      throw OlmSessionSecurityException(
        'Recipient identity bundle signature verification failed: $e',
      );
    }

    // 4. Authenticate prekey signature (OTK or Fallback)
    final claimedPrekey = keyBundle.claimedOneTimeKey;
    if (claimedPrekey == null) {
      throw const OlmSessionSecurityException(
        'Cannot establish outbound Olm session: claimed prekey is missing.',
      );
    }

    if (claimedPrekey.publicKey.trim().isEmpty ||
        claimedPrekey.signature.trim().isEmpty) {
      throw const OlmSessionSecurityException(
        'Claimed prekey has invalid or empty publicKey or signature.',
      );
    }

    try {
      if (keyBundle.isFallback) {
        CryptoAccountService.verifyFallbackSignature(
          userId: keyBundle.userId,
          deviceId: keyBundle.deviceId,
          ed25519IdentityKey: keyBundle.identityKeys.ed25519,
          keyId: claimedPrekey.keyId,
          publicKey: claimedPrekey.publicKey,
          signature: claimedPrekey.signature,
        );
      } else {
        CryptoAccountService.verifyOtkSignature(
          userId: keyBundle.userId,
          deviceId: keyBundle.deviceId,
          ed25519IdentityKey: keyBundle.identityKeys.ed25519,
          keyId: claimedPrekey.keyId,
          publicKey: claimedPrekey.publicKey,
          signature: claimedPrekey.signature,
        );
      }
    } catch (e) {
      throw OlmSessionSecurityException(
        'Prekey signature verification failed for recipient: $e',
      );
    }

    // 5. Enforce TOFU (Trust-On-First-Use) consistency
    final trustedData = await _vault.readDeviceTrustedIdentity(
      currentUserId: currentUserId,
      targetUserId: recipientUserId,
      targetDeviceId: recipientDeviceId,
    );

    if (trustedData != null) {
      final trusted = TrustedIdentity.fromJson(trustedData);
      if (trusted.curve25519Key != keyBundle.identityKeys.curve25519 ||
          (trusted.ed25519Key.isNotEmpty &&
              trusted.ed25519Key != keyBundle.identityKeys.ed25519)) {
        throw OlmSessionSecurityException(
          'SECURITY ALERT: Identity key changed for user $recipientUserId! '
          'Expected Ed25519: ${trusted.ed25519Key}, got: ${keyBundle.identityKeys.ed25519}.',
        );
      }
      // If earlier TOFU was Curve25519-only (inbound without verified Ed25519),
      // upgrade the record now that we have a cryptographically verified bundle.
      if (trusted.ed25519Key.isEmpty) {
        final upgraded = TrustedIdentity(
          userId: trusted.userId,
          deviceId: trusted.deviceId,
          ed25519Key: keyBundle.identityKeys.ed25519,
          curve25519Key: trusted.curve25519Key,
          firstObservedAt: trusted.firstObservedAt,
          lastVerifiedAt: DateTime.now(),
        );
        await _vault.writeDeviceTrustedIdentity(
          currentUserId: currentUserId,
          targetUserId: recipientUserId,
          targetDeviceId: recipientDeviceId,
          data: upgraded.toJson(),
        );
      }
    } else {
      // First observation: record trust
      final newTrusted = TrustedIdentity(
        userId: recipientUserId,
        deviceId: recipientDeviceId,
        ed25519Key: keyBundle.identityKeys.ed25519,
        curve25519Key: keyBundle.identityKeys.curve25519,
        firstObservedAt: DateTime.now(),
        lastVerifiedAt: DateTime.now(),
      );
      await _vault.writeDeviceTrustedIdentity(
        currentUserId: currentUserId,
        targetUserId: recipientUserId,
        targetDeviceId: recipientDeviceId,
        data: newTrusted.toJson(),
      );
    }

    // 6. Invoke native Vodozemac to create outbound session
    final session = _cryptoAccount.createOutboundSession(
      theirCurve25519IdentityKey: keyBundle.identityKeys.curve25519,
      theirOneTimeKey: claimedPrekey.publicKey,
    );

    // 7 & 8. Persist session encrypted
    await persistSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: recipientDeviceId,
      session: session,
      isOutbound: true,
    );

    // 9. Cache in memory
    final key = _cacheKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: recipientDeviceId,
    );
    _sessionCache[key] = session;

    debugPrint(
      '[OlmSessionService] Outbound Olm session created successfully: '
      'sessionId=${session.sessionId} with remote ($recipientUserId, $recipientDeviceId).',
    );
    return session;
  }

  // ── Inbound PreKeyMessage Processing ───────────────────────────────────────

  /// Processes an inbound Olm PreKeyMessage (messageType == 0).
  ///
  /// PROTOCOL LIMITATION (R1):
  /// Vodozemac's `createInboundSession` natively authenticates [senderCurve25519IdentityKey]
  /// (embedded in the PreKeyMessage wire format), but does NOT expose or verify
  /// [senderEd25519IdentityKey]. Without a separately delivered signed identity bundle
  /// (Phase 4D concern), [senderEd25519IdentityKey] is treated as unverified metadata:
  /// it is checked against any existing TOFU record if supplied, but is NOT
  /// cryptographically authenticated at inbound time and is optional.
  ///
  /// Steps:
  /// 1. Validates message type (must be 0 for PreKeyMessage).
  /// 2. Validates sender context and key formats.
  /// 3. Validates TOFU trust for sender's Curve25519 (and optional Ed25519 if pinned).
  /// 4. Checks if an existing session for this sender can decrypt the message
  ///    (duplicate or replay handling; security/persistence errors are never swallowed).
  /// 5. Invokes native Vodozemac `createInboundSession` on the local account.
  /// 6. Records Curve25519 TOFU if no prior record existed.
  /// 7. Persists new inbound session encrypted in [SecureVaultService].
  /// 8. Caches session in memory and returns [InboundPreKeyResult].
  ///
  /// Throws [OlmSessionInvalidMessageException] if message type is not 0 or ciphertext is corrupt.
  /// Throws [OlmSessionSecurityException] on identity mismatch or untrusted sender.
  Future<InboundPreKeyResult> processInboundPreKeyMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String senderUserId,
    required String senderDeviceId,
    required String senderCurve25519IdentityKey,
    String? senderEd25519IdentityKey,
    required int messageType,
    required String ciphertext,
  }) async {
    // 1. Validate message type
    if (messageType != 0) {
      throw OlmSessionInvalidMessageException(
        'Expected PreKeyMessage (messageType 0), received messageType $messageType.',
      );
    }

    if (ciphertext.trim().isEmpty) {
      throw const OlmSessionInvalidMessageException('PreKeyMessage ciphertext cannot be empty.');
    }

    // 2. Validate sender context
    if (senderUserId.trim().isEmpty || senderDeviceId.trim().isEmpty) {
      throw const OlmSessionSecurityException('Sender userId and deviceId cannot be empty.');
    }

    if (senderCurve25519IdentityKey.trim().isEmpty) {
      throw const OlmSessionSecurityException('Sender Curve25519 identity key cannot be empty.');
    }

    final suppliedEd25519 = senderEd25519IdentityKey?.trim() ?? '';

    // 3. Enforce TOFU trust for sender identity BEFORE session creation
    final trustedData = await _vault.readDeviceTrustedIdentity(
      currentUserId: currentUserId,
      targetUserId: senderUserId,
      targetDeviceId: senderDeviceId,
    );

    if (trustedData != null) {
      final trusted = TrustedIdentity.fromJson(trustedData);
      if (trusted.curve25519Key != senderCurve25519IdentityKey) {
        throw OlmSessionSecurityException(
          'SECURITY ALERT: Sender Curve25519 identity changed for user $senderUserId! '
          'Expected: ${trusted.curve25519Key}, got: $senderCurve25519IdentityKey.',
        );
      }
      if (suppliedEd25519.isNotEmpty &&
          trusted.ed25519Key.isNotEmpty &&
          trusted.ed25519Key != suppliedEd25519) {
        throw OlmSessionSecurityException(
          'SECURITY ALERT: Sender Ed25519 identity changed for user $senderUserId! '
          'Expected Ed25519: ${trusted.ed25519Key}, got: $suppliedEd25519.',
        );
      }
    }

    // 4. Duplicate inbound message check:
    // If we already have a session for this sender device, check if it can decrypt
    final existingSession = await getSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: senderUserId,
      remoteDeviceId: senderDeviceId,
    );

    if (existingSession != null) {
      try {
        final decrypted = existingSession.decrypt(
          messageType: messageType,
          ciphertext: ciphertext,
        );
        // Persist session advancement
        await persistSession(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          remoteUserId: senderUserId,
          remoteDeviceId: senderDeviceId,
          session: existingSession,
          isOutbound: false,
        );
        return InboundPreKeyResult(
          session: existingSession,
          plaintext: decrypted,
          sessionId: existingSession.sessionId,
        );
      } catch (e) {
        if (e is OlmSessionSecurityException ||
            e is OlmSessionPersistenceException) {
          rethrow;
        }
        // Only native Vodozemac decryption failures permit new-session fallthrough
      }
    }

    // 5. Create inbound session using native Vodozemac
    // (Vodozemac natively authenticates senderCurve25519IdentityKey against the PreKeyMessage)
    try {
      final result = await _cryptoAccount.createInboundSession(
        theirCurve25519IdentityKey: senderCurve25519IdentityKey,
        preKeyMessageBase64: ciphertext,
        userId: currentUserId,
        deviceId: currentDeviceId,
      );

      final session = result.session;
      final plaintext = result.plaintext;

      // 6. Record TOFU after native Curve25519 authentication succeeds (if no prior record)
      if (trustedData == null) {
        // Note: if suppliedEd25519 is provided, it is recorded as unverified TOFU metadata;
        // if omitted, a Curve25519-only TOFU record (ed25519Key: '') is stored.
        final newTrusted = TrustedIdentity(
          userId: senderUserId,
          deviceId: senderDeviceId,
          ed25519Key: suppliedEd25519,
          curve25519Key: senderCurve25519IdentityKey,
          firstObservedAt: DateTime.now(),
          lastVerifiedAt: DateTime.now(),
        );
        await _vault.writeDeviceTrustedIdentity(
          currentUserId: currentUserId,
          targetUserId: senderUserId,
          targetDeviceId: senderDeviceId,
          data: newTrusted.toJson(),
        );
      }

      // 6. Persist new inbound session
      await persistSession(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: senderUserId,
        remoteDeviceId: senderDeviceId,
        session: session,
        isOutbound: false,
      );

      // 7. Update in-memory cache
      final key = _cacheKey(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: senderUserId,
        remoteDeviceId: senderDeviceId,
      );
      _sessionCache[key] = session;

      debugPrint(
        '[OlmSessionService] Inbound Olm session created successfully: '
        'sessionId=${session.sessionId} from sender ($senderUserId, $senderDeviceId).',
      );

      return InboundPreKeyResult(
        session: session,
        plaintext: plaintext,
        sessionId: session.sessionId,
      );
    } catch (e) {
      if (e is OlmSessionSecurityException ||
          e is OlmSessionInvalidMessageException ||
          e is OlmSessionPersistenceException) {
        rethrow;
      }
      throw OlmSessionInvalidMessageException(
        'Failed to process inbound PreKeyMessage with native Vodozemac: $e',
      );
    }
  }

  // ── Session Lookup & Restoration ───────────────────────────────────────────

  /// Look up an active Olm session for a specific remote device.
  ///
  /// Checks the in-memory cache first; if not found, attempts to restore
  /// from hardware-backed encrypted storage [SecureVaultService].
  ///
  /// Returns null if no session exists for the device pair.
  /// Throws [OlmSessionPersistenceException] if stored pickle is corrupt.
  Future<Session?> getSession({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    final key = _cacheKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );

    // 1. In-memory cache hit
    if (_sessionCache.containsKey(key)) {
      return _sessionCache[key];
    }

    // 2. Storage lookup
    final pickle = await _vault.readOlmSessionPickle(
      userId: currentUserId,
      deviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    final pickleKey = await _vault.readOlmSessionPickleKey(
      userId: currentUserId,
      deviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );

    // Detect inconsistent/orphaned state (pickle without key or key without pickle)
    if ((pickle == null) != (pickleKey == null)) {
      debugPrint(
        '[OlmSessionService] Warning: inconsistent session storage for '
        '($remoteUserId, $remoteDeviceId); cleaning up orphaned artifacts.',
      );
      await _vault.deleteOlmSessionAll(
        userId: currentUserId,
        deviceId: currentDeviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      return null;
    }

    if (pickle == null || pickleKey == null) {
      return null;
    }

    final metadata = await _vault.readOlmSessionMetadata(
      userId: currentUserId,
      deviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    if (metadata == null) {
      debugPrint(
        '[OlmSessionService] Warning: Olm session metadata missing for '
        '($remoteUserId, $remoteDeviceId); restoring from encrypted pickle.',
      );
    }

    // 3. Restore native Session from encrypted pickle
    try {
      final session = Session.fromPickleEncrypted(
        pickle: pickle,
        pickleKey: pickleKey,
      );
      _sessionCache[key] = session;
      return session;
    } catch (e) {
      throw OlmSessionPersistenceException(
        'Failed to restore Olm session from encrypted pickle for remote device '
        '($remoteUserId, $remoteDeviceId): $e',
      );
    }
  }

  /// Checks whether an Olm session exists for the target device.
  Future<bool> hasSession({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    final session = await getSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    return session != null;
  }

  // ── Session Persistence ────────────────────────────────────────────────────

  /// Persists a session's encrypted pickle, AES pickle key, and metadata to storage.
  ///
  /// Cleans up newly generated pickle keys if pickle or metadata persistence fails
  /// to prevent orphaned key material in storage.
  Future<void> persistSession({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Session session,
    bool isOutbound = true,
  }) async {
    var keyWasNew = false;
    try {
      // 1. Retrieve or generate a 32-byte AES pickle key for this session
      var pickleKey = await _vault.readOlmSessionPickleKey(
        userId: currentUserId,
        deviceId: currentDeviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );

      if (pickleKey == null) {
        keyWasNew = true;
        pickleKey = _generatePickleKey();
        await _vault.writeOlmSessionPickleKey(
          userId: currentUserId,
          deviceId: currentDeviceId,
          remoteUserId: remoteUserId,
          remoteDeviceId: remoteDeviceId,
          pickleKey: pickleKey,
        );
      }

      // 2. Encrypt session into native pickle
      final pickle = session.toPickleEncrypted(pickleKey);
      await _vault.writeOlmSessionPickle(
        userId: currentUserId,
        deviceId: currentDeviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
        pickle: pickle,
      );

      // 3. Write metadata
      final metadata = {
        'sessionId': session.sessionId,
        'remoteUserId': remoteUserId,
        'remoteDeviceId': remoteDeviceId,
        'isOutbound': isOutbound,
        'hasReceivedMessage': session.hasReceivedMessage,
        'updatedAt': DateTime.now().toIso8601String(),
      };
      await _vault.writeOlmSessionMetadata(
        userId: currentUserId,
        deviceId: currentDeviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
        metadata: metadata,
      );
    } catch (e) {
      if (keyWasNew) {
        try {
          await _vault.deleteOlmSessionPickleKey(
            userId: currentUserId,
            deviceId: currentDeviceId,
            remoteUserId: remoteUserId,
            remoteDeviceId: remoteDeviceId,
          );
        } catch (_) {
          // Best-effort cleanup; preserve original persistence error
        }
      }
      throw OlmSessionPersistenceException(
        'Failed to persist Olm session: $e',
      );
    }
  }

  /// Deletes a session from both in-memory cache and persistent storage.
  Future<void> deleteSession({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    final key = _cacheKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    _sessionCache.remove(key);

    await _vault.deleteOlmSessionAll(
      userId: currentUserId,
      deviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
  }

  /// Evicts a single session from the in-memory cache without deleting
  /// persisted storage. Used when ratchet state in memory may have diverged
  /// from persisted state (e.g. after a persistence failure).
  void evictInMemorySession({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) {
    final key = _cacheKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    _sessionCache.remove(key);
  }

  /// Clears in-memory session cache (used on user logout).
  ///
  /// Does NOT delete persistent storage; accounts and sessions remain in vault.
  void clearInMemorySessions() {
    _sessionCache.clear();
    debugPrint('[OlmSessionService] In-memory session cache cleared.');
  }

  // ── Internal Helpers ───────────────────────────────────────────────────────

  Uint8List _generatePickleKey() {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => rng.nextInt(256)));
  }
}

// ── Models & Result Types ──────────────────────────────────────────────────

/// Result of successfully processing an inbound PreKeyMessage.
class InboundPreKeyResult {
  const InboundPreKeyResult({
    required this.session,
    required this.plaintext,
    required this.sessionId,
  });

  /// The established inbound Olm session.
  final Session session;

  /// The decrypted plaintext from the initial PreKeyMessage.
  final String plaintext;

  /// Unique session identifier from Vodozemac.
  final String sessionId;
}

// ── Exceptions ─────────────────────────────────────────────────────────────

/// Thrown when an Olm session operation violates cryptographic or trust invariants.
class OlmSessionSecurityException implements Exception {
  const OlmSessionSecurityException(this.message);
  final String message;
  @override
  String toString() => 'OlmSessionSecurityException: $message';
}

/// Thrown when an inbound message is malformed, has invalid type, or fails decryption.
class OlmSessionInvalidMessageException implements Exception {
  const OlmSessionInvalidMessageException(this.message);
  final String message;
  @override
  String toString() => 'OlmSessionInvalidMessageException: $message';
}

/// Thrown when session pickling, restoration, or storage fails.
class OlmSessionPersistenceException implements Exception {
  const OlmSessionPersistenceException(this.message);
  final String message;
  @override
  String toString() => 'OlmSessionPersistenceException: $message';
}

/// Thrown when an expected session cannot be found.
class OlmSessionNotFoundException implements Exception {
  const OlmSessionNotFoundException(this.message);
  final String message;
  @override
  String toString() => 'OlmSessionNotFoundException: $message';
}
