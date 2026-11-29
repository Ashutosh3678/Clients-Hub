// Models and exceptions for E2EE public key bundles and device identities.

class DeviceIdentityKeys {
  const DeviceIdentityKeys({
    required this.ed25519,
    required this.curve25519,
  });

  final String ed25519;
  final String curve25519;

  factory DeviceIdentityKeys.fromJson(Map<String, dynamic> json) {
    return DeviceIdentityKeys(
      ed25519: json['ed25519'] as String? ?? '',
      curve25519: json['curve25519'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'ed25519': ed25519,
        'curve25519': curve25519,
      };
}

class OneTimeKey {
  const OneTimeKey({
    required this.keyId,
    required this.publicKey,
    required this.signature,
  });

  final String keyId;
  final String publicKey;
  final String signature;

  factory OneTimeKey.fromJson(Map<String, dynamic> json) {
    return OneTimeKey(
      keyId: json['keyId'] as String? ?? '',
      publicKey: json['publicKey'] as String? ?? '',
      signature: json['signature'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'keyId': keyId,
        'publicKey': publicKey,
        'signature': signature,
      };
}

class PublicKeyBundle {
  const PublicKeyBundle({
    required this.deviceId,
    required this.userId,
    required this.identityKeys,
    required this.bundleSignature,
    this.claimedOneTimeKey,
    this.isFallback = false,
  });

  final String deviceId;
  final String userId;
  final DeviceIdentityKeys identityKeys;
  final String bundleSignature;
  final OneTimeKey? claimedOneTimeKey;
  final bool isFallback;

  factory PublicKeyBundle.fromJson(Map<String, dynamic> json) {
    final identityKeysMap =
        json['identityKeys'] as Map<String, dynamic>? ?? const {};
    final claimedOtkMap =
        json['claimedOneTimeKey'] as Map<String, dynamic>?;

    return PublicKeyBundle(
      deviceId: json['deviceId'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      identityKeys: DeviceIdentityKeys.fromJson(identityKeysMap),
      bundleSignature: json['bundleSignature'] as String? ?? '',
      claimedOneTimeKey:
          claimedOtkMap != null ? OneTimeKey.fromJson(claimedOtkMap) : null,
      isFallback: json['isFallback'] as bool? ?? false,
    );
  }
}

class DeviceIdentity {
  const DeviceIdentity({
    required this.deviceId,
    required this.userId,
    required this.identityKeys,
    required this.bundleSignature,
  });

  final String deviceId;
  final String userId;
  final DeviceIdentityKeys identityKeys;
  final String bundleSignature;

  factory DeviceIdentity.fromJson(Map<String, dynamic> json) {
    final identityKeysMap =
        json['identityKeys'] as Map<String, dynamic>? ?? const {};

    return DeviceIdentity(
      deviceId: json['deviceId'] as String? ?? '',
      userId: json['userId'] as String? ?? '',
      identityKeys: DeviceIdentityKeys.fromJson(identityKeysMap),
      bundleSignature: json['bundleSignature'] as String? ?? '',
    );
  }
}

class TrustedIdentity {
  const TrustedIdentity({
    required this.userId,
    required this.deviceId,
    required this.ed25519Key,
    required this.curve25519Key,
    required this.firstObservedAt,
    required this.lastVerifiedAt,
  });

  final String userId;
  final String deviceId;
  final String ed25519Key;
  final String curve25519Key;
  final DateTime firstObservedAt;
  final DateTime lastVerifiedAt;

  factory TrustedIdentity.fromJson(Map<String, dynamic> json) {
    return TrustedIdentity(
      userId: json['userId'] as String? ?? '',
      deviceId: json['deviceId'] as String? ?? '',
      ed25519Key: json['ed25519Key'] as String? ?? '',
      curve25519Key: json['curve25519Key'] as String? ?? '',
      firstObservedAt: DateTime.tryParse(json['firstObservedAt'] as String? ?? '') ??
          DateTime.now(),
      lastVerifiedAt: DateTime.tryParse(json['lastVerifiedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'deviceId': deviceId,
        'ed25519Key': ed25519Key,
        'curve25519Key': curve25519Key,
        'firstObservedAt': firstObservedAt.toIso8601String(),
        'lastVerifiedAt': lastVerifiedAt.toIso8601String(),
      };
}

// ── Exceptions ─────────────────────────────────────────────────────────────

class DeviceRevokedException implements Exception {
  const DeviceRevokedException([this.message = 'Device has been revoked.']);
  final String message;
  @override
  String toString() => 'DeviceRevokedException: $message';
}

class IdentityKeyChangedException implements Exception {
  const IdentityKeyChangedException({
    required this.userId,
    required this.deviceId,
    required this.oldEd25519Key,
    required this.newEd25519Key,
    required this.oldCurve25519Key,
    required this.newCurve25519Key,
  });

  final String userId;
  final String deviceId;
  final String oldEd25519Key;
  final String newEd25519Key;
  final String oldCurve25519Key;
  final String newCurve25519Key;

  @override
  String toString() =>
      'IdentityKeyChangedException: Identity key for user $userId (device: $deviceId) '
      'has changed! Expected Ed25519: $oldEd25519Key, got: $newEd25519Key.';
}

class KeyBundleMalformedException implements Exception {
  const KeyBundleMalformedException(this.message);
  final String message;
  @override
  String toString() => 'KeyBundleMalformedException: $message';
}

class PrekeysExhaustedException implements Exception {
  const PrekeysExhaustedException(
      [this.message = 'Recipient prekeys and fallback keys are exhausted.']);
  final String message;
  @override
  String toString() => 'PrekeysExhaustedException: $message';
}

class NoActiveDeviceException implements Exception {
  const NoActiveDeviceException(
      [this.message = 'Recipient has no active messaging device.']);
  final String message;
  @override
  String toString() => 'NoActiveDeviceException: $message';
}

class RateLimitExceededException implements Exception {
  const RateLimitExceededException(
      [this.message = 'Rate limit exceeded. Please wait a moment.']);
  final String message;
  @override
  String toString() => 'RateLimitExceededException: $message';
}
