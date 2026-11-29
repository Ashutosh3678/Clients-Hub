// Phase 4J — Multi-Device Registry Models.
//
// Tracks all known remote devices per user, their identity keys,
// trust/revocation status and the device fingerprint context.
//
// Security invariants:
// - Only public identity key material is stored here.
// - Revoked devices are retained (tombstoned) so we never accidentally
//   re-trust them after a network race; callers must check [isRevoked].
// - Trust state is distinct: TOFU-trusted ≠ cryptographically verified.

/// Enumerated trust level for a known remote device.
enum DeviceTrustLevel {
  /// First observation — TOFU has been applied.
  tofu,

  /// Explicitly verified via QR or fingerprint comparison (Phase 4H).
  verified,

  /// Device's identity keys changed since first observation.
  identityChanged,

  /// Device has been revoked by the owner or server.
  revoked,
}

/// A known remote device belonging to [userId].
class KnownDevice {
  const KnownDevice({
    required this.userId,
    required this.deviceId,
    required this.ed25519Key,
    required this.curve25519Key,
    required this.trustLevel,
    required this.firstSeenAt,
    required this.lastSeenAt,
    this.isRevoked = false,
    this.deviceLabel,
  });

  final String userId;
  final String deviceId;

  /// Ed25519 public signing key (base64).
  final String ed25519Key;

  /// Curve25519 public identity key (base64).
  final String curve25519Key;

  final DeviceTrustLevel trustLevel;
  final DateTime firstSeenAt;
  final DateTime lastSeenAt;

  /// True when the device has been revoked. Revoked devices must NOT receive
  /// future session keys or messages.
  final bool isRevoked;

  /// Optional human-readable label (e.g. "iPhone 15 Pro").
  final String? deviceLabel;

  /// Whether this device may receive new messages/keys.
  bool get isEligible => !isRevoked;

  KnownDevice copyWith({
    DeviceTrustLevel? trustLevel,
    bool? isRevoked,
    DateTime? lastSeenAt,
    String? deviceLabel,
    String? ed25519Key,
    String? curve25519Key,
  }) {
    return KnownDevice(
      userId: userId,
      deviceId: deviceId,
      ed25519Key: ed25519Key ?? this.ed25519Key,
      curve25519Key: curve25519Key ?? this.curve25519Key,
      trustLevel: trustLevel ?? this.trustLevel,
      firstSeenAt: firstSeenAt,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      isRevoked: isRevoked ?? this.isRevoked,
      deviceLabel: deviceLabel ?? this.deviceLabel,
    );
  }

  factory KnownDevice.fromJson(Map<String, dynamic> json) {
    return KnownDevice(
      userId: json['userId'] as String? ?? '',
      deviceId: json['deviceId'] as String? ?? '',
      ed25519Key: json['ed25519Key'] as String? ?? '',
      curve25519Key: json['curve25519Key'] as String? ?? '',
      trustLevel: DeviceTrustLevel.values.firstWhere(
        (e) => e.name == (json['trustLevel'] as String? ?? 'tofu'),
        orElse: () => DeviceTrustLevel.tofu,
      ),
      firstSeenAt:
          DateTime.tryParse(json['firstSeenAt'] as String? ?? '') ?? DateTime.now(),
      lastSeenAt:
          DateTime.tryParse(json['lastSeenAt'] as String? ?? '') ?? DateTime.now(),
      isRevoked: json['isRevoked'] as bool? ?? false,
      deviceLabel: json['deviceLabel'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'deviceId': deviceId,
        'ed25519Key': ed25519Key,
        'curve25519Key': curve25519Key,
        'trustLevel': trustLevel.name,
        'firstSeenAt': firstSeenAt.toIso8601String(),
        'lastSeenAt': lastSeenAt.toIso8601String(),
        'isRevoked': isRevoked,
        'deviceLabel': deviceLabel,
      };
}

/// Fan-out delivery result for a single device attempt.
class DeviceDeliveryResult {
  const DeviceDeliveryResult({
    required this.userId,
    required this.deviceId,
    required this.success,
    this.errorMessage,
  });

  final String userId;
  final String deviceId;
  final bool success;
  final String? errorMessage;
}

/// Summary of a multi-device fan-out send.
class FanOutResult {
  const FanOutResult({
    required this.clientMessageId,
    required this.results,
  });

  final String clientMessageId;
  final List<DeviceDeliveryResult> results;

  int get successCount => results.where((r) => r.success).length;
  int get failureCount => results.where((r) => !r.success).length;
  bool get allSucceeded => results.isNotEmpty && failureCount == 0;
  bool get anySucceeded => results.any((r) => r.success);
}
