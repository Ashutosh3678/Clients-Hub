// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'package:crypto/crypto.dart';

/// Phase 4H — Cryptographic Identity Fingerprint Service.
///
/// Responsibilities:
/// - Generates deterministic, cryptographically secure SHA-256 fingerprints
///   for user/device cryptographic identities.
/// - Derives commutative, order-independent Combined Safety Numbers for 1:1
///   conversations (identical display for both participants).
/// - Formats fingerprints into human-readable, easily comparable groupings.
/// - Performs constant-time comparison to protect against timing attacks.
///
/// Security Invariants:
/// - Never derives fingerprints from private keys, pickle keys, or authentication tokens.
/// - Employs unambiguous length-prefixed domain-separated canonical serialization.
/// - Binds all public identity material (Curve25519 + Ed25519) and full identity context
///   (userId, deviceId) to strictly eliminate cross-user and cross-device confusion.
class IdentityFingerprintService {
  const IdentityFingerprintService._();

  static const String deviceDomainPrefix = 'ClientsHub-DeviceFingerprint-v1';
  static const String safetyNumberDomainPrefix = 'ClientsHub-SafetyNumber-v1';

  // ── Canonical Serialization ────────────────────────────────────────────────

  /// Constructs the canonical string representation of a device's public identity.
  ///
  /// Context bound:
  /// - [userId] (length-prefixed)
  /// - [deviceId] (length-prefixed)
  /// - [curve25519Key] (Curve25519 public identity key, length-prefixed)
  /// - [ed25519Key] (Ed25519 public signing key, length-prefixed)
  static String canonicalDevicePayload({
    required String userId,
    required String deviceId,
    required String curve25519Key,
    required String ed25519Key,
  }) {
    final cleanUid = userId.trim();
    final cleanDid = deviceId.trim();
    final cleanCurve = curve25519Key.trim();
    final cleanEd = ed25519Key.trim();

    return '$deviceDomainPrefix|uid:${cleanUid.length}:$cleanUid|did:${cleanDid.length}:$cleanDid|ik_curve:${cleanCurve.length}:$cleanCurve|ik_ed:${cleanEd.length}:$cleanEd';
  }

  /// Constructs the canonical combined payload for two participants in a 1:1 conversation.
  ///
  /// Ordering is lexicographically sorted by `(userId, deviceId)` tuple, ensuring that
  /// Alice checking Bob produces the exact same string and hash as Bob checking Alice.
  static String canonicalCombinedPayload({
    required String userA,
    required String deviceA,
    required String curveA,
    required String edA,
    required String userB,
    required String deviceB,
    required String curveB,
    required String edB,
  }) {
    final payloadA = canonicalDevicePayload(
      userId: userA,
      deviceId: deviceA,
      curve25519Key: curveA,
      ed25519Key: edA,
    );

    final payloadB = canonicalDevicePayload(
      userId: userB,
      deviceId: deviceB,
      curve25519Key: curveB,
      ed25519Key: edB,
    );

    // Lexicographical ordering by user ID first, then device ID
    final comparison = userA.compareTo(userB) != 0
        ? userA.compareTo(userB)
        : deviceA.compareTo(deviceB);

    final first = comparison <= 0 ? payloadA : payloadB;
    final second = comparison <= 0 ? payloadB : payloadA;

    return '$safetyNumberDomainPrefix|first:${first.length}:$first|second:${second.length}:$second';
  }

  // ── Fingerprint Computation ────────────────────────────────────────────────

  /// Computes the deterministic SHA-256 identity fingerprint for a single device.
  /// Returns a 64-character lowercase hex string.
  static String computeDeviceFingerprint({
    required String userId,
    required String deviceId,
    required String curve25519Key,
    required String ed25519Key,
  }) {
    if (userId.isEmpty || deviceId.isEmpty || curve25519Key.isEmpty || ed25519Key.isEmpty) {
      throw ArgumentError('All identity fields must be non-empty to compute fingerprint.');
    }

    final canonical = canonicalDevicePayload(
      userId: userId,
      deviceId: deviceId,
      curve25519Key: curve25519Key,
      ed25519Key: ed25519Key,
    );

    final digest = sha256.convert(utf8.encode(canonical));
    return digest.toString();
  }

  /// Computes the shared 1:1 Safety Number digest between two participants.
  /// Returns a 64-character lowercase hex string.
  static String computeCombinedSafetyDigest({
    required String userA,
    required String deviceA,
    required String curveA,
    required String edA,
    required String userB,
    required String deviceB,
    required String curveB,
    required String edB,
  }) {
    final canonical = canonicalCombinedPayload(
      userA: userA,
      deviceA: deviceA,
      curveA: curveA,
      edA: edA,
      userB: userB,
      deviceB: deviceB,
      curveB: curveB,
      edB: edB,
    );

    final digest = sha256.convert(utf8.encode(canonical));
    return digest.toString();
  }

  // ── Human-Readable Formatting ──────────────────────────────────────────────

  /// Formats a 64-character hex fingerprint into 8 blocks of 4 uppercase hex characters.
  /// Example: `A1B2 C3D4 E5F6 7890 1234 5678 9ABC DEF0` (first 32 hex chars / 16 bytes).
  static String formatHexFingerprint(String hexString) {
    final clean = hexString.replaceAll(RegExp(r'[^0-9a-fA-F]'), '').toUpperCase();
    if (clean.length < 32) return clean;

    final take = clean.length >= 64 ? clean.substring(0, 32) : clean;
    final buffer = StringBuffer();
    for (int i = 0; i < take.length; i += 4) {
      if (i > 0) buffer.write(' ');
      final end = (i + 4 <= take.length) ? i + 4 : take.length;
      buffer.write(take.substring(i, end));
    }
    return buffer.toString();
  }

  /// Formats a 32-byte digest into a Signal-style 60-digit numeric Safety Number
  /// (12 groups of 5 decimal digits).
  ///
  /// Example: `32451 98432 04512 87654 32190 87654 12345 67890 54321 09876 13579 24680`
  static String formatNumericSafetyNumber(String hexString) {
    final clean = hexString.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    if (clean.length < 64) {
      return formatHexFingerprint(hexString);
    }

    final bytes = <int>[];
    for (int i = 0; i < clean.length; i += 2) {
      bytes.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }

    final groups = <String>[];
    // Convert 12 2-byte or 3-byte chunks into 5-digit decimal representations
    for (int i = 0; i < 12; i++) {
      final offset = (i * 2) % (bytes.length - 1);
      final value = ((bytes[offset] << 8) | bytes[offset + 1]) % 100000;
      groups.add(value.toString().padLeft(5, '0'));
    }

    return groups.join(' ');
  }

  // ── Constant-Time Comparison ───────────────────────────────────────────────

  /// Constant-time string equality check to prevent timing attacks during
  /// fingerprint and verification comparisons.
  static bool constantTimeEquals(String a, String b) {
    final cleanA = a.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final cleanB = b.replaceAll(RegExp(r'\s+'), '').toLowerCase();

    if (cleanA.length != cleanB.length) return false;

    int diff = 0;
    for (int i = 0; i < cleanA.length; i++) {
      diff |= cleanA.codeUnitAt(i) ^ cleanB.codeUnitAt(i);
    }
    return diff == 0;
  }
}
