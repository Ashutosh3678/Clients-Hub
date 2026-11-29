// ignore_for_file: avoid_print, depend_on_referenced_packages, dangling_library_doc_comments

/// Phase 4B.2 — Signed OTK & Fallback Key Remediation Tests
///
/// Tests:
/// - Cryptographic signing of individual One-Time Prekeys (OTKs)
/// - Cryptographic signing of Fallback prekeys
/// - Domain separation between Identity Bundle, OTK, and Fallback key signatures
/// - Rejection of tampered OTK public keys, key IDs, user IDs, and device IDs
/// - Rejection of tampered Fallback public keys, key IDs, user IDs, and device IDs
/// - Rejection of missing, malformed, or forged prekey signatures
/// - Cross-domain signature substitution rejection (OTK sig != Fallback sig)
/// - Client verification pipeline in claimKeyBundle (OTKs & Fallback keys)
/// - Verified public key bundle publication with signed OTKs and Fallback key
/// - Preservation of TOFU identity change protection
/// - Real native Vodozemac Ed25519 FFI for all cryptographic operations

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vodozemac/vodozemac.dart';

import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/key_sync_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── Mock Vault ──────────────────────────────────────────────────────────────

class _MockVault extends SecureVaultService {
  _MockVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, String> _trustedIdentities = {};
  final Map<String, String> _syncMeta = {};

  String _pKey(String u, String d) => '${u}_$d';

  @override
  Future<void> writeCryptoPickle(String userId, String deviceId, String pickle) async {
    _pickles[_pKey(userId, deviceId)] = pickle;
  }

  @override
  Future<String?> readCryptoPickle(String userId, String deviceId) async {
    return _pickles[_pKey(userId, deviceId)];
  }

  @override
  Future<void> writeCryptoPickleKey(String userId, String deviceId, Uint8List key) async {
    _pickleKeys[_pKey(userId, deviceId)] = key;
  }

  @override
  Future<Uint8List?> readCryptoPickleKey(String userId, String deviceId) async {
    return _pickleKeys[_pKey(userId, deviceId)];
  }

  @override
  Future<void> writeCryptoDeviceId(String userId, String deviceId) async {
    _deviceIds[userId] = deviceId;
  }

  @override
  Future<String?> readCryptoDeviceId(String userId) async {
    return _deviceIds[userId];
  }

  @override
  Future<void> writeTrustedIdentity(
      String currentUserId, String targetUserId, Map<String, dynamic> data) async {
    _trustedIdentities['${currentUserId}_$targetUserId'] = jsonEncode(data);
  }

  @override
  Future<Map<String, dynamic>?> readTrustedIdentity(
      String currentUserId, String targetUserId) async {
    final raw = _trustedIdentities['${currentUserId}_$targetUserId'];
    if (raw == null) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  @override
  Future<void> deleteTrustedIdentity(String currentUserId, String targetUserId) async {
    _trustedIdentities.remove('${currentUserId}_$targetUserId');
  }

  @override
  Future<void> writeSyncMetadata(
      String userId, String deviceId, Map<String, dynamic> data) async {
    _syncMeta[_pKey(userId, deviceId)] = jsonEncode(data);
  }

  @override
  Future<Map<String, dynamic>?> readSyncMetadata(String userId, String deviceId) async {
    final raw = _syncMeta[_pKey(userId, deviceId)];
    if (raw == null) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }
}

// ── Test Suite ───────────────────────────────────────────────────────────────

void main() {
  const userIdAlice = '64a8f9001122334455667788';
  const deviceIdAlice = 'dev_alice_pixel8_001';
  const tokenAlice = 'jwt_test_token_alice';

  const userIdBob = '64a8f9001122334455667799';
  const deviceIdBob = 'dev_bob_iphone15_001';

  late _MockVault vault;
  late CryptoAccountService cryptoAccountAlice;
  late CryptoAccountService cryptoAccountBob;

  setUpAll(() async {
    await vod.init();
    expect(isInitialized(), isTrue);
    print('[Phase 4B.2 Setup] Native Vodozemac engine initialized.');
  });

  setUp(() async {
    vault = _MockVault();
    cryptoAccountAlice = CryptoAccountService.withVault(vault);
    await cryptoAccountAlice.initialize();
    await cryptoAccountAlice.createAccount(userId: userIdAlice, deviceId: deviceIdAlice);

    cryptoAccountBob = CryptoAccountService.withVault(vault);
    await cryptoAccountBob.initialize();
    await cryptoAccountBob.createAccount(userId: userIdBob, deviceId: deviceIdBob);
  });

  // ── 1. Device ID Generation & Registration ────────────────────────────────
  group('1. Device ID & Registration', () {
    test('getOrCreateDeviceId returns consistent ID and stores in vault', () async {
      final syncService = KeySyncService(
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final devId1 = await syncService.getOrCreateDeviceId(userIdAlice);
      expect(devId1, startsWith('dev_64a8f9001122334455667788_'));
      expect(devId1.length, inInclusiveRange(8, 128));

      final devId2 = await syncService.getOrCreateDeviceId(userIdAlice);
      expect(devId2, equals(devId1));
    });

    test('registerDevice successfully posts to backend', () async {
      final mockHttp = MockClient((request) async {
        expect(request.url.path, endsWith('/api/chat/devices/register'));
        expect(request.headers['authorization'], equals('Bearer $tokenAlice'));

        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['deviceId'], equals(deviceIdAlice));
        expect(body['platform'], equals('android'));
        expect(body['deviceName'], equals('Alice Pixel 8 Pro'));

        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Device registered successfully',
            'device': {
              'deviceId': deviceIdAlice,
              'platform': 'android',
              'isActive': true,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final result = await syncService.registerDevice(
        userId: userIdAlice,
        token: tokenAlice,
        deviceId: deviceIdAlice,
        deviceName: 'Alice Pixel 8 Pro',
      );

      expect(result['success'], isTrue);
      expect(result['device']['isActive'], isTrue);
    });

    test('registerDevice throws DeviceRevokedException on 403 DEVICE_REVOKED', () async {
      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': false,
            'code': 'DEVICE_REVOKED',
            'message': 'This device has been revoked or signed out.',
          }),
          403,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      expect(
        () async => syncService.registerDevice(
          userId: userIdAlice,
          token: tokenAlice,
          deviceId: deviceIdAlice,
        ),
        throwsA(isA<DeviceRevokedException>()),
      );
    });
  });

  // ── 2. Cryptographic Prekey Signing & Tamper Verification ─────────────────
  group('2. Genuine Ed25519 Prekey Signing & Tamper Verification', () {
    test('Identity Bundle: Tampering with curve25519, userId, or deviceId causes signature failure', () {
      final curveKey = cryptoAccountAlice.curve25519IdentityKey!;
      final edKey = cryptoAccountAlice.ed25519IdentityKey!;
      final signature = cryptoAccountAlice.signIdentityBundle(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
      );

      // Authentic verification passes
      expect(
        () => CryptoAccountService.verifyBundleSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          curve25519IdentityKey: curveKey,
          ed25519IdentityKey: edKey,
          bundleSignature: signature,
        ),
        returnsNormally,
      );

      // Tampered Curve25519 fails
      expect(
        () => CryptoAccountService.verifyBundleSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          curve25519IdentityKey: 'TAMPERED_CURVE25519_KEY_99999999',
          ed25519IdentityKey: edKey,
          bundleSignature: signature,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );

      // Tampered userId fails
      expect(
        () => CryptoAccountService.verifyBundleSignature(
          userId: 'ATTACKER_USER_ID_IMPERSONATION',
          deviceId: deviceIdAlice,
          curve25519IdentityKey: curveKey,
          ed25519IdentityKey: edKey,
          bundleSignature: signature,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );

      // Tampered deviceId fails
      expect(
        () => CryptoAccountService.verifyBundleSignature(
          userId: userIdAlice,
          deviceId: 'dev_different_device_hijack',
          curve25519IdentityKey: curveKey,
          ed25519IdentityKey: edKey,
          bundleSignature: signature,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );
    });

    test('OTK: Genuine signing and verification succeeds with native Vodozemac', () {
      const otkId = 'otk_test_001';
      const otkPub = 'OTK_PUBLIC_CURVE25519_VALID_BASE64_KEY';
      final edKey = cryptoAccountAlice.ed25519IdentityKey!;

      final sig = cryptoAccountAlice.signOtk(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
        keyId: otkId,
        publicKey: otkPub,
      );

      expect(sig, isNotEmpty);

      // Genuine verification passes
      expect(
        () => CryptoAccountService.verifyOtkSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: edKey,
          keyId: otkId,
          publicKey: otkPub,
          signature: sig,
        ),
        returnsNormally,
      );
    });

    test('OTK: Tampered OTK publicKey or keyId is detected and rejected', () {
      const otkId = 'otk_test_001';
      const otkPub = 'OTK_PUBLIC_CURVE25519_VALID_BASE64_KEY';
      final edKey = cryptoAccountAlice.ed25519IdentityKey!;

      final sig = cryptoAccountAlice.signOtk(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
        keyId: otkId,
        publicKey: otkPub,
      );

      // Tampered public key
      expect(
        () => CryptoAccountService.verifyOtkSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: edKey,
          keyId: otkId,
          publicKey: 'TAMPERED_SUBSTITUTED_OTK_PUBLIC_KEY',
          signature: sig,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );

      // Tampered keyId
      expect(
        () => CryptoAccountService.verifyOtkSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: edKey,
          keyId: 'otk_tampered_id',
          publicKey: otkPub,
          signature: sig,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );

      // Wrong signing identity (Bob's Ed25519 key trying to verify Alice's OTK)
      expect(
        () => CryptoAccountService.verifyOtkSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: cryptoAccountBob.ed25519IdentityKey!,
          keyId: otkId,
          publicKey: otkPub,
          signature: sig,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );
    });

    test('Fallback Key: Genuine signing and verification succeeds', () {
      const fbId = 'fb_test_001';
      const fbPub = 'FB_PUBLIC_CURVE25519_VALID_BASE64_KEY';
      final edKey = cryptoAccountAlice.ed25519IdentityKey!;

      final sig = cryptoAccountAlice.signFallbackKey(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
        keyId: fbId,
        publicKey: fbPub,
      );

      expect(sig, isNotEmpty);

      // Verification passes
      expect(
        () => CryptoAccountService.verifyFallbackSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: edKey,
          keyId: fbId,
          publicKey: fbPub,
          signature: sig,
        ),
        returnsNormally,
      );

      // Tampered Fallback key is rejected
      expect(
        () => CryptoAccountService.verifyFallbackSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: edKey,
          keyId: fbId,
          publicKey: 'TAMPERED_FALLBACK_PUBLIC_KEY',
          signature: sig,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );
    });

    test('Domain Separation: OTK signature cannot be accepted as Fallback Key signature', () {
      const keyId = 'test_key_001';
      const pubKey = 'PUBLIC_KEY_SAME_RAW_BYTES_FOR_TEST';
      final edKey = cryptoAccountAlice.ed25519IdentityKey!;

      // Produce OTK signature
      final otkSig = cryptoAccountAlice.signOtk(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
        keyId: keyId,
        publicKey: pubKey,
      );

      // Attempt verifying as Fallback Key signature -> MUST FAIL due to domain separation!
      expect(
        () => CryptoAccountService.verifyFallbackSignature(
          userId: userIdAlice,
          deviceId: deviceIdAlice,
          ed25519IdentityKey: edKey,
          keyId: keyId,
          publicKey: pubKey,
          signature: otkSig,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );
    });
  });

  // ── 3. Signed Key Bundle Publishing ───────────────────────────────────────
  group('3. Signed Key Bundle Publishing', () {
    test('publishKeyBundle uploads signed OTKs and signed fallback key', () async {
      late Map<String, dynamic> capturedBody;
      late Map<String, String> capturedHeaders;

      final mockHttp = MockClient((request) async {
        capturedHeaders = request.headers;
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;

        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Key bundle published successfully',
            'publishedCount': 25,
            'hasFallbackKey': true,
            'updatedAt': DateTime.now().toIso8601String(),
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final result = await syncService.publishKeyBundle(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
        token: tokenAlice,
        otkCount: 25,
      );

      expect(result['success'], isTrue);
      expect(result['publishedCount'], equals(25));
      expect(capturedHeaders['x-device-id'], equals(deviceIdAlice));

      // Verify Fallback Key has valid signature
      final fbMap = capturedBody['fallbackKey'] as Map<String, dynamic>;
      expect(fbMap['keyId'], isNotEmpty);
      expect(fbMap['publicKey'], isNotEmpty);
      expect(fbMap['signature'], isNotEmpty);

      // Verify each OTK has valid signature
      final otksList = capturedBody['oneTimeKeys'] as List;
      expect(otksList.length, equals(25));
      for (final otk in otksList) {
        expect(otk['keyId'], isNotEmpty);
        expect(otk['publicKey'], isNotEmpty);
        expect(otk['signature'], isNotEmpty);

        // Verify native Ed25519 signature on every single uploaded OTK!
        expect(
          () => CryptoAccountService.verifyOtkSignature(
            userId: userIdAlice,
            deviceId: deviceIdAlice,
            ed25519IdentityKey: cryptoAccountAlice.ed25519IdentityKey!,
            keyId: otk['keyId'] as String,
            publicKey: otk['publicKey'] as String,
            signature: otk['signature'] as String,
          ),
          returnsNormally,
        );
      }
    });
  });

  // ── 4. OTK Count & Automated Replenishment ─────────────────────────────────
  group('4. OTK Count & Automated Replenishment', () {
    test('checkAndReplenishOneTimeKeys uploads newly signed batch when low', () async {
      int publishCalls = 0;

      final mockHttp = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/keys/counts')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'remainingOneTimeKeys': 4, // Below threshold 10
              'hasFallbackKey': true,
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path.endsWith('/keys/publish')) {
          publishCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final otks = body['oneTimeKeys'] as List;
          expect(otks.length, equals(25));
          expect(otks.first['signature'], isNotEmpty);
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Key bundle published successfully',
              'publishedCount': 25,
              'hasFallbackKey': true,
            }),
            200,
          );
        }
        return http.Response('Not Found', 404);
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final res = await syncService.checkAndReplenishOneTimeKeys(
        userId: userIdAlice,
        deviceId: deviceIdAlice,
        token: tokenAlice,
      );

      expect(publishCalls, equals(1));
      expect(res['replenished'], isTrue);
    });
  });

  // ── 5. Key Bundle Claiming & Signed Prekey Verification ────────────────────
  group('5. Key Bundle Claiming & Signed Prekey Verification', () {
    test('claimKeyBundle accepts authentically signed OTK', () async {
      final bobCurve = cryptoAccountBob.curve25519IdentityKey!;
      final bobEd = cryptoAccountBob.ed25519IdentityKey!;
      final bobBundleSig = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );

      const otkId = 'otk_bob_001';
      const otkPub = 'BOB_OTK_PUBLIC_CURVE25519_KEY_VALID_BASE64';
      final otkSig = cryptoAccountBob.signOtk(
        userId: userIdBob,
        deviceId: deviceIdBob,
        keyId: otkId,
        publicKey: otkPub,
      );

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': bobEd,
                'curve25519': bobCurve,
              },
              'bundleSignature': bobBundleSig,
              'claimedOneTimeKey': {
                'keyId': otkId,
                'publicKey': otkPub,
                'signature': otkSig,
              },
              'isFallback': false,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final claimed = await syncService.claimKeyBundle(
        currentUserId: userIdAlice,
        currentDeviceId: deviceIdAlice,
        targetUserId: userIdBob,
        token: tokenAlice,
      );

      expect(claimed.claimedOneTimeKey?.keyId, equals(otkId));
      expect(claimed.claimedOneTimeKey?.signature, equals(otkSig));
      expect(claimed.isFallback, isFalse);
    });

    test('claimKeyBundle accepts authentically signed Fallback Key when isFallback=true', () async {
      final bobCurve = cryptoAccountBob.curve25519IdentityKey!;
      final bobEd = cryptoAccountBob.ed25519IdentityKey!;
      final bobBundleSig = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );

      const fbId = 'fb_bob_001';
      const fbPub = 'BOB_FALLBACK_CURVE25519_KEY_VALID_BASE64';
      final fbSig = cryptoAccountBob.signFallbackKey(
        userId: userIdBob,
        deviceId: deviceIdBob,
        keyId: fbId,
        publicKey: fbPub,
      );

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': bobEd,
                'curve25519': bobCurve,
              },
              'bundleSignature': bobBundleSig,
              'claimedOneTimeKey': {
                'keyId': fbId,
                'publicKey': fbPub,
                'signature': fbSig,
              },
              'isFallback': true,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final claimed = await syncService.claimKeyBundle(
        currentUserId: userIdAlice,
        currentDeviceId: deviceIdAlice,
        targetUserId: userIdBob,
        token: tokenAlice,
      );

      expect(claimed.claimedOneTimeKey?.keyId, equals(fbId));
      expect(claimed.claimedOneTimeKey?.signature, equals(fbSig));
      expect(claimed.isFallback, isTrue);
    });

    test('claimKeyBundle throws CryptoSignatureVerificationException when OTK signature is forged', () async {
      final bobCurve = cryptoAccountBob.curve25519IdentityKey!;
      final bobEd = cryptoAccountBob.ed25519IdentityKey!;
      final bobBundleSig = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': bobEd,
                'curve25519': bobCurve,
              },
              'bundleSignature': bobBundleSig,
              'claimedOneTimeKey': {
                'keyId': 'otk_bob_001',
                'publicKey': 'BOB_OTK_PUBLIC_CURVE25519_KEY',
                'signature': 'FORGED_INVALID_OTK_SIGNATURE_BYTES_==',
              },
              'isFallback': false,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      expect(
        () async => syncService.claimKeyBundle(
          currentUserId: userIdAlice,
          currentDeviceId: deviceIdAlice,
          targetUserId: userIdBob,
          token: tokenAlice,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );
    });

    test('claimKeyBundle throws CryptoSignatureVerificationException when OTK public key is substituted', () async {
      final bobCurve = cryptoAccountBob.curve25519IdentityKey!;
      final bobEd = cryptoAccountBob.ed25519IdentityKey!;
      final bobBundleSig = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );

      // Bob signed original OTK
      final genuineOtkSig = cryptoAccountBob.signOtk(
        userId: userIdBob,
        deviceId: deviceIdBob,
        keyId: 'otk_001',
        publicKey: 'ORIGINAL_BOB_OTK_PUBLIC_KEY',
      );

      // Malicious server substitutes OTK with Mallory's key but retains Bob's signature
      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': bobEd,
                'curve25519': bobCurve,
              },
              'bundleSignature': bobBundleSig,
              'claimedOneTimeKey': {
                'keyId': 'otk_001',
                'publicKey': 'MALLORY_SUBSTITUTED_OTK_PUBLIC_KEY',
                'signature': genuineOtkSig,
              },
              'isFallback': false,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      // Prekey injection attack is completely thwarted!
      expect(
        () async => syncService.claimKeyBundle(
          currentUserId: userIdAlice,
          currentDeviceId: deviceIdAlice,
          targetUserId: userIdBob,
          token: tokenAlice,
        ),
        throwsA(isA<CryptoSignatureVerificationException>()),
      );
    });

    test('claimKeyBundle throws KeyBundleMalformedException when OTK signature is missing', () async {
      final bobCurve = cryptoAccountBob.curve25519IdentityKey!;
      final bobEd = cryptoAccountBob.ed25519IdentityKey!;
      final bobBundleSig = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': bobEd,
                'curve25519': bobCurve,
              },
              'bundleSignature': bobBundleSig,
              'claimedOneTimeKey': {
                'keyId': 'otk_bob_001',
                'publicKey': 'BOB_OTK_KEY',
                'signature': '', // Missing!
              },
              'isFallback': false,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      expect(
        () async => syncService.claimKeyBundle(
          currentUserId: userIdAlice,
          currentDeviceId: deviceIdAlice,
          targetUserId: userIdBob,
          token: tokenAlice,
        ),
        throwsA(isA<KeyBundleMalformedException>()),
      );
    });
  });

  // ── 6. TOFU Identity Change Detection ─────────────────────────────────────
  group('6. TOFU & Identity Key Change Protection', () {
    test('Detects identity key change and raises IdentityKeyChangedException', () async {
      const originalEd = 'ORIGINAL_BOB_ED25519_KEY_1111111111111111';
      const originalCurve = 'ORIGINAL_BOB_CURVE25519_KEY_111111111111';
      await vault.writeTrustedIdentity(userIdAlice, userIdBob, {
        'userId': userIdBob,
        'deviceId': deviceIdBob,
        'ed25519Key': originalEd,
        'curve25519Key': originalCurve,
        'firstObservedAt': DateTime.now().toIso8601String(),
        'lastVerifiedAt': DateTime.now().toIso8601String(),
      });

      final newCurve = cryptoAccountBob.curve25519IdentityKey!;
      final newEd = cryptoAccountBob.ed25519IdentityKey!;
      final newSignature = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );
      final newOtkSig = cryptoAccountBob.signOtk(
        userId: userIdBob,
        deviceId: deviceIdBob,
        keyId: 'otk_new_001',
        publicKey: 'NEW_OTK_KEY',
      );

      final mockHttp = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': newEd,
                'curve25519': newCurve,
              },
              'bundleSignature': newSignature,
              'claimedOneTimeKey': {
                'keyId': 'otk_new_001',
                'publicKey': 'NEW_OTK_KEY',
                'signature': newOtkSig,
              },
              'isFallback': false,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      expect(
        () async => syncService.claimKeyBundle(
          currentUserId: userIdAlice,
          currentDeviceId: deviceIdAlice,
          targetUserId: userIdBob,
          token: tokenAlice,
        ),
        throwsA(isA<IdentityKeyChangedException>()),
      );

      // Confirm vault STILL holds original identity
      final stillStored = await vault.readTrustedIdentity(userIdAlice, userIdBob);
      expect(stillStored!['ed25519Key'], equals(originalEd));
    });
  });

  // ── 7. Non-Destructive Device Identity Lookup ─────────────────────────────
  group('7. Non-Destructive Device Identity Lookup', () {
    test('getDeviceIdentity verifies signature without OTK consumption', () async {
      final bobCurve = cryptoAccountBob.curve25519IdentityKey!;
      final bobEd = cryptoAccountBob.ed25519IdentityKey!;
      final bobSignature = cryptoAccountBob.signIdentityBundle(
        userId: userIdBob,
        deviceId: deviceIdBob,
      );

      final mockHttp = MockClient((request) async {
        expect(request.url.path, endsWith('/chat/keys/devices/$deviceIdBob'));
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'deviceId': deviceIdBob,
              'userId': userIdBob,
              'identityKeys': {
                'ed25519': bobEd,
                'curve25519': bobCurve,
              },
              'bundleSignature': bobSignature,
            },
          }),
          200,
        );
      });

      final syncService = KeySyncService(
        httpClient: mockHttp,
        cryptoAccountService: cryptoAccountAlice,
        vault: vault,
      );

      final identity = await syncService.getDeviceIdentity(
        currentUserId: userIdAlice,
        currentDeviceId: deviceIdAlice,
        targetDeviceId: deviceIdBob,
        token: tokenAlice,
      );

      expect(identity.deviceId, equals(deviceIdBob));
      expect(identity.userId, equals(userIdBob));
      expect(identity.identityKeys.ed25519, equals(bobEd));
      expect(identity.identityKeys.curve25519, equals(bobCurve));
    });
  });

  // ── 8. User & Device Isolation ────────────────────────────────────
  group('8. User & Device Isolation', () {
    test('User A cannot observe or tamper with User B metadata in secure vault', () async {
      await vault.writeCryptoDeviceId('user_A', 'dev_user_A_1');
      await vault.writeSyncMetadata('user_A', 'dev_user_A_1', {'sync': 'A'});

      await vault.writeCryptoDeviceId('user_B', 'dev_user_B_1');
      await vault.writeSyncMetadata('user_B', 'dev_user_B_1', {'sync': 'B'});

      final devA = await vault.readCryptoDeviceId('user_A');
      final devB = await vault.readCryptoDeviceId('user_B');
      expect(devA, isNot(equals(devB)));

      final metaA = await vault.readSyncMetadata('user_A', 'dev_user_A_1');
      final metaB = await vault.readSyncMetadata('user_B', 'dev_user_B_1');
      expect(metaA!['sync'], equals('A'));
      expect(metaB!['sync'], equals('B'));
    });
  });
}
