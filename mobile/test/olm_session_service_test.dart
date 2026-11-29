// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:vodozemac/vodozemac.dart';

import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/olm_session_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── In-Memory Isolated Vault for Olm Session Tests ─────────────────────────

class _MockOlmVault extends SecureVaultService {
  _MockOlmVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, Map<String, dynamic>> _trustedIdentities = {};
  final Map<String, String> _sessionPickles = {};
  final Map<String, Uint8List> _sessionPickleKeys = {};
  final Map<String, Map<String, dynamic>> _sessionMetadata = {};

  /// When true, all write operations fail (simulates general storage failure).
  bool failWrites = false;

  /// When true, only Olm session pickle/key/metadata writes fail.
  /// Does NOT affect TOFU identity writes, allowing TOFU to succeed
  /// while testing session-persistence failure specifically.
  bool failSessionWrites = false;

  String _accountKey(String uid, String did) => '${uid.length}:$uid|${did.length}:$did';
  String _sessionKey(String uid, String did, String ruid, String rdid) =>
      '${uid.length}:$uid|${did.length}:$did|${ruid.length}:$ruid|${rdid.length}:$rdid';

  /// Exposes the canonical session key for collision-resistance testing.
  String debugSessionKey(String uid, String did, String ruid, String rdid) =>
      _sessionKey(uid, did, ruid, rdid);

  /// Optional targeted failure hooks for partial-write tests.
  bool failPickleWrites = false;
  bool failMetadataWrites = false;

  @override
  Future<void> writeCryptoPickle(String userId, String deviceId, String pickle) async {
    if (failWrites) throw Exception('Mock storage failure');
    _pickles[_accountKey(userId, deviceId)] = pickle;
  }

  @override
  Future<String?> readCryptoPickle(String userId, String deviceId) async =>
      _pickles[_accountKey(userId, deviceId)];

  @override
  Future<void> writeCryptoPickleKey(String userId, String deviceId, Uint8List key) async {
    if (failWrites) throw Exception('Mock storage failure');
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
    if (failWrites) throw Exception('Mock storage failure');
    _trustedIdentities['${currentUserId}_$targetUserId'] = data;
  }

  @override
  Future<Map<String, dynamic>?> readTrustedIdentity(
    String currentUserId,
    String targetUserId,
  ) async =>
      _trustedIdentities['${currentUserId}_$targetUserId'];

  @override
  Future<void> writeDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required Map<String, dynamic> data,
  }) async {
    if (failWrites) throw Exception('Mock storage failure');
    _trustedIdentities['${currentUserId}_${targetUserId}_$targetDeviceId'] = data;
    _trustedIdentities['${currentUserId}_$targetUserId'] = data;
  }

  @override
  Future<Map<String, dynamic>?> readDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
  }) async {
    return _trustedIdentities['${currentUserId}_${targetUserId}_$targetDeviceId'] ??
        _trustedIdentities['${currentUserId}_$targetUserId'];
  }

  @override
  Future<void> writeOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String pickle,
  }) async {
    if (failWrites || failSessionWrites || failPickleWrites) {
      throw Exception('Mock storage failure');
    }
    _sessionPickles[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)] = pickle;
  }

  @override
  Future<String?> readOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionPickles[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> deleteOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    _sessionPickles.remove(_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId));
  }

  @override
  Future<void> writeOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Uint8List pickleKey,
  }) async {
    if (failWrites || failSessionWrites) throw Exception('Mock storage failure');
    _sessionPickleKeys[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)] = pickleKey;
  }

  @override
  Future<Uint8List?> readOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionPickleKeys[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> deleteOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    _sessionPickleKeys.remove(_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId));
  }

  @override
  Future<void> writeOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Map<String, dynamic> metadata,
  }) async {
    if (failWrites || failSessionWrites || failMetadataWrites) {
      throw Exception('Mock storage failure');
    }
    _sessionMetadata[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)] = metadata;
  }

  @override
  Future<Map<String, dynamic>?> readOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionMetadata[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> deleteOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    _sessionMetadata.remove(_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId));
  }

  @override
  Future<void> deleteOlmSessionAll({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    final k = _sessionKey(userId, deviceId, remoteUserId, remoteDeviceId);
    _sessionPickles.remove(k);
    _sessionPickleKeys.remove(k);
    _sessionMetadata.remove(k);
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    try {
      await vod.init();
    } catch (e) {
      fail('Vodozemac native library failed to load during init(): $e');
    }

    if (!isInitialized()) {
      fail('CRITICAL: Vodozemac native engine is NOT initialized!');
    }
  });

  const aliceUserId = 'user_alice_123';
  const aliceDeviceId = 'dev_alice_desk';
  const bobUserId = 'user_bob_456';
  const bobDeviceId = 'dev_bob_phone';

  late _MockOlmVault aliceVault;
  late CryptoAccountService aliceCrypto;
  late OlmSessionService aliceOlmService;

  late _MockOlmVault bobVault;
  late CryptoAccountService bobCrypto;
  late OlmSessionService bobOlmService;

  setUp(() async {
    // Independent environments for Alice and Bob
    aliceVault = _MockOlmVault();
    aliceCrypto = CryptoAccountService.withVault(aliceVault);
    await aliceCrypto.initialize();
    await aliceCrypto.loadOrCreateAccount(
      userId: aliceUserId,
      deviceId: aliceDeviceId,
    );
    aliceOlmService = OlmSessionService.withDependencies(
      cryptoAccountService: aliceCrypto,
      vault: aliceVault,
    );

    bobVault = _MockOlmVault();
    bobCrypto = CryptoAccountService.withVault(bobVault);
    await bobCrypto.initialize();
    await bobCrypto.loadOrCreateAccount(
      userId: bobUserId,
      deviceId: bobDeviceId,
    );
    bobOlmService = OlmSessionService.withDependencies(
      cryptoAccountService: bobCrypto,
      vault: bobVault,
    );
  });

  // Helper to create a genuine signed key bundle for Bob
  Future<PublicKeyBundle> generateBobKeyBundle({
    bool isFallback = false,
  }) async {
    final ed25519 = bobCrypto.ed25519IdentityKey!;
    final curve25519 = bobCrypto.curve25519IdentityKey!;
    final bundleSig = bobCrypto.signIdentityBundle(
      userId: bobUserId,
      deviceId: bobDeviceId,
    );

    OneTimeKey prekeyDto;

    if (isFallback) {
      final signedFallback = await bobCrypto.generateAndStoreSignedFallbackKey(
        userId: bobUserId,
        deviceId: bobDeviceId,
      );
      prekeyDto = OneTimeKey(
        keyId: signedFallback['keyId']!,
        publicKey: signedFallback['publicKey']!,
        signature: signedFallback['signature']!,
      );
    } else {
      final signedOtks = await bobCrypto.generateAndStoreSignedOneTimeKeys(
        count: 5,
        userId: bobUserId,
        deviceId: bobDeviceId,
      );
      final firstOtk = signedOtks.first;
      prekeyDto = OneTimeKey(
        keyId: firstOtk['keyId']!,
        publicKey: firstOtk['publicKey']!,
        signature: firstOtk['signature']!,
      );
    }

    return PublicKeyBundle(
      deviceId: bobDeviceId,
      userId: bobUserId,
      identityKeys: DeviceIdentityKeys(
        ed25519: ed25519,
        curve25519: curve25519,
      ),
      bundleSignature: bundleSig,
      claimedOneTimeKey: prekeyDto,
      isFallback: isFallback,
    );
  }

  group('1. Outbound Olm Session Establishment', () {
    test('1.1 Establish genuine outbound Olm session using signed OTK', () async {
      final bobBundle = await generateBobKeyBundle();

      final session = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      expect(session, isNotNull);
      expect(session.sessionId, isNotEmpty);
      expect(session.hasReceivedMessage, isFalse);

      // Verify cached
      final cached = await aliceOlmService.getSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      expect(cached, isNotNull);
      expect(cached!.sessionId, equals(session.sessionId));
    });

    test('1.2 Encrypt initial message (PreKeyMessage, type 0) and decrypt with native receiver', () async {
      final bobBundle = await generateBobKeyBundle();

      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      const plaintext = 'Hello Bob, this is an authentic E2EE Olm message.';
      final encrypted = aliceSession.encrypt(plaintext);

      // Outbound initial message must be PreKeyMessage (messageType 0)
      expect(encrypted.messageType, equals(0));
      expect(encrypted.ciphertext, isNotEmpty);

      // Direct Bob native account verification
      final bobAccount = bobCrypto.rawAccount!;
      final inboundResult = bobAccount.createInboundSession(
        theirIdentityKey: Curve25519PublicKey.fromBase64(aliceCrypto.curve25519IdentityKey!),
        preKeyMessageBase64: encrypted.ciphertext,
      );

      expect(inboundResult.plaintext, equals(plaintext));
      expect(inboundResult.session.sessionId, equals(aliceSession.sessionId));
    });

    test('1.3 Establish outbound Olm session using signed Fallback key', () async {
      final bobBundle = await generateBobKeyBundle(isFallback: true);

      final session = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      expect(session, isNotNull);
      expect(session.sessionId, isNotEmpty);

      const message = 'Fallback prekey session test';
      final encrypted = session.encrypt(message);
      expect(encrypted.messageType, equals(0));

      final inboundResult = bobCrypto.rawAccount!.createInboundSession(
        theirIdentityKey: Curve25519PublicKey.fromBase64(aliceCrypto.curve25519IdentityKey!),
        preKeyMessageBase64: encrypted.ciphertext,
      );
      expect(inboundResult.plaintext, equals(message));
    });

    test('1.4 Full bidirectional message exchange between Alice and Bob', () async {
      final bobBundle = await generateBobKeyBundle();

      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      // 1. Alice -> Bob (Type 0 PreKeyMessage)
      const msg1 = 'Initial inquiry from Alice';
      final enc1 = aliceSession.encrypt(msg1);
      expect(enc1.messageType, equals(0));

      // 2. Bob processes inbound PreKeyMessage via OlmSessionService
      final inbound = await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc1.messageType,
        ciphertext: enc1.ciphertext,
      );
      expect(inbound.plaintext, equals(msg1));
      expect(inbound.session.sessionId, equals(aliceSession.sessionId));

      // 3. Bob -> Alice (Type 1 Normal Olm message)
      const msg2 = 'Reply from Bob';
      final enc2 = inbound.session.encrypt(msg2);
      expect(enc2.messageType, equals(1));

      // 4. Alice decrypts Bob reply
      final decryptedMsg2 = aliceSession.decrypt(
        messageType: enc2.messageType,
        ciphertext: enc2.ciphertext,
      );
      expect(decryptedMsg2, equals(msg2));
      expect(aliceSession.hasReceivedMessage, isTrue);

      // 5. Alice -> Bob continuation (Type 1 Normal Olm message)
      const msg3 = 'Third message: confirmed details';
      final enc3 = aliceSession.encrypt(msg3);
      expect(enc3.messageType, equals(1));

      final decryptedMsg3 = inbound.session.decrypt(
        messageType: enc3.messageType,
        ciphertext: enc3.ciphertext,
      );
      expect(decryptedMsg3, equals(msg3));
    });
  });

  group('2. Cryptographic Prekey & Context Authentication Rejections', () {
    test('2.1 Rejects outbound session creation if prekey signature is forged', () async {
      final bobBundle = await generateBobKeyBundle();

      // Forged prekey signature
      final tamperedBundle = PublicKeyBundle(
        deviceId: bobBundle.deviceId,
        userId: bobBundle.userId,
        identityKeys: bobBundle.identityKeys,
        bundleSignature: bobBundle.bundleSignature,
        claimedOneTimeKey: OneTimeKey(
          keyId: bobBundle.claimedOneTimeKey!.keyId,
          publicKey: bobBundle.claimedOneTimeKey!.publicKey,
          signature: base64Encode(Uint8List(64)), // invalid signature
        ),
        isFallback: bobBundle.isFallback,
      );

      expect(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: tamperedBundle,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('2.2 Rejects outbound session creation if identity bundle signature is invalid', () async {
      final bobBundle = await generateBobKeyBundle();

      final tamperedBundle = PublicKeyBundle(
        deviceId: bobBundle.deviceId,
        userId: bobBundle.userId,
        identityKeys: bobBundle.identityKeys,
        bundleSignature: base64Encode(Uint8List(64)), // invalid bundle signature
        claimedOneTimeKey: bobBundle.claimedOneTimeKey,
        isFallback: bobBundle.isFallback,
      );

      expect(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: tamperedBundle,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('2.3 Rejects outbound session creation if recipient context is mismatched', () async {
      final bobBundle = await generateBobKeyBundle();

      // Bundle userId does not match target recipientUserId
      expect(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: 'attacker_user_999',
          recipientDeviceId: bobDeviceId,
          keyBundle: bobBundle,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('2.4 Rejects outbound session creation if claimed prekey is missing', () async {
      final bobBundle = await generateBobKeyBundle();

      final malformedBundle = PublicKeyBundle(
        deviceId: bobBundle.deviceId,
        userId: bobBundle.userId,
        identityKeys: bobBundle.identityKeys,
        bundleSignature: bobBundle.bundleSignature,
        claimedOneTimeKey: null,
        isFallback: false,
      );

      expect(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: malformedBundle,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('2.5 Rejects outbound session if TOFU detects an identity key change', () async {
      // 1. Establish initial trusted identity for Bob
      await aliceVault.writeTrustedIdentity(
        aliceUserId,
        bobUserId,
        TrustedIdentity(
          userId: bobUserId,
          deviceId: bobDeviceId,
          ed25519Key: 'old_known_ed25519_key_string',
          curve25519Key: 'old_known_curve_key_string',
          firstObservedAt: DateTime.now(),
          lastVerifiedAt: DateTime.now(),
        ).toJson(),
      );

      // 2. New bundle with changed keys
      final bobBundle = await generateBobKeyBundle();

      expect(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: bobBundle,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('2.6 Rejects session creation if local crypto account is not ready', () async {
      aliceCrypto.clearInMemoryState();
      final bobBundle = await generateBobKeyBundle();

      expect(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: bobBundle,
        ),
        throwsA(isA<CryptoAccountNotReadyException>()),
      );
    });
  });

  group('3. Inbound PreKeyMessage Processing', () {
    test('3.1 Bob processes PreKeyMessage and establishes genuine inbound Olm session', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      const plaintext = 'Inbound processing test message';
      final enc = aliceSession.encrypt(plaintext);

      final result = await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );

      expect(result.plaintext, equals(plaintext));
      expect(result.sessionId, equals(aliceSession.sessionId));

      // Inbound session must be persisted in Bob vault
      final hasSession = await bobOlmService.hasSession(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        remoteUserId: aliceUserId,
        remoteDeviceId: aliceDeviceId,
      );
      expect(hasSession, isTrue);
    });

    test('3.2 Rejects inbound message if messageType is not 0', () async {
      expect(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
          senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
          messageType: 1, // Invalid for PreKeyMessage
          ciphertext: 'dummy_ciphertext',
        ),
        throwsA(isA<OlmSessionInvalidMessageException>()),
      );
    });

    test('3.3 Rejects inbound PreKeyMessage if ciphertext is malformed', () async {
      expect(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
          senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
          messageType: 0,
          ciphertext: 'corrupt_non_base64_message',
        ),
        throwsA(isA<OlmSessionInvalidMessageException>()),
      );
    });

    test('3.4 Rejects inbound PreKeyMessage if sender identity changes (TOFU violation)', () async {
      await bobVault.writeTrustedIdentity(
        bobUserId,
        aliceUserId,
        TrustedIdentity(
          userId: aliceUserId,
          deviceId: aliceDeviceId,
          ed25519Key: 'expected_alice_ed25519',
          curve25519Key: 'expected_alice_curve25519',
          firstObservedAt: DateTime.now(),
          lastVerifiedAt: DateTime.now(),
        ).toJson(),
      );

      expect(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
          senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
          messageType: 0,
          ciphertext: 'some_ciphertext',
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('3.5 Duplicate inbound PreKeyMessage with consumed OTK throws OlmSessionInvalidMessageException', () async {
      // Once an inbound session is established the local OTK is consumed.
      // A replay of the EXACT same PreKeyMessage ciphertext cannot be re-processed
      // because the OTK no longer exists in the account.
      // This is correct Olm/Vodozemac cryptographic behaviour — not a bug.
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      const plaintext = 'Testing duplicate PreKeyMessage';
      final enc = aliceSession.encrypt(plaintext);

      // First delivery — succeeds and consumes the OTK
      final firstResult = await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );
      expect(firstResult.plaintext, equals(plaintext));

      // Duplicate delivery of the EXACT same PreKeyMessage ciphertext:
      // The existing session cannot re-decrypt it (ratchet advanced),
      // and creating a new inbound session fails because the OTK is consumed.
      // The service must throw OlmSessionInvalidMessageException — never silently swallow it.
      await expectLater(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
          senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
          messageType: enc.messageType,
          ciphertext: enc.ciphertext,
        ),
        throwsA(isA<OlmSessionInvalidMessageException>()),
      );
    });
  });

  group('4. Encrypted Session Persistence, Invariance, & Restoration', () {
    test('4.1 Session is persisted encrypted, restored from vault, and session ID is invariant', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final originalSessionId = aliceSession.sessionId;

      // Wipe in-memory session cache
      aliceOlmService.clearInMemorySessions();

      // Retrieve from vault (triggers unpickling)
      final restoredSession = await aliceOlmService.getSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );

      expect(restoredSession, isNotNull);
      expect(restoredSession!.sessionId, equals(originalSessionId));
    });

    test('4.2 Restored sessions maintain cryptographic state and continue ratcheted exchange', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      const msg1 = 'Initial message before restart';
      final enc1 = aliceSession.encrypt(msg1);

      final bobInbound = await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc1.messageType,
        ciphertext: enc1.ciphertext,
      );
      expect(bobInbound.plaintext, equals(msg1));

      // Simulate app restart for BOTH Alice and Bob
      aliceOlmService.clearInMemorySessions();
      bobOlmService.clearInMemorySessions();

      final restoredAliceSession = await aliceOlmService.getSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      final restoredBobSession = await bobOlmService.getSession(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        remoteUserId: aliceUserId,
        remoteDeviceId: aliceDeviceId,
      );

      expect(restoredAliceSession, isNotNull);
      expect(restoredBobSession, isNotNull);

      // Bob replies using restored session
      const replyMsg = 'Reply from restored Bob session';
      final encReply = restoredBobSession!.encrypt(replyMsg);
      expect(encReply.messageType, equals(1));

      final decryptedReply = restoredAliceSession!.decrypt(
        messageType: encReply.messageType,
        ciphertext: encReply.ciphertext,
      );
      expect(decryptedReply, equals(replyMsg));
    });

    test('4.3 Corrupted session pickle in storage throws OlmSessionPersistenceException', () async {
      final bobBundle = await generateBobKeyBundle();
      await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      // Tamper with the stored pickle in vault
      await aliceVault.writeOlmSessionPickle(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
        pickle: 'corrupted_garbage_pickle_data',
      );

      aliceOlmService.clearInMemorySessions();

      expect(
        () => aliceOlmService.getSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        throwsA(isA<OlmSessionPersistenceException>()),
      );
    });

    test('4.4 Corrupted session pickle key in storage throws OlmSessionPersistenceException', () async {
      final bobBundle = await generateBobKeyBundle();
      await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      // Tamper with the 32-byte AES key
      await aliceVault.writeOlmSessionPickleKey(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
        pickleKey: Uint8List.fromList(List.filled(32, 0)),
      );

      aliceOlmService.clearInMemorySessions();

      expect(
        () => aliceOlmService.getSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        throwsA(isA<OlmSessionPersistenceException>()),
      );
    });

    test('4.5 Vault write failure during session persistence throws OlmSessionPersistenceException', () async {
      final bobBundle = await generateBobKeyBundle();
      // Set only the session-writes flag so TOFU succeeds, but the
      // session pickle/key/metadata write correctly throws OlmSessionPersistenceException.
      aliceVault.failSessionWrites = true;

      await expectLater(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: bobBundle,
        ),
        throwsA(isA<OlmSessionPersistenceException>()),
      );
    });
  });

  group('5. Context Isolation & Multi-User Security', () {
    test('5.1 User B cannot access User A sessions on the same physical device', () async {
      final sharedVault = _MockOlmVault();

      // Alice creates session on the device
      final aliceCryptoService = CryptoAccountService.withVault(sharedVault);
      await aliceCryptoService.initialize();
      await aliceCryptoService.loadOrCreateAccount(
        userId: 'user_alice',
        deviceId: 'shared_device_01',
      );
      final aliceService = OlmSessionService.withDependencies(
        cryptoAccountService: aliceCryptoService,
        vault: sharedVault,
      );

      final bobBundle = await generateBobKeyBundle();
      await aliceService.createOutboundSession(
        currentUserId: 'user_alice',
        currentDeviceId: 'shared_device_01',
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      // Now Eve logs into the SAME physical device ('shared_device_01')
      final eveCryptoService = CryptoAccountService.withVault(sharedVault);
      await eveCryptoService.initialize();
      await eveCryptoService.loadOrCreateAccount(
        userId: 'user_eve',
        deviceId: 'shared_device_01',
      );
      final eveService = OlmSessionService.withDependencies(
        cryptoAccountService: eveCryptoService,
        vault: sharedVault,
      );

      // Eve attempts to retrieve Alice's session with Bob
      final eveAttempt = await eveService.getSession(
        currentUserId: 'user_eve',
        currentDeviceId: 'shared_device_01',
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );

      // Must be null (strictly isolated)
      expect(eveAttempt, isNull);
    });

    test('5.2 deleteSession removes session from cache and vault', () async {
      final bobBundle = await generateBobKeyBundle();
      await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      expect(
        await aliceOlmService.hasSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isTrue,
      );

      await aliceOlmService.deleteSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );

      expect(
        await aliceOlmService.hasSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isFalse,
      );
    });
  });

  group('6. Phase 4C.1 Hardening Tests', () {
    test('6.1 Storage key collision resistance with underscores in identifiers', () async {
      final vault = _MockOlmVault();
      final keyA = vault.debugSessionKey('u_a', 'b', 'c', 'd');
      final keyB = vault.debugSessionKey('u', 'a_b', 'c', 'd');
      expect(keyA, isNot(equals(keyB)));
      expect(keyA, equals('3:u_a|1:b|1:c|1:d'));
      expect(keyB, equals('1:u|3:a_b|1:c|1:d'));

      // Also verify via OlmSessionService that sessions do not collide
      final bobBundle = await generateBobKeyBundle();
      final service = OlmSessionService.withDependencies(
        cryptoAccountService: aliceCrypto,
        vault: vault,
      );
      await service.createOutboundSession(
        currentUserId: 'u_a',
        currentDeviceId: 'b',
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      service.clearInMemorySessions();

      // Different split ('u', 'a_b') must NOT see ('u_a', 'b')'s session
      expect(
        await service.getSession(
          currentUserId: 'u',
          currentDeviceId: 'a_b',
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isNull,
      );
    });

    test('6.2 Inbound PreKeyMessage without Ed25519 records Curve25519-only TOFU', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final enc = aliceSession.encrypt('Hello without Ed25519');

      final inboundResult = await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        // senderEd25519IdentityKey intentionally omitted
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );

      expect(inboundResult.plaintext, equals('Hello without Ed25519'));

      final tofu = await bobVault.readTrustedIdentity(bobUserId, aliceUserId);
      expect(tofu, isNotNull);
      expect(tofu!['curve25519Key'], equals(aliceCrypto.curve25519IdentityKey!));
      expect(tofu['ed25519Key'], equals(''));
    });

    test('6.3 Verified outbound bundle upgrades Curve25519-only TOFU with Ed25519', () async {
      // First Bob receives an inbound message from Alice with no Ed25519
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final enc = aliceSession.encrypt('Initial inbound');

      await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );

      // Now Bob fetches Alice's signed bundle and establishes an outbound session
      final aliceEd25519 = aliceCrypto.ed25519IdentityKey!;
      final aliceCurve25519 = aliceCrypto.curve25519IdentityKey!;
      final aliceBundleSig = aliceCrypto.signIdentityBundle(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
      );
      final signedOtks = await aliceCrypto.generateAndStoreSignedOneTimeKeys(
        count: 1,
        userId: aliceUserId,
        deviceId: aliceDeviceId,
      );
      final firstOtk = signedOtks.first;

      final aliceBundle = PublicKeyBundle(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        identityKeys: DeviceIdentityKeys(
          curve25519: aliceCurve25519,
          ed25519: aliceEd25519,
        ),
        bundleSignature: aliceBundleSig,
        claimedOneTimeKey: OneTimeKey(
          keyId: firstOtk['keyId']!,
          publicKey: firstOtk['publicKey']!,
          signature: firstOtk['signature']!,
        ),
      );

      await bobOlmService.createOutboundSession(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        recipientUserId: aliceUserId,
        recipientDeviceId: aliceDeviceId,
        keyBundle: aliceBundle,
      );

      final upgradedTofu = await bobVault.readTrustedIdentity(bobUserId, aliceUserId);
      expect(upgradedTofu!['ed25519Key'], equals(aliceEd25519));
      expect(upgradedTofu['curve25519Key'], equals(aliceCurve25519));
    });

    test('6.4 Inbound Curve25519 mismatch against TOFU throws OlmSessionSecurityException', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final enc = aliceSession.encrypt('First');

      await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );

      // Attacker sends another PreKeyMessage claiming to be Alice with a different Curve25519 key
      await expectLater(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: 'fake_different_curve25519_key',
          messageType: enc.messageType,
          ciphertext: enc.ciphertext,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('6.5 Inbound Ed25519 mismatch against pinned TOFU throws OlmSessionSecurityException', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final enc = aliceSession.encrypt('First');

      await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );

      await expectLater(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
          senderEd25519IdentityKey: 'different_ed25519_key',
          messageType: enc.messageType,
          ciphertext: enc.ciphertext,
        ),
        throwsA(isA<OlmSessionSecurityException>()),
      );
    });

    test('6.6 Existing-session OlmSessionPersistenceException is not swallowed', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final enc1 = aliceSession.encrypt('Message 1');

      await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc1.messageType,
        ciphertext: enc1.ciphertext,
      );

      // Second PreKeyMessage decryptable by existing session, but session persistence fails
      final enc2 = aliceSession.encrypt('Message 2');
      bobVault.failSessionWrites = true;

      await expectLater(
        () => bobOlmService.processInboundPreKeyMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          senderUserId: aliceUserId,
          senderDeviceId: aliceDeviceId,
          senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
          senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
          messageType: enc2.messageType,
          ciphertext: enc2.ciphertext,
        ),
        throwsA(isA<OlmSessionPersistenceException>()),
      );
    });

    test('6.7 Partial write (pickle fails after key written) cleans up orphaned key', () async {
      final bobBundle = await generateBobKeyBundle();
      aliceVault.failPickleWrites = true;

      await expectLater(
        () => aliceOlmService.createOutboundSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          keyBundle: bobBundle,
        ),
        throwsA(isA<OlmSessionPersistenceException>()),
      );

      // Verify orphaned pickle key was cleaned up
      final orphanedKey = await aliceVault.readOlmSessionPickleKey(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      expect(orphanedKey, isNull);

      aliceVault.failPickleWrites = false;
      expect(
        await aliceOlmService.getSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isNull,
      );
    });

    test('6.8 Inconsistent storage state (only pickle without key) is cleaned up and returns null', () async {
      await aliceVault.writeOlmSessionPickle(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
        pickle: 'orphaned_pickle_without_key',
      );

      final session = await aliceOlmService.getSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      expect(session, isNull);

      // Orphaned pickle should have been removed
      final remainingPickle = await aliceVault.readOlmSessionPickle(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      expect(remainingPickle, isNull);
    });

    test('6.9 Missing session metadata still allows session restoration from pickle + key', () async {
      final bobBundle = await generateBobKeyBundle();
      final created = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      // Delete only metadata
      await aliceVault.deleteOlmSessionMetadata(
        userId: aliceUserId,
        deviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      aliceOlmService.clearInMemorySessions();

      final restored = await aliceOlmService.getSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      expect(restored, isNotNull);
      expect(restored!.sessionId, equals(created.sessionId));
    });

    test('6.10 Pre-existing local sessions remain persisted (revocation limitation R5)', () async {
      final bobBundle = await generateBobKeyBundle();
      final aliceSession = await aliceOlmService.createOutboundSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );
      final enc = aliceSession.encrypt('Before revocation');

      // Bob establishes inbound session before any backend revocation occurs
      final inbound = await bobOlmService.processInboundPreKeyMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        senderCurve25519IdentityKey: aliceCrypto.curve25519IdentityKey!,
        senderEd25519IdentityKey: aliceCrypto.ed25519IdentityKey!,
        messageType: enc.messageType,
        ciphertext: enc.ciphertext,
      );
      expect(inbound.plaintext, equals('Before revocation'));

      // Even after clearing memory, Bob's pre-existing local session remains in vault
      bobOlmService.clearInMemorySessions();
      expect(
        await bobOlmService.hasSession(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          remoteUserId: aliceUserId,
          remoteDeviceId: aliceDeviceId,
        ),
        isTrue,
      );
    });
  });
}
