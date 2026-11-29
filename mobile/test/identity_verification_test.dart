// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;

import 'package:lumen_studio/app/models/identity_verification.dart';
import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/identity_fingerprint_service.dart';
import 'package:lumen_studio/app/services/identity_verification_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── In-Memory Vault for Identity Verification Tests ─────────────────────────

class _MockVerificationVault extends SecureVaultService {
  _MockVerificationVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, Map<String, dynamic>> _trustedIdentities = {};
  final Map<String, Map<String, dynamic>> _verifiedIdentities = {};

  String _accountKey(String uid, String did) => '${uid.length}:$uid|${did.length}:$did';
  String _userKey(String currentUid, String targetUid) =>
      '${currentUid.length}:$currentUid|${targetUid.length}:$targetUid';

  @override
  Future<void> writeCryptoPickle(String userId, String deviceId, String pickle) async {
    _pickles[_accountKey(userId, deviceId)] = pickle;
  }

  @override
  Future<String?> readCryptoPickle(String userId, String deviceId) async =>
      _pickles[_accountKey(userId, deviceId)];

  @override
  Future<void> writeCryptoPickleKey(String userId, String deviceId, Uint8List key) async {
    _pickleKeys[_accountKey(userId, deviceId)] = key;
  }

  @override
  Future<Uint8List?> readCryptoPickleKey(String userId, String deviceId) async =>
      _pickleKeys[_accountKey(userId, deviceId)];

  @override
  Future<void> writeCryptoDeviceId(String userId, String deviceId) async =>
      _deviceIds[userId] = deviceId;

  @override
  Future<String?> readCryptoDeviceId(String userId) async => _deviceIds[userId];

  @override
  Future<void> writeTrustedIdentity(
    String currentUserId,
    String targetUserId,
    Map<String, dynamic> data,
  ) async {
    _trustedIdentities[_userKey(currentUserId, targetUserId)] =
        Map<String, dynamic>.from(data);
  }

  @override
  Future<Map<String, dynamic>?> readTrustedIdentity(
    String currentUserId,
    String targetUserId,
  ) async {
    final val = _trustedIdentities[_userKey(currentUserId, targetUserId)];
    return val == null ? null : Map<String, dynamic>.from(val);
  }

  @override
  Future<void> deleteTrustedIdentity(String currentUserId, String targetUserId) async {
    _trustedIdentities.remove(_userKey(currentUserId, targetUserId));
  }

  @override
  Future<void> writeVerifiedIdentity(
    String currentUserId,
    String targetUserId,
    Map<String, dynamic> data,
  ) async {
    _verifiedIdentities[_userKey(currentUserId, targetUserId)] =
        Map<String, dynamic>.from(data);
  }

  @override
  Future<Map<String, dynamic>?> readVerifiedIdentity(
    String currentUserId,
    String targetUserId,
  ) async {
    final val = _verifiedIdentities[_userKey(currentUserId, targetUserId)];
    return val == null ? null : Map<String, dynamic>.from(val);
  }

  @override
  Future<void> deleteVerifiedIdentity(String currentUserId, String targetUserId) async {
    _verifiedIdentities.remove(_userKey(currentUserId, targetUserId));
  }
}

void main() {
  setUpAll(() async {
    await vod.init();
  });

  group('Phase 4H — IdentityFingerprintService Unit Tests', () {
    const userA = 'alice';
    const deviceA = 'alice_d1';
    const curveA = 'curve_pub_key_alice_123456789012345678901234';
    const edA = 'ed_pub_key_alice_123456789012345678901234';

    const userB = 'bob';
    const deviceB = 'bob_d1';
    const curveB = 'curve_pub_key_bob_123456789012345678901234';
    const edB = 'ed_pub_key_bob_123456789012345678901234';

    test('1. computeDeviceFingerprint is deterministic for identical inputs', () {
      final fp1 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );
      final fp2 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );

      expect(fp1, equals(fp2));
      expect(fp1.length, equals(64));
      expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(fp1), isTrue);
    });

    test('2. Fingerprint changes when userId differs', () {
      final fp1 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );
      final fp2 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: 'alice2',
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );

      expect(fp1, isNot(equals(fp2)));
    });

    test('3. Fingerprint changes when deviceId differs', () {
      final fp1 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );
      final fp2 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: 'alice_d2',
        curve25519Key: curveA,
        ed25519Key: edA,
      );

      expect(fp1, isNot(equals(fp2)));
    });

    test('4. Fingerprint changes when curve25519Key differs', () {
      final fp1 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );
      final fp2 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: 'curve_modified_key',
        ed25519Key: edA,
      );

      expect(fp1, isNot(equals(fp2)));
    });

    test('5. Fingerprint changes when ed25519Key differs', () {
      final fp1 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );
      final fp2 = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: 'ed_modified_key',
      );

      expect(fp1, isNot(equals(fp2)));
    });

    test('6. computeCombinedSafetyDigest is commutative (Alice+Bob == Bob+Alice)', () {
      final digest1 = IdentityFingerprintService.computeCombinedSafetyDigest(
        userA: userA,
        deviceA: deviceA,
        curveA: curveA,
        edA: edA,
        userB: userB,
        deviceB: deviceB,
        curveB: curveB,
        edB: edB,
      );

      final digest2 = IdentityFingerprintService.computeCombinedSafetyDigest(
        userA: userB,
        deviceA: deviceB,
        curveA: curveB,
        edA: edB,
        userB: userA,
        deviceB: deviceA,
        curveB: curveA,
        edB: edA,
      );

      expect(digest1, equals(digest2));
    });

    test('7. formatHexFingerprint formats into 8 groups of 4 hex characters', () {
      final fp = IdentityFingerprintService.computeDeviceFingerprint(
        userId: userA,
        deviceId: deviceA,
        curve25519Key: curveA,
        ed25519Key: edA,
      );

      final formatted = IdentityFingerprintService.formatHexFingerprint(fp);
      final blocks = formatted.split(' ');

      expect(blocks.length, equals(8));
      for (final block in blocks) {
        expect(block.length, equals(4));
        expect(RegExp(r'^[0-9A-F]{4}$').hasMatch(block), isTrue);
      }
    });

    test('8. formatNumericSafetyNumber produces 12 groups of 5 decimal digits', () {
      final digest = IdentityFingerprintService.computeCombinedSafetyDigest(
        userA: userA,
        deviceA: deviceA,
        curveA: curveA,
        edA: edA,
        userB: userB,
        deviceB: deviceB,
        curveB: curveB,
        edB: edB,
      );

      final numeric = IdentityFingerprintService.formatNumericSafetyNumber(digest);
      final groups = numeric.split(' ');

      expect(groups.length, equals(12));
      for (final group in groups) {
        expect(group.length, equals(5));
        expect(RegExp(r'^\d{5}$').hasMatch(group), isTrue);
      }
    });

    test('9. constantTimeEquals validates string equality and timing safety', () {
      expect(IdentityFingerprintService.constantTimeEquals('abcd 1234', 'ABCD1234'), isTrue);
      expect(IdentityFingerprintService.constantTimeEquals('abcd 1234', 'abcd 1235'), isFalse);
      expect(IdentityFingerprintService.constantTimeEquals('abcd', 'abcdef'), isFalse);
    });
  });

  group('Phase 4H — Models and Payload Serialization Tests', () {
    test('10. VerifiedIdentityRecord toJson and fromJson round-trips correctly', () {
      final now = DateTime.now().toUtc();
      final record = VerifiedIdentityRecord(
        currentUserId: 'alice',
        targetUserId: 'bob',
        targetDeviceId: 'bob_d1',
        ed25519Key: 'ed_key_test',
        curve25519Key: 'curve_key_test',
        fingerprint: 'abcd1234efgh5678',
        verifiedAt: now,
        verificationMethod: 'qr_scan',
      );

      final json = record.toJson();
      final restored = VerifiedIdentityRecord.fromJson(json);

      expect(restored.currentUserId, equals(record.currentUserId));
      expect(restored.targetUserId, equals(record.targetUserId));
      expect(restored.targetDeviceId, equals(record.targetDeviceId));
      expect(restored.ed25519Key, equals(record.ed25519Key));
      expect(restored.curve25519Key, equals(record.curve25519Key));
      expect(restored.fingerprint, equals(record.fingerprint));
      expect(restored.verifiedAt.toIso8601String(), equals(record.verifiedAt.toIso8601String()));
      expect(restored.verificationMethod, equals(record.verificationMethod));
    });

    test('11. VerificationQrPayload round-trips to/from encoded string', () {
      final payload = VerificationQrPayload(
        version: 1,
        userId: 'bob',
        deviceId: 'bob_d1',
        curve25519Key: 'curve_bob',
        ed25519Key: 'ed_bob',
        bundleSignature: 'sig_test_123',
        fingerprint: 'fp_bob_123',
        timestamp: 1700000000000,
      );

      final encoded = payload.toEncodedString();
      final decoded = VerificationQrPayload.fromEncodedString(encoded);

      expect(decoded.version, equals(1));
      expect(decoded.userId, equals('bob'));
      expect(decoded.deviceId, equals('bob_d1'));
      expect(decoded.curve25519Key, equals('curve_bob'));
      expect(decoded.ed25519Key, equals('ed_bob'));
      expect(decoded.bundleSignature, equals('sig_test_123'));
      expect(decoded.fingerprint, equals('fp_bob_123'));
      expect(decoded.timestamp, equals(1700000000000));
    });

    test('12. VerificationQrPayload rejects unsupported version', () {
      final json = {
        'v': 99,
        'type': VerificationQrPayload.payloadType,
        'userId': 'bob',
        'deviceId': 'bob_d1',
        'curve25519Key': 'curve_bob',
        'ed25519Key': 'ed_bob',
        'bundleSignature': 'sig',
        'fingerprint': 'fp',
        'timestamp': 1700000000000,
      };

      expect(
        () => VerificationQrPayload.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('13. VerificationQrPayload rejects invalid payload type', () {
      final json = {
        'v': 1,
        'type': 'unauthorized_payload_type',
        'userId': 'bob',
        'deviceId': 'bob_d1',
        'curve25519Key': 'curve_bob',
        'ed25519Key': 'ed_bob',
        'bundleSignature': 'sig',
        'fingerprint': 'fp',
        'timestamp': 1700000000000,
      };

      expect(
        () => VerificationQrPayload.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('14. VerificationQrPayload rejects missing fields', () {
      final json = {
        'v': 1,
        'type': VerificationQrPayload.payloadType,
        'userId': 'bob',
        // missing deviceId and keys
      };

      expect(
        () => VerificationQrPayload.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('Phase 4H — Cryptographic Verification Flow & State Machine', () {
    late _MockVerificationVault vault;
    late CryptoAccountService aliceAccount;
    late CryptoAccountService bobAccount;
    late IdentityVerificationService aliceVerificationService;
    late IdentityVerificationService bobVerificationService;

    const aliceId = 'alice_user';
    const aliceDev = 'alice_dev1';
    const bobId = 'bob_user';
    const bobDev = 'bob_dev1';

    setUp(() async {
      vault = _MockVerificationVault();
      aliceAccount = CryptoAccountService.withVault(vault);
      bobAccount = CryptoAccountService.withVault(vault);

      await aliceAccount.initialize();
      await bobAccount.initialize();
      await aliceAccount.loadOrCreateAccount(userId: aliceId, deviceId: aliceDev);
      await bobAccount.loadOrCreateAccount(userId: bobId, deviceId: bobDev);

      aliceVerificationService = IdentityVerificationService(
        accountService: aliceAccount,
        vault: vault,
      );
      bobVerificationService = IdentityVerificationService(
        accountService: bobAccount,
        vault: vault,
      );
    });

    test('15. generateOwnVerificationQrPayload contains NO private keys or tokens', () async {
      final qr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      final json = qr.toJson();
      final jsonStr = jsonEncode(json);

      expect(jsonStr.contains('private'), isFalse);
      expect(jsonStr.contains('pickle'), isFalse);
      expect(jsonStr.contains('token'), isFalse);
      expect(jsonStr.contains('jwt'), isFalse);
      expect(json.containsKey('curve25519Key'), isTrue);
      expect(json.containsKey('ed25519Key'), isTrue);
      expect(json.containsKey('bundleSignature'), isTrue);
      expect(json.containsKey('fingerprint'), isTrue);
    });

    test('16. verifyScannedQrPayload successfully verifies valid Bob QR by Alice', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      final record = await aliceVerificationService.verifyScannedQrPayload(
        currentUserId: aliceId,
        expectedTargetUserId: bobId,
        expectedTargetDeviceId: bobDev,
        rawQrData: bobQr.toEncodedString(),
      );

      expect(record.currentUserId, equals(aliceId));
      expect(record.targetUserId, equals(bobId));
      expect(record.targetDeviceId, equals(bobDev));
      expect(record.ed25519Key, equals(bobAccount.ed25519IdentityKey));
      expect(record.curve25519Key, equals(bobAccount.curve25519IdentityKey));
      expect(record.verificationMethod, equals('qr_scan'));

      // Check persistent record in vault
      final storedVerified = await vault.readVerifiedIdentity(aliceId, bobId);
      expect(storedVerified, isNotNull);
      expect(storedVerified!['targetUserId'], equals(bobId));
    });

    test('17. verifyScannedQrPayload rejects mismatched expected target user', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      expect(
        () => aliceVerificationService.verifyScannedQrPayload(
          currentUserId: aliceId,
          expectedTargetUserId: 'charlie_user', // mismatch!
          expectedTargetDeviceId: bobDev,
          rawQrData: bobQr.toEncodedString(),
        ),
        throwsA(isA<VerificationUserMismatchException>()),
      );
    });

    test('18. verifyScannedQrPayload rejects mismatched expected target device', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      expect(
        () => aliceVerificationService.verifyScannedQrPayload(
          currentUserId: aliceId,
          expectedTargetUserId: bobId,
          expectedTargetDeviceId: 'bob_other_dev', // mismatch!
          rawQrData: bobQr.toEncodedString(),
        ),
        throwsA(isA<VerificationUserMismatchException>()),
      );
    });

    test('19. verifyScannedQrPayload rejects tampered Ed25519 bundle signature', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      final tamperedJson = bobQr.toJson();
      tamperedJson['bundleSignature'] =
          'a' * (bobQr.bundleSignature.length); // invalid signature

      expect(
        () => aliceVerificationService.verifyScannedQrPayload(
          currentUserId: aliceId,
          expectedTargetUserId: bobId,
          expectedTargetDeviceId: bobDev,
          rawQrData: jsonEncode(tamperedJson),
        ),
        throwsA(isA<VerificationSignatureException>()),
      );
    });

    test('20. verifyScannedQrPayload rejects tampered fingerprint', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      final tamperedJson = bobQr.toJson();
      tamperedJson['fingerprint'] = '0' * 64; // valid signature, forged fingerprint

      expect(
        () => aliceVerificationService.verifyScannedQrPayload(
          currentUserId: aliceId,
          expectedTargetUserId: bobId,
          expectedTargetDeviceId: bobDev,
          rawQrData: jsonEncode(tamperedJson),
        ),
        throwsA(isA<VerificationFingerprintMismatchException>()),
      );
    });

    test('21. verifyScannedQrPayload detects identity mismatch against existing TOFU', () async {
      // Simulate that Alice previously observed Bob with Old Keys
      await vault.writeTrustedIdentity(
        aliceId,
        bobId,
        TrustedIdentity(
          userId: bobId,
          deviceId: bobDev,
          ed25519Key: 'old_ed25519_key_previously_observed',
          curve25519Key: 'old_curve25519_key_previously_observed',
          firstObservedAt: DateTime.now().toUtc(),
          lastVerifiedAt: DateTime.now().toUtc(),
        ).toJson(),
      );

      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      expect(
        () => aliceVerificationService.verifyScannedQrPayload(
          currentUserId: aliceId,
          expectedTargetUserId: bobId,
          expectedTargetDeviceId: bobDev,
          rawQrData: bobQr.toEncodedString(),
        ),
        throwsA(isA<VerificationIdentityMismatchException>()),
      );
    });

    test('22. getVerificationInfo returns unverified state for TOFU-only identity', () async {
      await vault.writeTrustedIdentity(
        aliceId,
        bobId,
        TrustedIdentity(
          userId: bobId,
          deviceId: bobDev,
          ed25519Key: bobAccount.ed25519IdentityKey!,
          curve25519Key: bobAccount.curve25519IdentityKey!,
          firstObservedAt: DateTime.now().toUtc(),
          lastVerifiedAt: DateTime.now().toUtc(),
        ).toJson(),
      );

      final info = await aliceVerificationService.getVerificationInfo(
        currentUserId: aliceId,
        currentDeviceId: aliceDev,
        targetUserId: bobId,
        targetDeviceId: bobDev,
      );

      expect(info.trustState, equals(IdentityTrustState.unverified));
      expect(info.isVerified, isFalse);
      expect(info.hasIdentityChanged, isFalse);
      expect(info.localFingerprint, isNotEmpty);
      expect(info.remoteFingerprint, isNotEmpty);
      expect(info.combinedSafetyNumber, isNotNull);
    });

    test('23. getVerificationInfo returns verified state after successful QR verification', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );

      await aliceVerificationService.verifyScannedQrPayload(
        currentUserId: aliceId,
        expectedTargetUserId: bobId,
        expectedTargetDeviceId: bobDev,
        rawQrData: bobQr.toEncodedString(),
      );

      final info = await aliceVerificationService.getVerificationInfo(
        currentUserId: aliceId,
        currentDeviceId: aliceDev,
        targetUserId: bobId,
        targetDeviceId: bobDev,
      );

      expect(info.trustState, equals(IdentityTrustState.verified));
      expect(info.isVerified, isTrue);
      expect(info.hasIdentityChanged, isFalse);
      expect(info.verifiedRecord, isNotNull);
    });

    test('24. getVerificationInfo detects identityChanged if remote keys differ from verified record', () async {
      // 1. Verify Bob's original keys
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );
      await aliceVerificationService.verifyScannedQrPayload(
        currentUserId: aliceId,
        expectedTargetUserId: bobId,
        expectedTargetDeviceId: bobDev,
        rawQrData: bobQr.toEncodedString(),
      );

      // 2. Now Bob's keys change in TOFU (e.g. attacker re-keying or new key bundle)
      await vault.writeTrustedIdentity(
        aliceId,
        bobId,
        TrustedIdentity(
          userId: bobId,
          deviceId: bobDev,
          ed25519Key: 'new_altered_ed25519_key',
          curve25519Key: 'new_altered_curve25519_key',
          firstObservedAt: DateTime.now().toUtc(),
          lastVerifiedAt: DateTime.now().toUtc(),
        ).toJson(),
      );

      final info = await aliceVerificationService.getVerificationInfo(
        currentUserId: aliceId,
        currentDeviceId: aliceDev,
        targetUserId: bobId,
        targetDeviceId: bobDev,
      );

      expect(info.trustState, equals(IdentityTrustState.identityChanged));
      expect(info.isVerified, isFalse);
      expect(info.hasIdentityChanged, isTrue);
      expect(info.expectedEd25519Key, equals(bobAccount.ed25519IdentityKey));
      expect(info.presentedEd25519Key, equals('new_altered_ed25519_key'));
    });

    test('25. unverifyIdentity removes verified record returning state to unverified', () async {
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );
      await aliceVerificationService.verifyScannedQrPayload(
        currentUserId: aliceId,
        expectedTargetUserId: bobId,
        expectedTargetDeviceId: bobDev,
        rawQrData: bobQr.toEncodedString(),
      );

      // Unverify
      await aliceVerificationService.unverifyIdentity(
        currentUserId: aliceId,
        targetUserId: bobId,
      );

      final info = await aliceVerificationService.getVerificationInfo(
        currentUserId: aliceId,
        currentDeviceId: aliceDev,
        targetUserId: bobId,
        targetDeviceId: bobDev,
      );

      expect(info.trustState, equals(IdentityTrustState.unverified));
      expect(info.isVerified, isFalse);
    });

    test('26. verifySafetyNumberManually establishes verified record', () async {
      await aliceVerificationService.verifySafetyNumberManually(
        currentUserId: aliceId,
        targetUserId: bobId,
        targetDeviceId: bobDev,
        targetEd25519Key: bobAccount.ed25519IdentityKey!,
        targetCurve25519Key: bobAccount.curve25519IdentityKey!,
      );

      final info = await aliceVerificationService.getVerificationInfo(
        currentUserId: aliceId,
        currentDeviceId: aliceDev,
        targetUserId: bobId,
        targetDeviceId: bobDev,
      );

      expect(info.trustState, equals(IdentityTrustState.verified));
      expect(info.verifiedRecord?.verificationMethod, equals('manual_fingerprint'));
    });

    test('27. Account Isolation: Alice verifying Bob does not affect Charlie', () async {
      const charlieId = 'charlie_user';
      const charlieDev = 'charlie_dev1';
      final charlieAccount = CryptoAccountService.withVault(vault);
      await charlieAccount.initialize();
      await charlieAccount.loadOrCreateAccount(userId: charlieId, deviceId: charlieDev);
      final charlieVerificationService = IdentityVerificationService(
        accountService: charlieAccount,
        vault: vault,
      );

      // Alice verifies Bob
      final bobQr = await bobVerificationService.generateOwnVerificationQrPayload(
        userId: bobId,
        deviceId: bobDev,
      );
      await aliceVerificationService.verifyScannedQrPayload(
        currentUserId: aliceId,
        expectedTargetUserId: bobId,
        expectedTargetDeviceId: bobDev,
        rawQrData: bobQr.toEncodedString(),
      );

      // Populate Bob into Charlie's TOFU
      await vault.writeTrustedIdentity(
        charlieId,
        bobId,
        TrustedIdentity(
          userId: bobId,
          deviceId: bobDev,
          ed25519Key: bobAccount.ed25519IdentityKey!,
          curve25519Key: bobAccount.curve25519IdentityKey!,
          firstObservedAt: DateTime.now().toUtc(),
          lastVerifiedAt: DateTime.now().toUtc(),
        ).toJson(),
      );

      // Charlie's view of Bob is UNVERIFIED
      final charlieInfo = await charlieVerificationService.getVerificationInfo(
        currentUserId: charlieId,
        currentDeviceId: charlieDev,
        targetUserId: bobId,
        targetDeviceId: bobDev,
      );

      expect(charlieInfo.trustState, equals(IdentityTrustState.unverified));
      expect(charlieInfo.isVerified, isFalse);
    });
  });
}
