// ignore_for_file: depend_on_referenced_packages

import '../models/identity_verification.dart';
import '../models/public_key_bundle.dart';
import 'crypto_account_service.dart';
import 'identity_fingerprint_service.dart';
import 'key_sync_service.dart';
import 'secure_vault_service.dart';

/// Exceptions for identity verification operations.
class IdentityVerificationException implements Exception {
  const IdentityVerificationException(this.message);
  final String message;
  @override
  String toString() => 'IdentityVerificationException: $message';
}

class VerificationSignatureException extends IdentityVerificationException {
  const VerificationSignatureException(super.message);
}

class VerificationFingerprintMismatchException extends IdentityVerificationException {
  const VerificationFingerprintMismatchException(super.message);
}

class VerificationUserMismatchException extends IdentityVerificationException {
  const VerificationUserMismatchException(super.message);
}

class VerificationIdentityMismatchException extends IdentityVerificationException {
  const VerificationIdentityMismatchException({
    required this.targetUserId,
    required this.expectedEd25519,
    required this.scannedEd25519,
    required this.expectedCurve25519,
    required this.scannedCurve25519,
  }) : super(
          'Security Mismatch: The presented cryptographic keys for user $targetUserId '
          'do not match the previously trusted or pinned keys!',
        );

  final String targetUserId;
  final String expectedEd25519;
  final String scannedEd25519;
  final String expectedCurve25519;
  final String scannedCurve25519;
}

/// Phase 4H — Cryptographic Identity Verification Service.
///
/// Responsibilities:
/// - Generates verifiable local QR payloads containing strictly public identity keys and signatures.
/// - Scans, parses, and cryptographically validates remote QR payloads.
/// - Verifies Ed25519 bundle signatures and SHA-256 fingerprints.
/// - Prevents cross-user and cross-device impersonation attacks.
/// - Detects identity key changes and rejects overwriting without security alerts.
/// - Manages user/device-scoped verified identity persistence in [SecureVaultService].
/// - Invalidates prior verification upon identity key changes.
class IdentityVerificationService {
  IdentityVerificationService({
    CryptoAccountService? accountService,
    SecureVaultService? vault,
    KeySyncService? keySyncService,
  })  : _account = accountService ?? CryptoAccountService.instance,
        _vault = vault ?? SecureVaultService.instance,
        _keySync = keySyncService ?? KeySyncService.instance;

  static final IdentityVerificationService instance = IdentityVerificationService();

  final CryptoAccountService _account;
  final SecureVaultService _vault;
  final KeySyncService _keySync;

  // ── Own QR Payload Generation ──────────────────────────────────────────────

  /// Generates the local user's verifiable QR identity payload.
  ///
  /// Contains ONLY public identity keys, Ed25519 bundle signature, SHA-256 fingerprint,
  /// and user/device context. Excludes any private or sensitive data.
  Future<VerificationQrPayload> generateOwnVerificationQrPayload({
    required String userId,
    required String deviceId,
  }) async {
    final curveKey = _account.curve25519IdentityKey;
    final edKey = _account.ed25519IdentityKey;

    if (curveKey == null || edKey == null) {
      throw const IdentityVerificationException(
        'Cannot generate verification QR: cryptographic account is not initialized.',
      );
    }

    // 1. Cryptographically sign the identity statement using Ed25519 key
    final bundleSignature = _account.signIdentityBundle(
      userId: userId,
      deviceId: deviceId,
    );

    // 2. Compute canonical SHA-256 fingerprint
    final fingerprint = IdentityFingerprintService.computeDeviceFingerprint(
      userId: userId,
      deviceId: deviceId,
      curve25519Key: curveKey,
      ed25519Key: edKey,
    );

    return VerificationQrPayload(
      version: VerificationQrPayload.currentVersion,
      userId: userId,
      deviceId: deviceId,
      curve25519Key: curveKey,
      ed25519Key: edKey,
      bundleSignature: bundleSignature,
      fingerprint: fingerprint,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
  }

  // ── Scanned QR Verification ────────────────────────────────────────────────

  /// Validates a scanned or imported remote QR payload and establishes verified trust.
  ///
  /// Validation steps:
  /// 1. Parse JSON payload; validate version and type.
  /// 2. Enforce user and device context binding against expected target.
  /// 3. Verify Ed25519 cryptographic signature binding identity keys to user and device.
  /// 4. Verify canonical SHA-256 fingerprint matching the public keys and context.
  /// 5. Check against existing trusted/pinned TOFU identity in secure vault:
  ///    - If previously observed keys do NOT match scanned keys: THROW [VerificationIdentityMismatchException].
  ///      NEVER overwrite an identity after a mismatch without explicit security intervention.
  /// 6. Persist verified record securely in [SecureVaultService].
  Future<VerifiedIdentityRecord> verifyScannedQrPayload({
    required String currentUserId,
    required String expectedTargetUserId,
    required String expectedTargetDeviceId,
    required String rawQrData,
  }) async {
    // 1. Parse and validate structure
    final payload = VerificationQrPayload.fromEncodedString(rawQrData);

    // 2. Enforce user context binding
    if (payload.userId != expectedTargetUserId) {
      throw VerificationUserMismatchException(
        'Scanned QR belongs to user ${payload.userId}, but current chat is with $expectedTargetUserId.',
      );
    }
    if (payload.deviceId != expectedTargetDeviceId) {
      throw VerificationUserMismatchException(
        'Scanned QR belongs to device ${payload.deviceId}, but current chat is with $expectedTargetDeviceId.',
      );
    }

    // 3. Cryptographically verify Ed25519 bundle signature
    try {
      CryptoAccountService.verifyBundleSignature(
        userId: payload.userId,
        deviceId: payload.deviceId,
        curve25519IdentityKey: payload.curve25519Key,
        ed25519IdentityKey: payload.ed25519Key,
        bundleSignature: payload.bundleSignature,
      );
    } catch (e) {
      throw VerificationSignatureException(
        'Cryptographic bundle signature verification failed for scanned identity: $e',
      );
    }

    // 4. Verify canonical fingerprint
    final expectedFingerprint = IdentityFingerprintService.computeDeviceFingerprint(
      userId: payload.userId,
      deviceId: payload.deviceId,
      curve25519Key: payload.curve25519Key,
      ed25519Key: payload.ed25519Key,
    );

    if (!IdentityFingerprintService.constantTimeEquals(
      payload.fingerprint,
      expectedFingerprint,
    )) {
      throw const VerificationFingerprintMismatchException(
        'Fingerprint in QR payload does not match the computed cryptographic hash.',
      );
    }

    // 5. Compare against existing TOFU identity in vault
    final existingTofuData =
        await _vault.readTrustedIdentity(currentUserId, expectedTargetUserId);
    if (existingTofuData != null) {
      final existingTofu = TrustedIdentity.fromJson(existingTofuData);
      if (existingTofu.ed25519Key != payload.ed25519Key ||
          existingTofu.curve25519Key != payload.curve25519Key) {
        // Critical identity change detected!
        throw VerificationIdentityMismatchException(
          targetUserId: expectedTargetUserId,
          expectedEd25519: existingTofu.ed25519Key,
          scannedEd25519: payload.ed25519Key,
          expectedCurve25519: existingTofu.curve25519Key,
          scannedCurve25519: payload.curve25519Key,
        );
      }
    }

    // 6. Persist verified record securely
    final verifiedRecord = VerifiedIdentityRecord(
      currentUserId: currentUserId,
      targetUserId: payload.userId,
      targetDeviceId: payload.deviceId,
      ed25519Key: payload.ed25519Key,
      curve25519Key: payload.curve25519Key,
      fingerprint: expectedFingerprint,
      verifiedAt: DateTime.now().toUtc(),
      verificationMethod: 'qr_scan',
    );

    await _vault.writeVerifiedIdentity(
      currentUserId,
      expectedTargetUserId,
      verifiedRecord.toJson(),
    );

    // Also ensure TOFU record exists / is updated
    await _vault.writeTrustedIdentity(
      currentUserId,
      expectedTargetUserId,
      TrustedIdentity(
        userId: payload.userId,
        deviceId: payload.deviceId,
        ed25519Key: payload.ed25519Key,
        curve25519Key: payload.curve25519Key,
        firstObservedAt: DateTime.now().toUtc(),
        lastVerifiedAt: DateTime.now().toUtc(),
      ).toJson(),
    );

    return verifiedRecord;
  }

  // ── Manual Safety Number Verification ───────────────────────────────────────

  /// Establishes verified trust after manual out-of-band safety number comparison.
  /// Requires explicit user confirmation.
  Future<VerifiedIdentityRecord> verifySafetyNumberManually({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required String targetEd25519Key,
    required String targetCurve25519Key,
  }) async {
    // Check for mismatch against existing TOFU identity
    final existingTofuData =
        await _vault.readTrustedIdentity(currentUserId, targetUserId);
    if (existingTofuData != null) {
      final existingTofu = TrustedIdentity.fromJson(existingTofuData);
      if (existingTofu.ed25519Key != targetEd25519Key ||
          existingTofu.curve25519Key != targetCurve25519Key) {
        throw VerificationIdentityMismatchException(
          targetUserId: targetUserId,
          expectedEd25519: existingTofu.ed25519Key,
          scannedEd25519: targetEd25519Key,
          expectedCurve25519: existingTofu.curve25519Key,
          scannedCurve25519: targetCurve25519Key,
        );
      }
    }

    final fingerprint = IdentityFingerprintService.computeDeviceFingerprint(
      userId: targetUserId,
      deviceId: targetDeviceId,
      curve25519Key: targetCurve25519Key,
      ed25519Key: targetEd25519Key,
    );

    final verifiedRecord = VerifiedIdentityRecord(
      currentUserId: currentUserId,
      targetUserId: targetUserId,
      targetDeviceId: targetDeviceId,
      ed25519Key: targetEd25519Key,
      curve25519Key: targetCurve25519Key,
      fingerprint: fingerprint,
      verifiedAt: DateTime.now().toUtc(),
      verificationMethod: 'manual_fingerprint',
    );

    await _vault.writeVerifiedIdentity(
      currentUserId,
      targetUserId,
      verifiedRecord.toJson(),
    );

    // Also ensure TOFU record exists / is updated
    await _vault.writeTrustedIdentity(
      currentUserId,
      targetUserId,
      TrustedIdentity(
        userId: targetUserId,
        deviceId: targetDeviceId,
        ed25519Key: targetEd25519Key,
        curve25519Key: targetCurve25519Key,
        firstObservedAt: DateTime.now().toUtc(),
        lastVerifiedAt: DateTime.now().toUtc(),
      ).toJson(),
    );

    return verifiedRecord;
  }

  // ── Verification State Resolution ──────────────────────────────────────────

  /// Resolves the comprehensive cryptographic verification state for a conversation.
  ///
  /// Evaluates:
  /// - Current local device fingerprint.
  /// - Known remote public keys (from TOFU vault or key sync).
  /// - Combined commutative Safety Number.
  /// - Trust state: [IdentityTrustState.verified], [IdentityTrustState.unverified],
  ///   or [IdentityTrustState.identityChanged].
  Future<IdentityVerificationInfo> getVerificationInfo({
    required String currentUserId,
    required String currentDeviceId,
    required String targetUserId,
    required String targetDeviceId,
    String? token,
  }) async {
    final localCurve = _account.curve25519IdentityKey;
    final localEd = _account.ed25519IdentityKey;

    if (localCurve == null || localEd == null) {
      return IdentityVerificationInfo(
        currentUserId: currentUserId,
        targetUserId: targetUserId,
        targetDeviceId: targetDeviceId,
        trustState: IdentityTrustState.unavailable,
        localFingerprint: '',
        errorMessage: 'Local cryptographic account is not ready.',
      );
    }

    final localFingerprint = IdentityFingerprintService.computeDeviceFingerprint(
      userId: currentUserId,
      deviceId: currentDeviceId,
      curve25519Key: localCurve,
      ed25519Key: localEd,
    );

    // 1. Resolve remote keys from vault (TOFU) or network
    String? remoteEd;
    String? remoteCurve;

    final tofuData = await _vault.readTrustedIdentity(currentUserId, targetUserId);
    if (tofuData != null) {
      final tofu = TrustedIdentity.fromJson(tofuData);
      remoteEd = tofu.ed25519Key;
      remoteCurve = tofu.curve25519Key;
    }

    // If keys not in local vault and token available, query backend non-destructively
    if ((remoteEd == null || remoteCurve == null) && token != null) {
      try {
        final identity = await _keySync.getDeviceIdentity(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          targetDeviceId: targetDeviceId,
          token: token,
        );
        remoteEd = identity.identityKeys.ed25519;
        remoteCurve = identity.identityKeys.curve25519;
      } catch (_) {}
    }

    // 2. Read persistent verified record (if any)
    final verifiedData = await _vault.readVerifiedIdentity(currentUserId, targetUserId);
    VerifiedIdentityRecord? verifiedRecord;
    if (verifiedData != null) {
      try {
        verifiedRecord = VerifiedIdentityRecord.fromJson(verifiedData);
      } catch (_) {}
    }

    if ((remoteEd == null || remoteCurve == null) && verifiedRecord != null) {
      remoteEd = verifiedRecord.ed25519Key;
      remoteCurve = verifiedRecord.curve25519Key;
    }

    if (remoteEd == null || remoteCurve == null) {
      return IdentityVerificationInfo(
        currentUserId: currentUserId,
        targetUserId: targetUserId,
        targetDeviceId: targetDeviceId,
        trustState: IdentityTrustState.unverified,
        localFingerprint: localFingerprint,
      );
    }

    final remoteFingerprint = IdentityFingerprintService.computeDeviceFingerprint(
      userId: targetUserId,
      deviceId: targetDeviceId,
      curve25519Key: remoteCurve,
      ed25519Key: remoteEd,
    );

    final combinedSafetyNumber = IdentityFingerprintService.computeCombinedSafetyDigest(
      userA: currentUserId,
      deviceA: currentDeviceId,
      curveA: localCurve,
      edA: localEd,
      userB: targetUserId,
      deviceB: targetDeviceId,
      curveB: remoteCurve,
      edB: remoteEd,
    );

    // 3. Determine trust state
    IdentityTrustState state;
    String? expectedEd;
    String? presentedEd;

    if (verifiedRecord != null) {
      // If verified record exists, check if keys still match!
      if (verifiedRecord.ed25519Key == remoteEd &&
          verifiedRecord.curve25519Key == remoteCurve) {
        state = IdentityTrustState.verified;
      } else {
        // Identity key changed after verification! Invalidation!
        state = IdentityTrustState.identityChanged;
        expectedEd = verifiedRecord.ed25519Key;
        presentedEd = remoteEd;
      }
    } else {
      // No verified record: Default TOFU trust is strictly UNVERIFIED
      state = IdentityTrustState.unverified;
    }

    return IdentityVerificationInfo(
      currentUserId: currentUserId,
      targetUserId: targetUserId,
      targetDeviceId: targetDeviceId,
      trustState: state,
      localFingerprint: localFingerprint,
      remoteFingerprint: remoteFingerprint,
      combinedSafetyNumber: combinedSafetyNumber,
      verifiedRecord: verifiedRecord,
      expectedEd25519Key: expectedEd,
      presentedEd25519Key: presentedEd,
    );
  }

  // ── Invalidation / Reset ───────────────────────────────────────────────────

  /// Explicitly un-verifies an identity or resets trust state.
  Future<void> unverifyIdentity({
    required String currentUserId,
    required String targetUserId,
  }) async {
    await _vault.deleteVerifiedIdentity(currentUserId, targetUserId);
  }
}
