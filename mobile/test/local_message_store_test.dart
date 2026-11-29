// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_studio/app/models/local_message.dart';
import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/encrypted_chat_transport_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:lumen_studio/app/services/olm_session_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── In-Memory Secure Storage Adapter ─────────────────────────────────────────

class _MockSecureStorageAdapter implements SecureStorageAdapter {
  final Map<String, String> values = {};

  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => values[key];

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    values.clear();
  }
}

// ── In-Memory Vault for Crypto Tests ─────────────────────────────────────────

class _MockStoreVault extends SecureVaultService {
  _MockStoreVault() : super();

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

// ── Mock Socket Client ───────────────────────────────────────────────────────

class _MockSocketClient implements ChatSocketClient {
  bool _connected = true;
  @override
  bool get isConnected => _connected;

  final StreamController<Map<String, dynamic>> _receiveController = StreamController.broadcast();
  final StreamController<Map<String, dynamic>> _ackController = StreamController.broadcast();
  final StreamController<Map<String, dynamic>> _errorController = StreamController.broadcast();
  final StreamController<Map<String, dynamic>> _deliveryController = StreamController.broadcast();
  final StreamController<Map<String, dynamic>> _readController = StreamController.broadcast();
  final StreamController<bool> _connStateController = StreamController.broadcast();

  final List<Map<String, dynamic>> emittedEvents = [];

  @override
  Stream<Map<String, dynamic>> get onMessageReceive => _receiveController.stream;
  @override
  Stream<Map<String, dynamic>> get onMessageAck => _ackController.stream;
  @override
  Stream<Map<String, dynamic>> get onMessageError => _errorController.stream;
  @override
  Stream<Map<String, dynamic>> get onDeliveryReceipt => _deliveryController.stream;
  @override
  Stream<Map<String, dynamic>> get onReadReceipt => _readController.stream;
  @override
  Stream<bool> get connectionStateStream => _connStateController.stream;

  @override
  void emit(String event, Map<String, dynamic> data) {
    emittedEvents.add({'event': event, 'data': data});
  }

  @override
  Future<void> connect() async {
    _connected = true;
    _connStateController.add(true);
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    _connStateController.add(false);
  }

  void simulateReceive(Map<String, dynamic> data) => _receiveController.add(data);
  void simulateAck(Map<String, dynamic> data) => _ackController.add(data);
  void simulateError(Map<String, dynamic> data) => _errorController.add(data);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockSecureStorageAdapter secureStorage;
  late SharedPreferences prefs;
  late LocalMessageStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    secureStorage = _MockSecureStorageAdapter();
    store = LocalMessageStore(
      secureStorage: secureStorage,
      prefs: prefs,
    );
  });

  group('LocalMessageStore — Outbound Message Persistence', () {
    test('persistOutgoingBeforeTransport saves body in secure storage and metadata in prefs', () async {
      const envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 0,
        ciphertext: 'base64_ciphertext_blob_12345',
        sessionId: 'sess_1',
        senderUserId: 'user_alice',
        senderDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        senderCurve25519Key: 'curve_alice_key',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_alice_bob',
        clientMessageId: 'client_msg_001',
        plaintext: 'Top secret rendezvous at 0800',
        envelope: envelope,
        olmMessageType: 0,
        sessionId: 'sess_1',
      );

      // 1. Returned message verification
      expect(msg.localId, startsWith('loc_'));
      expect(msg.clientMessageId, 'client_msg_001');
      expect(msg.conversationId, 'conv_alice_bob');
      expect(msg.body, 'Top secret rendezvous at 0800');
      expect(msg.transportState, MessageTransportState.pending);
      expect(msg.direction, MessageDirection.outgoing);

      // 2. Encryption at rest invariant: SharedPreferences MUST NOT contain plaintext
      for (final key in prefs.getKeys()) {
        final val = prefs.get(key)?.toString() ?? '';
        expect(
          val.contains('Top secret rendezvous'),
          isFalse,
          reason: 'Plaintext body MUST NOT appear in SharedPreferences key: $key',
        );
      }

      // 3. Sensitive body MUST be stored in secure storage
      final bodyKey = 'sec_msg_body_${'user_alice'.length}:user_alice|${msg.localId.length}:${msg.localId}';
      expect(secureStorage.values[bodyKey], 'Top secret rendezvous at 0800');

      // 4. Exact ciphertext envelope MUST be preserved in secure storage
      final envKey = 'sec_msg_env_${'user_alice'.length}:user_alice|${msg.localId.length}:${msg.localId}';
      expect(secureStorage.values[envKey], isNotNull);
      final storedEnv = jsonDecode(secureStorage.values[envKey]!) as Map<String, dynamic>;
      expect(storedEnv['ciphertext'], 'base64_ciphertext_blob_12345');
    });

    test('transport state transitions: pending -> sent -> acknowledged / failed', () async {
      const envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 1,
        ciphertext: 'cipher_999',
        sessionId: 'sess_1',
        senderUserId: 'user_alice',
        senderDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        senderCurve25519Key: 'key_alice',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_1',
        clientMessageId: 'msg_state_test',
        plaintext: 'Hello state',
        envelope: envelope,
        olmMessageType: 1,
      );

      // Initial state is pending
      var loaded = await store.getMessageByLocalId(userId: 'user_alice', localId: msg.localId);
      expect(loaded?.transportState, MessageTransportState.pending);

      // Mark sent
      await store.markMessageSent(currentUserId: 'user_alice', localId: msg.localId);
      loaded = await store.getMessageByLocalId(userId: 'user_alice', localId: msg.localId);
      expect(loaded?.transportState, MessageTransportState.sent);

      // Mark acknowledged
      await store.markMessageAcknowledged(
        currentUserId: 'user_alice',
        localId: msg.localId,
        serverMessageId: 'srv_msg_777',
      );
      loaded = await store.getMessageByLocalId(userId: 'user_alice', localId: msg.localId);
      expect(loaded?.transportState, MessageTransportState.acknowledged);
      expect(loaded?.serverMessageId, 'srv_msg_777');

      // Mark failed
      await store.markMessageFailed(currentUserId: 'user_alice', localId: msg.localId);
      loaded = await store.getMessageByLocalId(userId: 'user_alice', localId: msg.localId);
      expect(loaded?.transportState, MessageTransportState.failed);
    });

    test('getOutgoingCiphertextEnvelope enables exact ciphertext retry without re-encryption', () async {
      const envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 1,
        ciphertext: 'original_ratchet_ciphertext_xyz',
        sessionId: 'sess_active',
        senderUserId: 'user_alice',
        senderDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        senderCurve25519Key: 'key_alice',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_1',
        clientMessageId: 'retry_test_msg',
        plaintext: 'Retry me safely',
        envelope: envelope,
        olmMessageType: 1,
      );

      final retrievedEnvelope = await store.getOutgoingCiphertextEnvelope(
        userId: 'user_alice',
        localId: msg.localId,
      );

      expect(retrievedEnvelope, isNotNull);
      expect(retrievedEnvelope!.ciphertext, 'original_ratchet_ciphertext_xyz');
      expect(retrievedEnvelope.messageType, 1);
      expect(retrievedEnvelope.sessionId, 'sess_active');
    });
  });

  group('LocalMessageStore — Inbound Message Persistence & Deduplication', () {
    test('persistIncomingAfterDecryption stores message and enforces deduplication', () async {
      final msg1 = await store.persistIncomingAfterDecryption(
        currentUserId: 'user_bob',
        currentDeviceId: 'dev_bob',
        senderUserId: 'user_alice',
        senderDeviceId: 'dev_alice',
        conversationId: 'conv_alice_bob',
        clientMessageId: 'client_unique_100',
        serverMessageId: 'srv_100',
        plaintext: 'Decrypted message for Bob',
        olmMessageType: 0,
        sessionId: 'sess_1',
      );

      expect(msg1.clientMessageId, 'client_unique_100');
      expect(msg1.direction, MessageDirection.incoming);
      expect(msg1.transportState, MessageTransportState.acknowledged);
      expect(msg1.body, 'Decrypted message for Bob');

      // Plaintext must not be in SharedPreferences
      for (final key in prefs.getKeys()) {
        final val = prefs.get(key)?.toString() ?? '';
        expect(val.contains('Decrypted message for Bob'), isFalse);
      }

      // Deduplication: Persisting second message with same clientMessageId returns original
      final msg2 = await store.persistIncomingAfterDecryption(
        currentUserId: 'user_bob',
        currentDeviceId: 'dev_bob',
        senderUserId: 'user_alice',
        senderDeviceId: 'dev_alice',
        conversationId: 'conv_alice_bob',
        clientMessageId: 'client_unique_100',
        serverMessageId: 'srv_100_dup',
        plaintext: 'Duplicate attempt',
        olmMessageType: 0,
      );

      expect(msg2.localId, msg1.localId);
      expect(msg2.body, 'Decrypted message for Bob');

      // Verify conversation has only 1 message
      final messages = await store.getConversationMessages(
        userId: 'user_bob',
        conversationId: 'conv_alice_bob',
      );
      expect(messages.length, 1);
      expect(messages.first.localId, msg1.localId);
    });
  });

  group('LocalMessageStore — Conversations & Message Ordering', () {
    test('conversations are listed ordered by latest activity', () async {
      const env = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 1,
        ciphertext: 'cipher',
        sessionId: 's',
        senderUserId: 'user_me',
        senderDeviceId: 'dev_me',
        recipientUserId: 'user_other',
        recipientDeviceId: 'dev_other',
        senderCurve25519Key: 'k',
      );

      final t1 = DateTime.utc(2026, 11, 25, 10, 0, 0);
      final t2 = DateTime.utc(2026, 11, 25, 11, 0, 0);

      // Conv 1 message at 10:00
      await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_me',
        currentDeviceId: 'dev_me',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_bob',
        clientMessageId: 'msg_bob_1',
        plaintext: 'Msg to Bob',
        envelope: env,
        olmMessageType: 1,
        timestamp: t1,
      );

      // Conv 2 message at 11:00
      await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_me',
        currentDeviceId: 'dev_me',
        recipientUserId: 'user_charlie',
        recipientDeviceId: 'dev_charlie',
        conversationId: 'conv_charlie',
        clientMessageId: 'msg_charlie_1',
        plaintext: 'Msg to Charlie',
        envelope: env,
        olmMessageType: 1,
        timestamp: t2,
      );

      final convs = await store.getConversations(userId: 'user_me');
      expect(convs.length, 2);
      expect(convs[0].conversationId, 'conv_charlie');
      expect(convs[1].conversationId, 'conv_bob');
    });

    test('messages within a conversation are ordered ascending by createdAt', () async {
      const env = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 1,
        ciphertext: 'cipher',
        sessionId: 's',
        senderUserId: 'user_me',
        senderDeviceId: 'dev_me',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        senderCurve25519Key: 'k',
      );

      final t1 = DateTime.utc(2026, 11, 25, 10, 0, 0);
      final t2 = DateTime.utc(2026, 11, 25, 10, 5, 0);

      await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_me',
        currentDeviceId: 'dev_me',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_order',
        clientMessageId: 'order_1',
        plaintext: 'First',
        envelope: env,
        olmMessageType: 1,
        timestamp: t1,
      );

      await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_me',
        currentDeviceId: 'dev_me',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_order',
        clientMessageId: 'order_2',
        plaintext: 'Second',
        envelope: env,
        olmMessageType: 1,
        timestamp: t2,
      );

      final messages = await store.getConversationMessages(
        userId: 'user_me',
        conversationId: 'conv_order',
      );
      expect(messages.length, 2);
      expect(messages[0].body, 'First');
      expect(messages[1].body, 'Second');
    });
  });

  group('LocalMessageStore — User Isolation & Logout Cleanup', () {
    test('user A cannot access user B conversations or messages', () async {
      const env = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 1,
        ciphertext: 'cipher',
        sessionId: 's',
        senderUserId: 'user_A',
        senderDeviceId: 'dev_A',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        senderCurve25519Key: 'k',
      );

      await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_A',
        currentDeviceId: 'dev_A',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_A',
        clientMessageId: 'msg_A',
        plaintext: 'Alice secret',
        envelope: env,
        olmMessageType: 1,
      );

      // User B inspects conversations
      final bConvs = await store.getConversations(userId: 'user_B');
      expect(bConvs, isEmpty);

      // User B cannot query by clientMessageId
      final bMsg = await store.getMessageByClientMessageId(
        userId: 'user_B',
        clientMessageId: 'msg_A',
      );
      expect(bMsg, isNull);
    });

    test('clearUserData completely wipes all user data and secure storage keys', () async {
      const env = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'olm.v1',
        messageType: 1,
        ciphertext: 'cipher',
        sessionId: 's',
        senderUserId: 'user_X',
        senderDeviceId: 'dev_X',
        recipientUserId: 'user_Y',
        recipientDeviceId: 'dev_Y',
        senderCurve25519Key: 'k',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'user_X',
        currentDeviceId: 'dev_X',
        recipientUserId: 'user_Y',
        recipientDeviceId: 'dev_Y',
        conversationId: 'conv_XY',
        clientMessageId: 'msg_XY_1',
        plaintext: 'Ephemeral secret',
        envelope: env,
        olmMessageType: 1,
      );

      expect(secureStorage.values.isNotEmpty, isTrue);

      await store.clearUserData('user_X');

      // Conversations empty
      final convs = await store.getConversations(userId: 'user_X');
      expect(convs, isEmpty);

      // Message cannot be retrieved
      final loaded = await store.getMessageByLocalId(userId: 'user_X', localId: msg.localId);
      expect(loaded, isNull);

      // Secure storage keys for user_X removed
      final userKeys = secureStorage.values.keys.where((k) => k.contains('user_X'));
      expect(userKeys, isEmpty);
    });
  });

  group('EncryptedChatTransportService with LocalMessageStore Integration', () {
    late _MockStoreVault vault;
    late CryptoAccountService aliceAccount;
    late CryptoAccountService bobAccount;
    late OlmSessionService aliceOlmSessions;
    late OlmSessionService bobOlmSessions;
    late OlmMessageCryptoService aliceCrypto;
    late OlmMessageCryptoService bobCrypto;
    late _MockSocketClient socket;
    late EncryptedChatTransportService transportService;

    setUpAll(() async {
      try {
        await vod.init();
      } catch (_) {}
    });

    setUp(() async {
      vault = _MockStoreVault();
      aliceAccount = CryptoAccountService.withVault(vault);
      await aliceAccount.initialize();
      await aliceAccount.loadOrCreateAccount(userId: 'user_alice', deviceId: 'dev_alice');

      bobAccount = CryptoAccountService.withVault(vault);
      await bobAccount.initialize();
      await bobAccount.loadOrCreateAccount(userId: 'user_bob', deviceId: 'dev_bob');

      aliceOlmSessions = OlmSessionService.withDependencies(
        cryptoAccountService: aliceAccount,
        vault: vault,
      );
      bobOlmSessions = OlmSessionService.withDependencies(
        cryptoAccountService: bobAccount,
        vault: vault,
      );

      aliceCrypto = OlmMessageCryptoService.withDependencies(
        olmSessionService: aliceOlmSessions,
        cryptoAccountService: aliceAccount,
        vault: vault,
      );
      bobCrypto = OlmMessageCryptoService.withDependencies(
        olmSessionService: bobOlmSessions,
        cryptoAccountService: bobAccount,
        vault: vault,
      );

      socket = _MockSocketClient();
      transportService = EncryptedChatTransportService(
        socketClient: socket,
        cryptoService: aliceCrypto,
        localStore: store,
      );

      // Establish initial session Alice -> Bob
      final ed25519 = bobAccount.ed25519IdentityKey!;
      final curve25519 = bobAccount.curve25519IdentityKey!;
      final bundleSig = bobAccount.signIdentityBundle(userId: 'user_bob', deviceId: 'dev_bob');
      final signedOtks = await bobAccount.generateAndStoreSignedOneTimeKeys(
        count: 2,
        userId: 'user_bob',
        deviceId: 'dev_bob',
      );
      final bobBundle = PublicKeyBundle(
        deviceId: 'dev_bob',
        userId: 'user_bob',
        identityKeys: DeviceIdentityKeys(ed25519: ed25519, curve25519: curve25519),
        bundleSignature: bundleSig,
        claimedOneTimeKey: OneTimeKey(
          keyId: signedOtks.first['keyId']!,
          publicKey: signedOtks.first['publicKey']!,
          signature: signedOtks.first['signature']!,
        ),
      );

      await aliceOlmSessions.createOutboundSession(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        keyBundle: bobBundle,
      );
    });

    tearDown(() async {
      await transportService.dispose();
    });

    test('sendEncryptedMessage persists message before transport and updates ack state', () async {
      final sendFuture = transportService.sendEncryptedMessage(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        conversationId: 'conv_alice_bob',
        clientMessageId: 'msg_transport_001',
        plaintext: 'Hello with persistence',
      );

      // Verify message was emitted over socket
      await Future.delayed(const Duration(milliseconds: 20));
      expect(socket.emittedEvents.length, 1);
      expect(socket.emittedEvents.first['event'], 'msg:send');

      // Verify message was persisted as 'sent'
      final storedMsg = await store.getMessageByClientMessageId(
        userId: 'user_alice',
        clientMessageId: 'msg_transport_001',
      );
      expect(storedMsg, isNotNull);
      expect(storedMsg!.transportState, MessageTransportState.sent);

      // Server acknowledges
      socket.simulateAck({
        'clientMessageId': 'msg_transport_001',
        'messageId': 'srv_ack_123',
        'conversationId': 'conv_alice_bob',
        'isDuplicate': false,
      });

      final ack = await sendFuture;
      expect(ack.messageId, 'srv_ack_123');

      // Verify message is updated to 'acknowledged'
      final ackedMsg = await store.getMessageByClientMessageId(
        userId: 'user_alice',
        clientMessageId: 'msg_transport_001',
      );
      expect(ackedMsg!.transportState, MessageTransportState.acknowledged);
      expect(ackedMsg.serverMessageId, 'srv_ack_123');
    });

    test('sendEncryptedMessage marks message failed on timeout without re-encrypting', () async {
      expect(
        () => transportService.sendEncryptedMessage(
          currentUserId: 'user_alice',
          currentDeviceId: 'dev_alice',
          recipientUserId: 'user_bob',
          recipientDeviceId: 'dev_bob',
          conversationId: 'conv_alice_bob',
          clientMessageId: 'msg_timeout_fail',
          plaintext: 'Will timeout',
          timeout: const Duration(milliseconds: 50),
        ),
        throwsA(isA<TransportTimeoutException>()),
      );

      await Future.delayed(const Duration(milliseconds: 70));

      final failedMsg = await store.getMessageByClientMessageId(
        userId: 'user_alice',
        clientMessageId: 'msg_timeout_fail',
      );
      expect(failedMsg, isNotNull);
      expect(failedMsg!.transportState, MessageTransportState.failed);
    });

    test('retryFailedMessage reuses exact persisted ciphertext envelope without re-encrypting', () async {
      // 1. Send that times out
      try {
        await transportService.sendEncryptedMessage(
          currentUserId: 'user_alice',
          currentDeviceId: 'dev_alice',
          recipientUserId: 'user_bob',
          recipientDeviceId: 'dev_bob',
          conversationId: 'conv_alice_bob',
          clientMessageId: 'msg_to_retry',
          plaintext: 'Original ciphertext to retry',
          timeout: const Duration(milliseconds: 50),
        );
      } catch (_) {}

      final failedMsg = await store.getMessageByClientMessageId(
        userId: 'user_alice',
        clientMessageId: 'msg_to_retry',
      );
      expect(failedMsg!.transportState, MessageTransportState.failed);

      final originalPayload = socket.emittedEvents.first['data'] as Map<String, dynamic>;
      final originalCiphertext = (originalPayload['olmPayload'] as Map)['ciphertext'] as String;

      socket.emittedEvents.clear();

      // 2. Retry using retryFailedMessage
      final retryFuture = transportService.retryFailedMessage(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        localId: failedMsg.localId,
      );

      await Future.delayed(const Duration(milliseconds: 20));

      expect(socket.emittedEvents.length, 1);
      final retryPayload = socket.emittedEvents.first['data'] as Map<String, dynamic>;
      final retryCiphertext = (retryPayload['olmPayload'] as Map)['ciphertext'] as String;

      // Exact ciphertext MUST match (NO ratchet re-encryption!)
      expect(retryCiphertext, originalCiphertext);

      // Simulate ack for retry
      socket.simulateAck({
        'clientMessageId': 'msg_to_retry',
        'messageId': 'srv_retry_ack_999',
        'conversationId': 'conv_alice_bob',
        'isDuplicate': false,
      });

      final ack = await retryFuture;
      expect(ack.messageId, 'srv_retry_ack_999');

      final finalMsg = await store.getMessageByLocalId(
        userId: 'user_alice',
        localId: failedMsg.localId,
      );
      expect(finalMsg!.transportState, MessageTransportState.acknowledged);
    });

    test('inbound message persists locally before emitting msg:delivered', () async {
      // Alice encrypts for Bob
      final encrypted = await aliceCrypto.encryptMessage(
        currentUserId: 'user_alice',
        currentDeviceId: 'dev_alice',
        recipientUserId: 'user_bob',
        recipientDeviceId: 'dev_bob',
        plaintext: 'Inbound persistence check',
      );

      // Set up Bob transport service with Bob's crypto and store
      final bobSocket = _MockSocketClient();
      final bobStore = LocalMessageStore(
        secureStorage: secureStorage,
        prefs: prefs,
      );
      final bobTransport = EncryptedChatTransportService(
        socketClient: bobSocket,
        cryptoService: bobCrypto,
        localStore: bobStore,
      );

      final incomingCompleter = Completer<ReceivedEncryptedMessage>();
      bobTransport.incomingMessages.listen(incomingCompleter.complete);

      // Simulate relay receiving message for Bob
      bobSocket.simulateReceive({
        'messageId': 'srv_inbound_msg_555',
        'conversationId': 'conv_alice_bob',
        'clientMessageId': 'inbound_client_555',
        'senderUserId': 'user_alice',
        'senderDeviceId': 'dev_alice',
        'senderIdentityKey': aliceAccount.curve25519IdentityKey!,
        'senderSigningKey': aliceAccount.ed25519IdentityKey!,
        'recipientUserId': 'user_bob',
        'recipientDeviceId': 'dev_bob',
        'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
        'olmPayload': {
          'messageType': encrypted.envelope.messageType,
          'ciphertext': encrypted.envelope.ciphertext,
        },
      });

      final received = await incomingCompleter.future;
      expect(received.plaintext, 'Inbound persistence check');

      // Verify delivery ack was emitted
      expect(bobSocket.emittedEvents.length, 1);
      expect(bobSocket.emittedEvents.first['event'], 'msg:delivered');

      // Verify message is persisted in Bob's store
      final persisted = await bobStore.getMessageByClientMessageId(
        userId: 'user_bob',
        clientMessageId: 'inbound_client_555',
      );
      expect(persisted, isNotNull);
      expect(persisted!.body, 'Inbound persistence check');
      expect(persisted.direction, MessageDirection.incoming);

      await bobTransport.dispose();
    });
  });
}
