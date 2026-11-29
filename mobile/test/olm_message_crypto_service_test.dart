// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:vodozemac/vodozemac.dart';

import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:lumen_studio/app/services/olm_session_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── In-Memory Isolated Vault for Olm Message Crypto Tests ──────────────────

class _MockMessageVault extends SecureVaultService {
  _MockMessageVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, Map<String, dynamic>> _trustedIdentities = {};
  final Map<String, String> _sessionPickles = {};
  final Map<String, Uint8List> _sessionPickleKeys = {};
  final Map<String, Map<String, dynamic>> _sessionMetadata = {};

  bool failSessionWrites = false;

  String _accountKey(String uid, String did) => '${uid.length}:$uid|${did.length}:$did';
  String _sessionKey(String uid, String did, String ruid, String rdid) =>
      '${uid.length}:$uid|${did.length}:$did|${ruid.length}:$ruid|${rdid.length}:$rdid';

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
    _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId'] =
        data;
  }

  @override
  Future<Map<String, dynamic>?> readTrustedIdentity(
    String currentUserId,
    String targetUserId,
  ) async =>
      _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId'];

  @override
  Future<void> writeDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required Map<String, dynamic> data,
  }) async {
    _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId|$targetDeviceId'] =
        data;
    _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId'] =
        data;
  }

  @override
  Future<Map<String, dynamic>?> readDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
  }) async {
    return _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId|$targetDeviceId'] ??
        _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId'];
  }

  @override
  Future<void> writeOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String pickle,
  }) async {
    if (failSessionWrites) throw Exception('Simulated vault pickle write failure');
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
    if (failSessionWrites) throw Exception('Simulated vault key write failure');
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
    if (failSessionWrites) throw Exception('Simulated vault metadata write failure');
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

  const aliceUserId = 'user_alice_100';
  const aliceDeviceId = 'dev_alice_01';
  const bobUserId = 'user_bob_200';
  const bobDeviceId = 'dev_bob_01';

  late _MockMessageVault aliceVault;
  late CryptoAccountService aliceCrypto;
  late OlmSessionService aliceOlm;
  late OlmMessageCryptoService aliceMsgCrypto;

  late _MockMessageVault bobVault;
  late CryptoAccountService bobCrypto;
  late OlmSessionService bobOlm;
  late OlmMessageCryptoService bobMsgCrypto;

  setUp(() async {
    aliceVault = _MockMessageVault();
    aliceCrypto = CryptoAccountService.withVault(aliceVault);
    await aliceCrypto.initialize();
    await aliceCrypto.loadOrCreateAccount(userId: aliceUserId, deviceId: aliceDeviceId);
    aliceOlm = OlmSessionService.withDependencies(
      cryptoAccountService: aliceCrypto,
      vault: aliceVault,
    );
    aliceMsgCrypto = OlmMessageCryptoService.withDependencies(
      olmSessionService: aliceOlm,
      cryptoAccountService: aliceCrypto,
      vault: aliceVault,
    );

    bobVault = _MockMessageVault();
    bobCrypto = CryptoAccountService.withVault(bobVault);
    await bobCrypto.initialize();
    await bobCrypto.loadOrCreateAccount(userId: bobUserId, deviceId: bobDeviceId);
    bobOlm = OlmSessionService.withDependencies(
      cryptoAccountService: bobCrypto,
      vault: bobVault,
    );
    bobMsgCrypto = OlmMessageCryptoService.withDependencies(
      olmSessionService: bobOlm,
      cryptoAccountService: bobCrypto,
      vault: bobVault,
    );
  });

  Future<PublicKeyBundle> generateBobKeyBundle() async {
    final ed25519 = bobCrypto.ed25519IdentityKey!;
    final curve25519 = bobCrypto.curve25519IdentityKey!;
    final bundleSig = bobCrypto.signIdentityBundle(
      userId: bobUserId,
      deviceId: bobDeviceId,
    );
    final signedOtks = await bobCrypto.generateAndStoreSignedOneTimeKeys(
      count: 3,
      userId: bobUserId,
      deviceId: bobDeviceId,
    );
    final firstOtk = signedOtks.first;
    return PublicKeyBundle(
      deviceId: bobDeviceId,
      userId: bobUserId,
      identityKeys: DeviceIdentityKeys(ed25519: ed25519, curve25519: curve25519),
      bundleSignature: bundleSig,
      claimedOneTimeKey: OneTimeKey(
        keyId: firstOtk['keyId']!,
        publicKey: firstOtk['publicKey']!,
        signature: firstOtk['signature']!,
      ),
    );
  }

  Future<Session> establishAliceToBobSession() async {
    final bobBundle = await generateBobKeyBundle();
    return aliceOlm.createOutboundSession(
      currentUserId: aliceUserId,
      currentDeviceId: aliceDeviceId,
      recipientUserId: bobUserId,
      recipientDeviceId: bobDeviceId,
      keyBundle: bobBundle,
    );
  }

  group('1. Genuine Outbound/Inbound Encryption & Decryption', () {
    test('1.1 Encrypts PreKeyMessage (type 0), decrypts on Bob, and exchanges type 1 messages', () async {
      await establishAliceToBobSession();

      const secret1 = 'Top secret hello from Alice!';
      final enc1 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: secret1,
      );

      expect(enc1.olmMessageType, equals(0));
      expect(enc1.envelope.version, equals(1));
      expect(enc1.envelope.algorithm, equals('olm.v1'));
      expect(enc1.envelope.messageType, equals(0));
      expect(enc1.envelope.ciphertext, isNotEmpty);

      // Plaintext must NEVER appear in the serialized envelope
      final serializedEnvelope = jsonEncode(enc1.envelope.toJson());
      expect(serializedEnvelope.contains(secret1), isFalse);

      // Bob decrypts initial PreKeyMessage
      final dec1 = await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc1.envelope,
      );
      expect(dec1.plaintext, equals(secret1));
      expect(dec1.sessionId, equals(enc1.sessionId));
      expect(dec1.senderUserId, equals(aliceUserId));
      expect(dec1.senderDeviceId, equals(aliceDeviceId));
      expect(dec1.isTofuVerified, isTrue);

      // Bob replies -> normal message (type 1)
      const secret2 = 'Reply from Bob over established ratchet!';
      final enc2 = await bobMsgCrypto.encryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        recipientUserId: aliceUserId,
        recipientDeviceId: aliceDeviceId,
        plaintext: secret2,
      );
      expect(enc2.olmMessageType, equals(1));
      expect(jsonEncode(enc2.envelope.toJson()).contains(secret2), isFalse);

      final dec2 = await aliceMsgCrypto.decryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        envelope: enc2.envelope,
      );
      expect(dec2.plaintext, equals(secret2));
      expect(dec2.olmMessageType, equals(1));

      // Alice sends next message -> now type 1 because Alice has received from Bob
      const secret3 = 'Alice follow-up after ratchet step!';
      final enc3 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: secret3,
      );
      expect(enc3.olmMessageType, equals(1));

      final dec3 = await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc3.envelope,
      );
      expect(dec3.plaintext, equals(secret3));
    });
  });

  group('2. Envelope, Version, Ciphertext & Payload Validation', () {
    test('2.1 Rejects invalid protocol version, algorithm, messageType, and empty ciphertext', () async {
      await establishAliceToBobSession();
      final enc = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Valid message',
      );
      final base = enc.envelope;

      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 99,
            algorithm: base.algorithm,
            messageType: base.messageType,
            ciphertext: base.ciphertext,
            sessionId: base.sessionId,
            senderUserId: base.senderUserId,
            senderDeviceId: base.senderDeviceId,
            recipientUserId: base.recipientUserId,
            recipientDeviceId: base.recipientDeviceId,
            senderCurve25519Key: base.senderCurve25519Key,
          ),
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );

      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 1,
            algorithm: 'plaintext',
            messageType: base.messageType,
            ciphertext: base.ciphertext,
            sessionId: base.sessionId,
            senderUserId: base.senderUserId,
            senderDeviceId: base.senderDeviceId,
            recipientUserId: base.recipientUserId,
            recipientDeviceId: base.recipientDeviceId,
            senderCurve25519Key: base.senderCurve25519Key,
          ),
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );

      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 1,
            algorithm: base.algorithm,
            messageType: 2,
            ciphertext: base.ciphertext,
            sessionId: base.sessionId,
            senderUserId: base.senderUserId,
            senderDeviceId: base.senderDeviceId,
            recipientUserId: base.recipientUserId,
            recipientDeviceId: base.recipientDeviceId,
            senderCurve25519Key: base.senderCurve25519Key,
          ),
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );

      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 1,
            algorithm: base.algorithm,
            messageType: base.messageType,
            ciphertext: '   ',
            sessionId: base.sessionId,
            senderUserId: base.senderUserId,
            senderDeviceId: base.senderDeviceId,
            recipientUserId: base.recipientUserId,
            recipientDeviceId: base.recipientDeviceId,
            senderCurve25519Key: base.senderCurve25519Key,
          ),
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );
    });

    test('2.2 Rejects malformed JSON envelope via OlmCiphertextEnvelope.fromJson', () {
      expect(
        () => OlmCiphertextEnvelope.fromJson({'v': '1', 'algorithm': 123}),
        throwsA(isA<OlmMessageValidationException>()),
      );
    });

    test('2.3 Rejects corrupted ciphertext without creating arbitrary session', () async {
      final forgedEnvelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 0,
        ciphertext: 'not_valid_olm_ciphertext_base64',
        sessionId: 'fake_session_id',
        senderUserId: aliceUserId,
        senderDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        senderCurve25519Key: aliceCrypto.curve25519IdentityKey!,
      );

      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: forgedEnvelope,
        ),
        throwsA(isA<OlmMessageDecryptionException>()),
      );

      expect(
        await bobOlm.hasSession(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          remoteUserId: aliceUserId,
          remoteDeviceId: aliceDeviceId,
        ),
        isFalse,
      );
    });

    test('2.4 Rejects malformed inner decrypted payload and inner context tampering', () async {
      final session = await establishAliceToBobSession();

      // Encrypt raw non-JSON string directly with native Session
      final nonJsonEnc = session.encrypt('raw_plaintext_not_json');
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 1,
            algorithm: 'olm.v1',
            messageType: nonJsonEnc.messageType,
            ciphertext: nonJsonEnc.ciphertext,
            sessionId: session.sessionId,
            senderUserId: aliceUserId,
            senderDeviceId: aliceDeviceId,
            recipientUserId: bobUserId,
            recipientDeviceId: bobDeviceId,
            senderCurve25519Key: aliceCrypto.curve25519IdentityKey!,
          ),
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );

      // Encrypt valid JSON payload but with mismatched inner senderUserId
      final tamperedInner = jsonEncode({
        'v': 1,
        'type': 'chat.text',
        'senderUserId': 'impostor_user',
        'senderDeviceId': aliceDeviceId,
        'recipientUserId': bobUserId,
        'recipientDeviceId': bobDeviceId,
        'sessionId': session.sessionId,
        'senderCurve25519Key': aliceCrypto.curve25519IdentityKey!,
        'body': 'Spoofed inner sender',
        'timestampMs': DateTime.now().millisecondsSinceEpoch,
      });
      final tamperedEnc = session.encrypt(tamperedInner);
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 1,
            algorithm: 'olm.v1',
            messageType: tamperedEnc.messageType,
            ciphertext: tamperedEnc.ciphertext,
            sessionId: session.sessionId,
            senderUserId: aliceUserId,
            senderDeviceId: aliceDeviceId,
            recipientUserId: bobUserId,
            recipientDeviceId: bobDeviceId,
            senderCurve25519Key: aliceCrypto.curve25519IdentityKey!,
          ),
        ),
        throwsA(isA<OlmMessageContextMismatchException>()),
      );
    });
  });

  group('3. Context, Identity & Missing Session Guards', () {
    test('3.1 Rejects missing session on encryptMessage and on messageType 1 decryptMessage', () async {
      await expectLater(
        () => aliceMsgCrypto.encryptMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'No session exists',
        ),
        throwsA(isA<OlmMessageSessionNotFoundException>()),
      );

      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: 1,
            algorithm: 'olm.v1',
            messageType: 1,
            ciphertext: 'some_ciphertext',
            sessionId: 'missing_session',
            senderUserId: aliceUserId,
            senderDeviceId: aliceDeviceId,
            recipientUserId: bobUserId,
            recipientDeviceId: bobDeviceId,
            senderCurve25519Key: aliceCrypto.curve25519IdentityKey!,
          ),
        ),
        throwsA(isA<OlmMessageSessionNotFoundException>()),
      );
    });

    test('3.2 Rejects recipient, expected sender, and sessionId mismatches', () async {
      await establishAliceToBobSession();
      final enc = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Context check',
      );

      // Wrong recipient context
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: 'wrong_user',
          currentDeviceId: bobDeviceId,
          envelope: enc.envelope,
        ),
        throwsA(isA<OlmMessageContextMismatchException>()),
      );

      // Expected sender mismatch
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: enc.envelope,
          expectedSenderUserId: 'someone_else',
        ),
        throwsA(isA<OlmMessageContextMismatchException>()),
      );

      // Expected sessionId mismatch
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: enc.envelope,
          expectedSessionId: 'wrong_session_id',
        ),
        throwsA(isA<OlmMessageContextMismatchException>()),
      );

      // Establish Bob's session validly first, then send an envelope with wrong sessionId
      await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc.envelope,
      );
      final enc2 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Second msg',
      );
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: enc2.envelope.version,
            algorithm: enc2.envelope.algorithm,
            messageType: enc2.envelope.messageType,
            ciphertext: enc2.envelope.ciphertext,
            sessionId: 'tampered_session_id',
            senderUserId: enc2.envelope.senderUserId,
            senderDeviceId: enc2.envelope.senderDeviceId,
            recipientUserId: enc2.envelope.recipientUserId,
            recipientDeviceId: enc2.envelope.recipientDeviceId,
            senderCurve25519Key: enc2.envelope.senderCurve25519Key,
          ),
        ),
        throwsA(isA<OlmMessageContextMismatchException>()),
      );
    });

    test('3.3 Rejects TOFU Curve25519 identity mismatch', () async {
      await establishAliceToBobSession();
      final enc = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Hello Bob',
      );
      await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc.envelope,
      );

      // Attempt decrypt with a different Curve25519 key for Alice
      final enc2 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Follow up',
      );
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: OlmCiphertextEnvelope(
            version: enc2.envelope.version,
            algorithm: enc2.envelope.algorithm,
            messageType: enc2.envelope.messageType,
            ciphertext: enc2.envelope.ciphertext,
            sessionId: enc2.envelope.sessionId,
            senderUserId: enc2.envelope.senderUserId,
            senderDeviceId: enc2.envelope.senderDeviceId,
            recipientUserId: enc2.envelope.recipientUserId,
            recipientDeviceId: enc2.envelope.recipientDeviceId,
            senderCurve25519Key: 'forged_curve25519_key',
          ),
        ),
        throwsA(isA<OlmMessageSecurityException>()),
      );
    });

    test('3.4 Rejects empty plaintext or empty user/device context', () async {
      await establishAliceToBobSession();
      await expectLater(
        () => aliceMsgCrypto.encryptMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: '',
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );

      await expectLater(
        () => aliceMsgCrypto.encryptMessage(
          currentUserId: '  ',
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'hi',
        ),
        throwsA(isA<OlmMessageValidationException>()),
      );
    });
  });

  group('4. Session Restoration, Isolation & Replay Behavior', () {
    test('4.1 Restores sessions from encrypted pickles across restarts and continues ratchet', () async {
      await establishAliceToBobSession();
      final enc1 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Before restart',
      );
      await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc1.envelope,
      );

      // Simulate full app restart on both sides
      aliceOlm.clearInMemorySessions();
      bobOlm.clearInMemorySessions();

      final enc2 = await bobMsgCrypto.encryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        recipientUserId: aliceUserId,
        recipientDeviceId: aliceDeviceId,
        plaintext: 'After restart',
      );
      final dec2 = await aliceMsgCrypto.decryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        envelope: enc2.envelope,
      );
      expect(dec2.plaintext, equals('After restart'));
    });

    test('4.2 Repeated ciphertext replay fails after ratchet advances', () async {
      await establishAliceToBobSession();
      final enc1 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'One-time message',
      );

      // First decryption succeeds
      final dec1 = await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc1.envelope,
      );
      expect(dec1.plaintext, equals('One-time message'));

      // Replay of the exact same envelope fails
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: enc1.envelope,
        ),
        throwsA(isA<OlmMessageDecryptionException>()),
      );
    });

    test('4.3 Cross-user isolation on shared vault prevents Eve from accessing Alice session', () async {
      final sharedVault = _MockMessageVault();
      final aliceC = CryptoAccountService.withVault(sharedVault);
      await aliceC.initialize();
      await aliceC.loadOrCreateAccount(userId: 'alice', deviceId: 'shared_dev');
      final aliceS = OlmSessionService.withDependencies(cryptoAccountService: aliceC, vault: sharedVault);
      final aliceM = OlmMessageCryptoService.withDependencies(
        olmSessionService: aliceS,
        cryptoAccountService: aliceC,
        vault: sharedVault,
      );

      final bobBundle = await generateBobKeyBundle();
      await aliceS.createOutboundSession(
        currentUserId: 'alice',
        currentDeviceId: 'shared_dev',
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        keyBundle: bobBundle,
      );

      final aliceEnc = await aliceM.encryptMessage(
        currentUserId: 'alice',
        currentDeviceId: 'shared_dev',
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Alice own message',
      );
      expect(aliceEnc.envelope.ciphertext, isNotEmpty);

      final eveC = CryptoAccountService.withVault(sharedVault);
      await eveC.initialize();
      await eveC.loadOrCreateAccount(userId: 'eve', deviceId: 'shared_dev');
      final eveS = OlmSessionService.withDependencies(cryptoAccountService: eveC, vault: sharedVault);
      final eveM = OlmMessageCryptoService.withDependencies(
        olmSessionService: eveS,
        cryptoAccountService: eveC,
        vault: sharedVault,
      );

      await expectLater(
        () => eveM.encryptMessage(
          currentUserId: 'eve',
          currentDeviceId: 'shared_dev',
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'Hijack attempt',
        ),
        throwsA(isA<OlmMessageSessionNotFoundException>()),
      );
    });
  });

  group('5. Ratchet Safety & Persistence Failure Quarantine', () {
    test('5.1 Encryption persistence failure quarantines session and blocks unsafe reuse', () async {
      await establishAliceToBobSession();
      aliceVault.failSessionWrites = true;

      await expectLater(
        () => aliceMsgCrypto.encryptMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'Should fail to persist',
        ),
        throwsA(isA<OlmMessagePersistenceException>()),
      );

      expect(
        aliceMsgCrypto.isSessionQuarantined(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isTrue,
      );

      // Even after storage recovers, reusing the stale/diverged session is blocked
      aliceVault.failSessionWrites = false;
      await expectLater(
        () => aliceMsgCrypto.encryptMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'Unsafe retry',
        ),
        throwsA(isA<OlmMessageRatchetQuarantinedException>()),
      );

      // Explicit recovery: delete session + clear quarantine + re-establish
      await aliceOlm.deleteSession(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      aliceMsgCrypto.clearQuarantine(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );
      await establishAliceToBobSession();

      final recovered = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Recovered cleanly',
      );
      expect(recovered.envelope.ciphertext, isNotEmpty);
    });

    test('5.2 Decryption persistence failure quarantines session and blocks unsafe reuse', () async {
      await establishAliceToBobSession();
      final enc1 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Establish Bob session',
      );
      await bobMsgCrypto.decryptMessage(
        currentUserId: bobUserId,
        currentDeviceId: bobDeviceId,
        envelope: enc1.envelope,
      );

      final enc2 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Fail on Bob persist',
      );

      bobVault.failSessionWrites = true;
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: enc2.envelope,
        ),
        throwsA(isA<OlmMessagePersistenceException>()),
      );

      expect(
        bobMsgCrypto.isSessionQuarantined(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          remoteUserId: aliceUserId,
          remoteDeviceId: aliceDeviceId,
        ),
        isTrue,
      );

      // Even after storage recovers, reusing the quarantined session is blocked
      bobVault.failSessionWrites = false;
      final enc3 = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Next message',
      );
      await expectLater(
        () => bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: enc3.envelope,
        ),
        throwsA(isA<OlmMessageRatchetQuarantinedException>()),
      );
    });

    test('5.3 Concurrency on same session safely sequences ratchet mutations without corruption', () async {
      await establishAliceToBobSession();

      // Launch 5 concurrent encryptMessage calls on the exact same session
      final futures = List.generate(5, (i) => aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Concurrent message #$i',
      ));

      final results = await Future.wait(futures);
      expect(results.length, equals(5));

      // Bob decrypts them in order of production
      for (int i = 0; i < 5; i++) {
        final dec = await bobMsgCrypto.decryptMessage(
          currentUserId: bobUserId,
          currentDeviceId: bobDeviceId,
          envelope: results[i].envelope,
        );
        expect(dec.plaintext, equals('Concurrent message #$i'));
      }
    });

    test('5.4 clearQuarantineSafely rejects clearing while persisted session exists', () async {
      await establishAliceToBobSession();
      aliceVault.failSessionWrites = true;

      await expectLater(
        () => aliceMsgCrypto.encryptMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'Trigger quarantine',
        ),
        throwsA(isA<OlmMessagePersistenceException>()),
      );

      aliceVault.failSessionWrites = false;

      // Attempting to clear quarantine safely while stale session remains in vault must throw
      await expectLater(
        () => aliceMsgCrypto.clearQuarantineSafely(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        throwsA(isA<OlmMessageSecurityException>()),
      );

      expect(
        aliceMsgCrypto.isSessionQuarantined(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isTrue,
      );

      // Safe recovery via deleteSessionAndClearQuarantine
      await aliceMsgCrypto.deleteSessionAndClearQuarantine(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        remoteUserId: bobUserId,
        remoteDeviceId: bobDeviceId,
      );

      expect(
        aliceMsgCrypto.isSessionQuarantined(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isFalse,
      );
    });

    test('5.5 getValidSession respects quarantine status', () async {
      await establishAliceToBobSession();
      expect(
        await aliceMsgCrypto.getValidSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isNotNull,
      );

      aliceVault.failSessionWrites = true;
      try {
        await aliceMsgCrypto.encryptMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          plaintext: 'Trigger quarantine',
        );
      } catch (_) {}

      // Once quarantined, getValidSession returns null
      expect(
        await aliceMsgCrypto.getValidSession(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          remoteUserId: bobUserId,
          remoteDeviceId: bobDeviceId,
        ),
        isNull,
      );
    });
  });
}
