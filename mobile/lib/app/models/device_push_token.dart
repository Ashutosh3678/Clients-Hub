/// Phase 4N — Device Push Token Association.
///
/// Encapsulates device push token metadata securely bound to user and device identifiers.
///
/// Security Invariants:
/// - Push tokens are registered to route blind notification wakeups only.
/// - Tokens never carry or receive plaintext, decryption keys, or sensitive conversation metadata.
class DevicePushToken {
  const DevicePushToken({
    required this.token,
    required this.userId,
    required this.deviceId,
    required this.platform,
    required this.updatedAt,
    this.isActive = true,
  });

  /// The device push notification token (e.g. APNs, FCM, or mock token).
  final String token;

  /// User ID to which this push token belongs.
  final String userId;

  /// Cryptographic device ID of the physical or virtual device.
  final String deviceId;

  /// Platform descriptor ('android', 'ios', 'web', 'other').
  final String platform;

  /// Timestamp of the last token registration or refresh.
  final DateTime updatedAt;

  /// Whether the token is currently active and eligible to receive wakeups.
  final bool isActive;

  Map<String, dynamic> toJson() => {
        'token': token,
        'userId': userId,
        'deviceId': deviceId,
        'platform': platform,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'isActive': isActive,
      };

  factory DevicePushToken.fromJson(Map<String, dynamic> json) {
    return DevicePushToken(
      token: json['token'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      deviceId: json['deviceId'] as String? ?? '',
      platform: json['platform'] as String? ?? 'android',
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
          : DateTime.now().toUtc(),
      isActive: json['isActive'] as bool? ?? true,
    );
  }
}
