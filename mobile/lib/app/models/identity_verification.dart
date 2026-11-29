// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

/// Phase 4H — Cryptographic Identity Verification Trust States.
enum IdentityTrustState {
  /// Identity has been observed / trusted on first use (TOFU), but not yet
  /// independently verified out-of-band.
  unverified,

  /// Identity public keys have been cryptographically and independently verified
  /// by the user via QR scan or safety number comparison.
  verified,

  /// Critical Security Warning: The presented or pinned identity keys for this user
  /// differ from previously observed or verified keys. Previous verification is invalidated.
  identityChanged,

  /// Verification context or keys are not available (e.g. offline, account uninitialized).
  unavailable,
}

/// Phase 4H — Record of an out-of-band verified cryptographic identity.
///
/// Binds strictly to:
/// - Authenticated local user ([currentUserId])
/// - Target remote user ([targetUserId]) and device ([targetDeviceId])
/// - Exact verified public keys ([ed25519Key], [curve25519Key])
/// - Exact verified fingerprint ([fingerprint])
class VerifiedIdentityRecord {
  const VerifiedIdentityRecord({
    required this.currentUserId,
    required this.targetUserId,
    required this.targetDeviceId,
    required this.ed25519Key,
    required this.curve25519Key,
    required this.fingerprint,
    required this.verifiedAt,
    required this.verificationMethod,
  });

  final String currentUserId;
  final String targetUserId;
  final String targetDeviceId;
  final String ed25519Key;
  final String curve25519Key;
  final String fingerprint;
  final DateTime verifiedAt;
  final String verificationMethod; // 'qr_scan' or 'manual_fingerprint'

  Map<String, dynamic> toJson() => {
        'currentUserId': currentUserId,
        'targetUserId': targetUserId,
        'targetDeviceId': targetDeviceId,
        'ed25519Key': ed25519Key,
        'curve25519Key': curve25519Key,
        'fingerprint': fingerprint,
        'verifiedAt': verifiedAt.toUtc().toIso8601String(),
        'verificationMethod': verificationMethod,
      };

  factory VerifiedIdentityRecord.fromJson(Map<String, dynamic> json) {
    final currentUserId = json['currentUserId'] as String? ?? '';
    final targetUserId = json['targetUserId'] as String? ?? '';
    final targetDeviceId = json['targetDeviceId'] as String? ?? '';
    final ed25519Key = json['ed25519Key'] as String? ?? '';
    final curve25519Key = json['curve25519Key'] as String? ?? '';
    final fingerprint = json['fingerprint'] as String? ?? '';
    final verifiedAtStr = json['verifiedAt'] as String? ?? '';
    final verificationMethod = json['verificationMethod'] as String? ?? 'manual_fingerprint';

    if (currentUserId.isEmpty ||
        targetUserId.isEmpty ||
        targetDeviceId.isEmpty ||
        ed25519Key.isEmpty ||
        curve25519Key.isEmpty ||
        fingerprint.isEmpty ||
        verifiedAtStr.isEmpty) {
      throw const FormatException('Malformed VerifiedIdentityRecord: missing required fields.');
    }

    return VerifiedIdentityRecord(
      currentUserId: currentUserId,
      targetUserId: targetUserId,
      targetDeviceId: targetDeviceId,
      ed25519Key: ed25519Key,
      curve25519Key: curve25519Key,
      fingerprint: fingerprint,
      verifiedAt: DateTime.parse(verifiedAtStr).toUtc(),
      verificationMethod: verificationMethod,
    );
  }
}

/// Phase 4H — QR Payload for Cryptographic Identity Verification.
///
/// Contains ONLY public identity material and verification metadata.
/// Strictly excludes private keys, pickles, JWTs, credentials, or message content.
class VerificationQrPayload {
  const VerificationQrPayload({
    required this.version,
    required this.userId,
    required this.deviceId,
    required this.curve25519Key,
    required this.ed25519Key,
    required this.bundleSignature,
    required this.fingerprint,
    required this.timestamp,
  });

  static const int currentVersion = 1;
  static const String payloadType = 'clientshub_identity_verify';

  final int version;
  final String userId;
  final String deviceId;
  final String curve25519Key;
  final String ed25519Key;
  final String bundleSignature;
  final String fingerprint;
  final int timestamp; // Milliseconds since epoch

  Map<String, dynamic> toJson() => {
        'v': version,
        'type': payloadType,
        'userId': userId,
        'deviceId': deviceId,
        'curve25519Key': curve25519Key,
        'ed25519Key': ed25519Key,
        'bundleSignature': bundleSignature,
        'fingerprint': fingerprint,
        'timestamp': timestamp,
      };

  String toEncodedString() => jsonEncode(toJson());

  factory VerificationQrPayload.fromJson(Map<String, dynamic> json) {
    final v = json['v'];
    final type = json['type'];
    final userId = json['userId'];
    final deviceId = json['deviceId'];
    final curve25519Key = json['curve25519Key'];
    final ed25519Key = json['ed25519Key'];
    final bundleSignature = json['bundleSignature'];
    final fingerprint = json['fingerprint'];
    final timestamp = json['timestamp'];

    if (v != currentVersion) {
      throw FormatException('Unsupported QR verification payload version: $v');
    }
    if (type != payloadType) {
      throw FormatException('Invalid QR verification payload type: $type');
    }
    if (userId is! String || userId.isEmpty ||
        deviceId is! String || deviceId.isEmpty ||
        curve25519Key is! String || curve25519Key.isEmpty ||
        ed25519Key is! String || ed25519Key.isEmpty ||
        bundleSignature is! String || bundleSignature.isEmpty ||
        fingerprint is! String || fingerprint.isEmpty ||
        timestamp is! int) {
      throw const FormatException('Malformed QR verification payload: invalid field types.');
    }

    return VerificationQrPayload(
      version: v,
      userId: userId,
      deviceId: deviceId,
      curve25519Key: curve25519Key,
      ed25519Key: ed25519Key,
      bundleSignature: bundleSignature,
      fingerprint: fingerprint,
      timestamp: timestamp,
    );
  }

  factory VerificationQrPayload.fromEncodedString(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Decoded QR payload is not a JSON object.');
      }
      return VerificationQrPayload.fromJson(decoded);
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('Failed to parse QR verification payload: $e');
    }
  }
}

/// Consolidated state model passed to the UI for verification rendering.
class IdentityVerificationInfo {
  const IdentityVerificationInfo({
    required this.currentUserId,
    required this.targetUserId,
    required this.targetDeviceId,
    required this.trustState,
    required this.localFingerprint,
    this.remoteFingerprint,
    this.combinedSafetyNumber,
    this.verifiedRecord,
    this.expectedEd25519Key,
    this.presentedEd25519Key,
    this.errorMessage,
  });

  final String currentUserId;
  final String targetUserId;
  final String targetDeviceId;
  final IdentityTrustState trustState;
  final String localFingerprint;
  final String? remoteFingerprint;
  final String? combinedSafetyNumber;
  final VerifiedIdentityRecord? verifiedRecord;
  final String? expectedEd25519Key;
  final String? presentedEd25519Key;
  final String? errorMessage;

  bool get isVerified => trustState == IdentityTrustState.verified;
  bool get hasIdentityChanged => trustState == IdentityTrustState.identityChanged;
}
