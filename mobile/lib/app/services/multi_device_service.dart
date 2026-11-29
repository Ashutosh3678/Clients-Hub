// ignore_for_file: depend_on_referenced_packages

import '../models/device_registry.dart';
import '../models/public_key_bundle.dart';
import 'secure_vault_service.dart';

/// Phase 4J — Multi-Device Service.
///
/// Responsibilities:
/// - Discovers all eligible devices for a given user (remote or own).
/// - Establishes and caches the KnownDevice registry per user pair.
/// - Applies TOFU, detects identity key changes, and tombstones revoked devices.
/// - Provides fan-out device lists for 1:1 message delivery and group key distribution.
/// - Ensures revoked devices never appear in fan-out sets.
///
/// Security invariants:
/// - Only public key material is stored; private keys are never touched.
/// - Identity key changes for a known device immediately set [DeviceTrustLevel.identityChanged]
///   and must NOT be silently accepted.
/// - Revoked devices are tombstoned and excluded from all future fan-out.
/// - Device discovery requires callers to supply validated [DeviceIdentity] objects
///   (already signature-verified by [KeySyncService]).
class MultiDeviceService {
  MultiDeviceService({
    SecureVaultService? vault,
  }) : _vault = vault ?? SecureVaultService.instance;

  static final MultiDeviceService instance = MultiDeviceService();

  final SecureVaultService _vault;
  // In-memory cache: ownerUserId -> targetUserId -> list of known devices.
  final Map<String, Map<String, List<KnownDevice>>> _cache = {};

  // ── Device Discovery & Registry ─────────────────────────────────────────────

  /// Returns all eligible (non-revoked) devices for [targetUserId] as known
  /// to [ownerUserId]. Loads from vault and falls back to empty list.
  Future<List<KnownDevice>> getEligibleDevices({
    required String ownerUserId,
    required String targetUserId,
  }) async {
    final devices = await _loadDevices(ownerUserId: ownerUserId, targetUserId: targetUserId);
    return devices.where((d) => d.isEligible).toList();
  }

  /// Returns ALL known devices for [targetUserId] including revoked ones.
  /// Used for display / audit only.
  Future<List<KnownDevice>> getAllKnownDevices({
    required String ownerUserId,
    required String targetUserId,
  }) async {
    return _loadDevices(ownerUserId: ownerUserId, targetUserId: targetUserId);
  }

  /// Registers or updates a device from a [DeviceIdentity] that has already
  /// been signature-verified by [KeySyncService].
  ///
  /// - If the device is new: TOFU trust is applied and the device is added.
  /// - If the device already exists:
  ///   - If identity keys **match**: [lastSeenAt] is refreshed.
  ///   - If identity keys **changed**: [DeviceTrustLevel.identityChanged] is
  ///     set and an [IdentityKeyChangedException] is thrown. Callers must NOT
  ///     automatically accept changed keys.
  ///
  /// Returns the resulting [KnownDevice].
  Future<KnownDevice> observeDevice({
    required String ownerUserId,
    required DeviceIdentity identity,
  }) async {
    final devices =
        await _loadDevices(ownerUserId: ownerUserId, targetUserId: identity.userId);
    final now = DateTime.now().toUtc();

    final existingIdx = devices.indexWhere(
      (d) => d.userId == identity.userId && d.deviceId == identity.deviceId,
    );

    if (existingIdx == -1) {
      // First observation — TOFU
      final newDevice = KnownDevice(
        userId: identity.userId,
        deviceId: identity.deviceId,
        ed25519Key: identity.identityKeys.ed25519,
        curve25519Key: identity.identityKeys.curve25519,
        trustLevel: DeviceTrustLevel.tofu,
        firstSeenAt: now,
        lastSeenAt: now,
        isRevoked: false,
      );
      devices.add(newDevice);
      await _persistDevices(
        ownerUserId: ownerUserId,
        targetUserId: identity.userId,
        devices: devices,
      );
      return newDevice;
    }

    final existing = devices[existingIdx];

    // Check for identity key change
    if (existing.ed25519Key != identity.identityKeys.ed25519 ||
        existing.curve25519Key != identity.identityKeys.curve25519) {
      // Mark as identity-changed — do NOT silently accept
      final updated = existing.copyWith(
        trustLevel: DeviceTrustLevel.identityChanged,
        lastSeenAt: now,
      );
      devices[existingIdx] = updated;
      await _persistDevices(
        ownerUserId: ownerUserId,
        targetUserId: identity.userId,
        devices: devices,
      );
      throw IdentityKeyChangedException(
        userId: identity.userId,
        deviceId: identity.deviceId,
        oldEd25519Key: existing.ed25519Key,
        newEd25519Key: identity.identityKeys.ed25519,
        oldCurve25519Key: existing.curve25519Key,
        newCurve25519Key: identity.identityKeys.curve25519,
      );
    }

    // Keys match — refresh lastSeenAt
    final refreshed = existing.copyWith(lastSeenAt: now);
    devices[existingIdx] = refreshed;
    await _persistDevices(
      ownerUserId: ownerUserId,
      targetUserId: identity.userId,
      devices: devices,
    );
    return refreshed;
  }

  /// Tombstones a device as revoked. Future [getEligibleDevices] calls will
  /// exclude it. The record is retained for audit purposes.
  Future<void> revokeDevice({
    required String ownerUserId,
    required String targetUserId,
    required String targetDeviceId,
  }) async {
    final devices =
        await _loadDevices(ownerUserId: ownerUserId, targetUserId: targetUserId);
    final now = DateTime.now().toUtc();
    final idx = devices.indexWhere(
      (d) => d.userId == targetUserId && d.deviceId == targetDeviceId,
    );
    if (idx == -1) return; // Not known — nothing to do.

    final revoked = devices[idx].copyWith(
      isRevoked: true,
      trustLevel: DeviceTrustLevel.revoked,
      lastSeenAt: now,
    );
    devices[idx] = revoked;
    await _persistDevices(
      ownerUserId: ownerUserId,
      targetUserId: targetUserId,
      devices: devices,
    );
  }

  // ── Sender's Own Devices ─────────────────────────────────────────────────────

  /// Returns all eligible own devices for [userId] EXCEPT [currentDeviceId].
  /// Used to fan-out outgoing message copies to the sender's other devices.
  Future<List<KnownDevice>> getOwnEligibleDevices({
    required String userId,
    required String currentDeviceId,
  }) async {
    final raw = await _vault.readOwnDevices(userId: userId);
    if (raw == null || raw.isEmpty) return [];
    return raw
        .map(KnownDevice.fromJson)
        .where((d) => d.deviceId != currentDeviceId && d.isEligible)
        .toList();
  }

  /// Register or update a device in the owner's OWN device list.
  /// Called when the application observes one of the user's own devices
  /// (e.g. from a backend device-list endpoint).
  Future<void> observeOwnDevice({
    required String userId,
    required KnownDevice device,
  }) async {
    final raw = await _vault.readOwnDevices(userId: userId) ?? [];
    final devices = raw.map(KnownDevice.fromJson).toList();
    final idx = devices.indexWhere((d) => d.deviceId == device.deviceId);
    if (idx == -1) {
      devices.add(device);
    } else {
      devices[idx] = device;
    }
    await _vault.writeOwnDevices(
      userId: userId,
      devices: devices.map((d) => d.toJson()).toList(),
    );
  }

  /// Tombstones one of the owner's own devices (e.g. remote sign-out).
  Future<void> revokeOwnDevice({
    required String userId,
    required String deviceId,
  }) async {
    final raw = await _vault.readOwnDevices(userId: userId) ?? [];
    final devices = raw.map(KnownDevice.fromJson).toList();
    final idx = devices.indexWhere((d) => d.deviceId == deviceId);
    if (idx == -1) return;
    devices[idx] = devices[idx].copyWith(
      isRevoked: true,
      trustLevel: DeviceTrustLevel.revoked,
      lastSeenAt: DateTime.now().toUtc(),
    );
    await _vault.writeOwnDevices(
      userId: userId,
      devices: devices.map((d) => d.toJson()).toList(),
    );
  }

  // ── Multi-device Fan-out Device Lists ───────────────────────────────────────

  /// Builds the complete fan-out device list for a 1:1 message from
  /// [senderUserId]/[senderDeviceId] to [recipientUserId].
  ///
  /// Includes:
  /// 1. All eligible devices of [recipientUserId].
  /// 2. All eligible OTHER devices of [senderUserId] (self-copy fan-out).
  ///
  /// Devices are deduplicated by (userId, deviceId) pair.
  Future<List<KnownDevice>> buildFanOutList({
    required String senderUserId,
    required String senderDeviceId,
    required String recipientUserId,
  }) async {
    final recipientDevices = await getEligibleDevices(
      ownerUserId: senderUserId,
      targetUserId: recipientUserId,
    );

    final ownOtherDevices = await getOwnEligibleDevices(
      userId: senderUserId,
      currentDeviceId: senderDeviceId,
    );

    final seen = <String>{};
    final combined = <KnownDevice>[];
    for (final d in [...recipientDevices, ...ownOtherDevices]) {
      final key = '${d.userId}:${d.deviceId}';
      if (seen.add(key)) combined.add(d);
    }
    return combined;
  }

  /// Clears all cached device data for a user (on logout / account deletion).
  void clearCacheForUser(String userId) {
    _cache.remove(userId);
  }

  // ── Internal Helpers ────────────────────────────────────────────────────────

  Future<List<KnownDevice>> _loadDevices({
    required String ownerUserId,
    required String targetUserId,
  }) async {
    final cached = _cache[ownerUserId]?[targetUserId];
    if (cached != null) return List.of(cached);

    final raw = await _vault.readKnownDevices(
      ownerUserId: ownerUserId,
      targetUserId: targetUserId,
    );
    final devices =
        raw?.map(KnownDevice.fromJson).toList() ?? <KnownDevice>[];
    _cache.putIfAbsent(ownerUserId, () => {})[targetUserId] = devices;
    return List.of(devices);
  }

  Future<void> _persistDevices({
    required String ownerUserId,
    required String targetUserId,
    required List<KnownDevice> devices,
  }) async {
    _cache.putIfAbsent(ownerUserId, () => {})[targetUserId] = List.of(devices);
    await _vault.writeKnownDevices(
      ownerUserId: ownerUserId,
      targetUserId: targetUserId,
      devices: devices.map((d) => d.toJson()).toList(),
    );
  }
}

// ── Exceptions ────────────────────────────────────────────────────────────────

class MultiDeviceException implements Exception {
  const MultiDeviceException(this.message);
  final String message;
  @override
  String toString() => 'MultiDeviceException: $message';
}

class RevokedDeviceMessageException implements Exception {
  const RevokedDeviceMessageException(this.deviceId);
  final String deviceId;
  @override
  String toString() =>
      'RevokedDeviceMessageException: Refused to send to revoked device $deviceId.';
}
