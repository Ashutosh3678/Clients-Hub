// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:vodozemac/vodozemac.dart';

import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/encrypted_chat_transport_service.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:lumen_studio/app/services/olm_session_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── Mock In-Memory Vault ───────────────────────────────────────────────────

class _MockTransportVault extends SecureVaultService {
  _MockTransportVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, Map<String, dynamic>> _trustedIdentities = {};
  final Map<String, String> _sessionPickles = {};
  final Map<String, Uint8List> _sessionPickleKeys = {};
  final Map<String, Map<String, dynamic>> _sessionMetadata = {};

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
  Future<void> writeOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String pickle,
  }) async {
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

// ── Mock ChatSocketClient ──────────────────────────────────────────────────

class _MockSocketClient implements ChatSocketClient {
  bool connected = true;

  final StreamController<Map<String, dynamic>> _onReceive =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _onAck =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _onError =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _onDeliveryReceipt =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<Map<String, dynamic>> _onReadReceipt =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<bool> _onConnState =
      StreamController<bool>.broadcast();

  final List<({String event, Map<String, dynamic> data})> emittedEvents = [];

  @override
  bool get isConnected => connected;

  @override
  Stream<Map<String, dynamic>> get onMessageReceive => _onReceive.stream;
  @override
  Stream<Map<String, dynamic>> get onMessageAck => _onAck.stream;
  @override
  Stream<Map<String, dynamic>> get onMessageError => _onError.stream;
  @override
  Stream<Map<String, dynamic>> get onDeliveryReceipt => _onDeliveryReceipt.stream;
  @override
  Stream<Map<String, dynamic>> get onReadReceipt => _onReadReceipt.stream;
  @override
  Stream<bool> get connectionStateStream => _onConnState.stream;

  @override
  void emit(String event, Map<String, dynamic> data) {
    emittedEvents.add((event: event, data: data));
  }

  void simulateReceive(Map<String, dynamic> data) => _onReceive.add(data);
  void simulateAck(Map<String, dynamic> data) => _onAck.add(data);
  void simulateError(Map<String, dynamic> data) => _onError.add(data);

  @override
  Future<void> connect() async {
    connected = true;
    _onConnState.add(true);
  }

  @override
  Future<void> disconnect() async {
    connected = false;
    _onConnState.add(false);
  }

  void dispose() {
    _onReceive.close();
    _onAck.close();
    _onError.close();
    _onDeliveryReceipt.close();
    _onReadReceipt.close();
    _onConnState.close();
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

  const aliceUserId = 'user_alice_555';
  const aliceDeviceId = 'dev_alice_desk';
  const bobUserId = 'user_bob_777';
  const bobDeviceId = 'dev_bob_phone';
  const conversationId = '64a8f9001122334455667788';

  late _MockTransportVault aliceVault;
  late CryptoAccountService aliceCrypto;
  late OlmSessionService aliceOlm;
  late OlmMessageCryptoService aliceMsgCrypto;
  late _MockSocketClient aliceSocket;
  late EncryptedChatTransportService aliceTransport;

  late _MockTransportVault bobVault;
  late CryptoAccountService bobCrypto;
  late OlmSessionService bobOlm;
  late OlmMessageCryptoService bobMsgCrypto;
  late _MockSocketClient bobSocket;
  late EncryptedChatTransportService bobTransport;

  setUp(() async {
    aliceVault = _MockTransportVault();
    aliceCrypto = CryptoAccountService.withVault(aliceVault);
    await aliceCrypto.initialize();
    await aliceCrypto.loadOrCreateAccount(userId: aliceUserId, deviceId: aliceDeviceId);
    aliceOlm = OlmSessionService.withDependencies(cryptoAccountService: aliceCrypto, vault: aliceVault);
    aliceMsgCrypto = OlmMessageCryptoService.withDependencies(
      olmSessionService: aliceOlm,
      cryptoAccountService: aliceCrypto,
      vault: aliceVault,
    );
    aliceSocket = _MockSocketClient();
    aliceTransport = EncryptedChatTransportService(
      socketClient: aliceSocket,
      cryptoService: aliceMsgCrypto,
    );

    bobVault = _MockTransportVault();
    bobCrypto = CryptoAccountService.withVault(bobVault);
    await bobCrypto.initialize();
    await bobCrypto.loadOrCreateAccount(userId: bobUserId, deviceId: bobDeviceId);
    bobOlm = OlmSessionService.withDependencies(cryptoAccountService: bobCrypto, vault: bobVault);
    bobMsgCrypto = OlmMessageCryptoService.withDependencies(
      olmSessionService: bobOlm,
      cryptoAccountService: bobCrypto,
      vault: bobVault,
    );
    bobSocket = _MockSocketClient();
    bobTransport = EncryptedChatTransportService(
      socketClient: bobSocket,
      cryptoService: bobMsgCrypto,
    );
  });

  tearDown(() async {
    await aliceTransport.dispose();
    await bobTransport.dispose();
    aliceSocket.dispose();
    bobSocket.dispose();
  });

  Future<PublicKeyBundle> generateBobKeyBundle() async {
    final ed25519 = bobCrypto.ed25519IdentityKey!;
    final curve25519 = bobCrypto.curve25519IdentityKey!;
    final bundleSig = bobCrypto.signIdentityBundle(userId: bobUserId, deviceId: bobDeviceId);
    final signedOtks = await bobCrypto.generateAndStoreSignedOneTimeKeys(
      count: 2,
      userId: bobUserId,
      deviceId: bobDeviceId,
    );
    return PublicKeyBundle(
      deviceId: bobDeviceId,
      userId: bobUserId,
      identityKeys: DeviceIdentityKeys(ed25519: ed25519, curve25519: curve25519),
      bundleSignature: bundleSig,
      claimedOneTimeKey: OneTimeKey(
        keyId: signedOtks.first['keyId']!,
        publicKey: signedOtks.first['publicKey']!,
        signature: signedOtks.first['signature']!,
      ),
    );
  }

  Future<void> establishAliceBobSession() async {
    final bobBundle = await generateBobKeyBundle();
    await aliceOlm.createOutboundSession(
      currentUserId: aliceUserId,
      currentDeviceId: aliceDeviceId,
      recipientUserId: bobUserId,
      recipientDeviceId: bobDeviceId,
      keyBundle: bobBundle,
    );
  }

  group('1. Outbound Encrypted Transport Integration', () {
    test('1.1 Outbound message is encrypted before transport; blind payload contains no plaintext', () async {
      await establishAliceBobSession();

      const secretText = 'Confidential financial invoice info';
      const clientMsgId = 'client_msg_uuid_0001';

      // Send in background while simulating socket ack
      final sendFuture = aliceTransport.sendEncryptedMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        conversationId: conversationId,
        clientMessageId: clientMsgId,
        plaintext: secretText,
      );

      // Verify emit happened
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(aliceSocket.emittedEvents.length, equals(1));
      final emitted = aliceSocket.emittedEvents.first;
      expect(emitted.event, equals('msg:send'));

      final emittedData = emitted.data;
      expect(emittedData['conversationId'], equals(conversationId));
      expect(emittedData['recipientUserId'], equals(bobUserId));
      expect(emittedData['recipientDeviceId'], equals(bobDeviceId));
      expect(emittedData['clientMessageId'], equals(clientMsgId));

      // CRITICAL: Ensure NO plaintext is in the emitted payload
      expect(emittedData.containsKey('plaintext'), isFalse);
      expect(emittedData.toString().contains(secretText), isFalse);

      final olmPayload = emittedData['olmPayload'] as Map<String, dynamic>;
      expect(olmPayload['messageType'], equals(0)); // First message = PreKeyMessage
      expect(olmPayload['ciphertext'], isNotEmpty);

      // Simulate server ack
      aliceSocket.simulateAck({
        'messageId': 'server_msg_id_999',
        'clientMessageId': clientMsgId,
        'conversationId': conversationId,
        'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
        'isDuplicate': false,
      });

      final ack = await sendFuture;
      expect(ack.messageId, equals('server_msg_id_999'));
      expect(ack.clientMessageId, equals(clientMsgId));
      expect(ack.isDuplicate, isFalse);
    });

    test('1.2 Transport rejects send when socket is disconnected', () async {
      await establishAliceBobSession();
      aliceSocket.connected = false;

      await expectLater(
        () => aliceTransport.sendEncryptedMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          conversationId: conversationId,
          clientMessageId: 'client_msg_disconnected_001',
          plaintext: 'Will fail',
        ),
        throwsA(isA<TransportNotConnectedException>()),
      );
    });

    test('1.3 Transport timeout throws TransportTimeoutException without re-encrypting', () async {
      await establishAliceBobSession();

      await expectLater(
        () => aliceTransport.sendEncryptedMessage(
          currentUserId: aliceUserId,
          currentDeviceId: aliceDeviceId,
          recipientUserId: bobUserId,
          recipientDeviceId: bobDeviceId,
          conversationId: conversationId,
          clientMessageId: 'client_msg_timeout_001',
          plaintext: 'Will time out',
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TransportTimeoutException>()),
      );
    });

    test('1.4 Server rejection throws TransportServerException with server code', () async {
      await establishAliceBobSession();

      const clientMsgId = 'client_msg_reject_001';
      final sendFuture = aliceTransport.sendEncryptedMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        conversationId: conversationId,
        clientMessageId: clientMsgId,
        plaintext: 'Will be rejected',
      );

      await Future<void>.delayed(const Duration(milliseconds: 20));
      aliceSocket.simulateError({
        'clientMessageId': clientMsgId,
        'code': 'CIPHERTEXT_TOO_LARGE',
        'message': 'Payload exceeds 64KB',
      });

      await expectLater(
        () => sendFuture,
        throwsA(isA<TransportServerException>().having((e) => e.code, 'code', equals('CIPHERTEXT_TOO_LARGE'))),
      );
    });
  });

  group('2. Inbound Encrypted Transport Integration & Decryption', () {
    test('2.1 Receiving relay message decrypts on client and emits msg:delivered receipt', () async {
      await establishAliceBobSession();

      // Alice encrypts outbound message
      final enc = await aliceMsgCrypto.encryptMessage(
        currentUserId: aliceUserId,
        currentDeviceId: aliceDeviceId,
        recipientUserId: bobUserId,
        recipientDeviceId: bobDeviceId,
        plaintext: 'Hello Bob over blind relay',
      );

      final receivedCompleter = Completer<ReceivedEncryptedMessage>();
      bobTransport.incomingMessages.listen(receivedCompleter.complete);

      // Simulate relay forwarding ciphertext to Bob
      bobSocket.simulateReceive({
        'messageId': 'msg_relay_123',
        'conversationId': conversationId,
        'clientMessageId': 'client_msg_alice_007',
        'senderUserId': aliceUserId,
        'senderDeviceId': aliceDeviceId,
        'senderIdentityKey': aliceCrypto.curve25519IdentityKey!,
        'senderSigningKey': aliceCrypto.ed25519IdentityKey!,
        'recipientUserId': bobUserId,
        'recipientDeviceId': bobDeviceId,
        'olmPayload': {
          'messageType': enc.envelope.messageType,
          'ciphertext': enc.envelope.ciphertext,
        },
        'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
      });

      final received = await receivedCompleter.future;
      expect(received.plaintext, equals('Hello Bob over blind relay'));
      expect(received.senderUserId, equals(aliceUserId));
      expect(received.senderDeviceId, equals(aliceDeviceId));
      expect(received.messageId, equals('msg_relay_123'));

      // Verify that Bob emitted msg:delivered back to the relay
      expect(bobSocket.emittedEvents.length, equals(1));
      final ackEmitted = bobSocket.emittedEvents.first;
      expect(ackEmitted.event, equals('msg:delivered'));
      expect(ackEmitted.data['messageId'], equals('msg_relay_123'));
    });

    test('2.2 Invalid ciphertext is safely discarded without exposing errors or emitting msg:delivered', () async {
      bool receivedAny = false;
      bobTransport.incomingMessages.listen((_) => receivedAny = true);

      bobSocket.simulateReceive({
        'messageId': 'msg_tampered_001',
        'conversationId': conversationId,
        'clientMessageId': 'client_msg_bad_001',
        'senderUserId': aliceUserId,
        'senderDeviceId': aliceDeviceId,
        'senderIdentityKey': aliceCrypto.curve25519IdentityKey!,
        'senderSigningKey': aliceCrypto.ed25519IdentityKey!,
        'recipientUserId': bobUserId,
        'recipientDeviceId': bobDeviceId,
        'olmPayload': {
          'messageType': 0,
          'ciphertext': 'forged_garbage_ciphertext_123',
        },
        'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(receivedAny, isFalse);
      expect(bobSocket.emittedEvents.isEmpty, isTrue);
    });

    test('2.3 Delivery acknowledgment is NOT emitted if message cannot be decrypted', () async {
      // Bob receives a type 1 message without having an established session
      bobSocket.simulateReceive({
        'messageId': 'msg_nosession_001',
        'conversationId': conversationId,
        'clientMessageId': 'client_msg_type1_no_session',
        'senderUserId': aliceUserId,
        'senderDeviceId': aliceDeviceId,
        'senderIdentityKey': aliceCrypto.curve25519IdentityKey!,
        'senderSigningKey': aliceCrypto.ed25519IdentityKey!,
        'recipientUserId': bobUserId,
        'recipientDeviceId': bobDeviceId,
        'olmPayload': {
          'messageType': 1,
          'ciphertext': 'type1_without_session',
        },
        'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(bobSocket.emittedEvents.isEmpty, isTrue);
    });
  });
}
