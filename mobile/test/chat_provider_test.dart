// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_studio/app/models/local_message.dart';
import 'package:lumen_studio/app/models/user.dart';
import 'package:lumen_studio/app/providers/auth_provider.dart';
import 'package:lumen_studio/app/providers/chat_provider.dart';
import 'package:lumen_studio/app/services/encrypted_chat_transport_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';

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

// ── Mock Socket Client ───────────────────────────────────────────────────────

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

  void deliverRelayMessage(Map<String, dynamic> data) {
    _onReceive.add(data);
  }

  void deliverAck(Map<String, dynamic> data) {
    _onAck.add(data);
  }

  void deliverError(Map<String, dynamic> data) {
    _onError.add(data);
  }
}

// ── Fake Transport for Provider Unit Tests ───────────────────────────────────

class _FakeChatTransportService extends EncryptedChatTransportService {
  _FakeChatTransportService({
    required super.socketClient,
    required super.cryptoService,
    super.localStore,
  }) : _testStore = localStore;

  final LocalMessageStore? _testStore;
  final StreamController<ReceivedEncryptedMessage> _incomingStreamController =
      StreamController<ReceivedEncryptedMessage>.broadcast();

  bool throwOnSend = false;
  bool throwOnRetry = false;
  final List<String> sentMessages = [];
  final List<String> retriedLocalIds = [];

  @override
  Stream<ReceivedEncryptedMessage> get incomingMessages =>
      _incomingStreamController.stream;

  void emitIncoming(ReceivedEncryptedMessage msg) {
    _incomingStreamController.add(msg);
  }

  @override
  Future<SentMessageAck> sendEncryptedMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String recipientUserId,
    required String recipientDeviceId,
    required String conversationId,
    required String clientMessageId,
    required String plaintext,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (throwOnSend) {
      throw const TransportGeneralException('Network simulated failure.');
    }
    sentMessages.add(plaintext);

    // Persist as outgoing in store if store provided
    if (_testStore != null) {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: base64Encode(utf8.encode('cipher_$plaintext')),
        sessionId: 'sess_1',
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        senderCurve25519Key: 'key_1',
      );
      final msg = await _testStore.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        conversationId: conversationId,
        clientMessageId: clientMessageId,
        plaintext: plaintext,
        envelope: envelope,
        olmMessageType: 0,
      );
      await _testStore.markMessageAcknowledged(
        currentUserId: currentUserId,
        localId: msg.localId,
        serverMessageId: 'srv_${DateTime.now().millisecondsSinceEpoch}',
      );
    }

    return SentMessageAck(
      messageId: 'srv_${DateTime.now().millisecondsSinceEpoch}',
      clientMessageId: clientMessageId,
      conversationId: conversationId,
      serverReceivedAt: DateTime.now().toUtc(),
      isDuplicate: false,
    );
  }

  @override
  Future<SentMessageAck> retryFailedMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String localId,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (throwOnRetry) {
      throw const TransportGeneralException('Retry failed.');
    }
    retriedLocalIds.add(localId);

    if (_testStore != null) {
      await _testStore.markMessageAcknowledged(
        currentUserId: currentUserId,
        localId: localId,
        serverMessageId: 'srv_retry_${DateTime.now().millisecondsSinceEpoch}',
      );
    }

    return SentMessageAck(
      messageId: 'srv_retry_1',
      clientMessageId: 'client_retry_1',
      conversationId: 'conv_1',
      serverReceivedAt: DateTime.now().toUtc(),
      isDuplicate: false,
    );
  }
}

// ── Tests ───────────────────────────────────────────────────────────────────

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockSecureStorageAdapter secureStorage;
  late SharedPreferences prefs;
  late LocalMessageStore store;
  late _MockSocketClient socket;
  late _FakeChatTransportService fakeTransport;
  late ChatProvider provider;

  const testUserId = 'usr_alice';
  const testDeviceId = 'usr_alice_d1';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    secureStorage = _MockSecureStorageAdapter();
    store = LocalMessageStore(
      secureStorage: secureStorage,
      prefs: prefs,
    );

    socket = _MockSocketClient();
    final cryptoStub = OlmMessageCryptoService.instance;

    fakeTransport = _FakeChatTransportService(
      socketClient: socket,
      cryptoService: cryptoStub,
      localStore: store,
    );

    provider = ChatProvider(
      store: store,
      transport: fakeTransport,
    );
  });

  group('ChatProvider - Auth Synchronization & Lifecycle', () {
    test('syncAuth with null user leaves provider in signed-out state', () {
      final auth = AuthProvider();
      provider.syncAuth(auth);

      expect(provider.userId, isNull);
      expect(provider.conversations, isEmpty);
      expect(provider.conversationsLoading, isFalse);
    });

    test('syncAuth with user initiates conversation loading and sets userId', () async {
      final auth = AuthProvider();
      auth.setUserForTesting(
        const User(id: testUserId, username: 'Alice', phone: '+1234567890'),
      );

      provider.syncAuth(auth, deviceId: testDeviceId);

      expect(provider.userId, testUserId);
      expect(provider.deviceId, testDeviceId);

      // Wait for async _loadConversations to complete
      await Future.delayed(const Duration(milliseconds: 50));
      expect(provider.conversationsLoading, isFalse);
      expect(provider.conversationsError, isNull);
    });

    test('clearForLogout resets all in-memory state', () async {
      final auth = AuthProvider();
      auth.setUserForTesting(
        const User(id: testUserId, username: 'Alice', phone: '+1234567890'),
      );
      provider.syncAuth(auth);

      provider.clearForLogout();

      expect(provider.userId, isNull);
      expect(provider.deviceId, isNull);
      expect(provider.conversations, isEmpty);
      expect(provider.totalUnreadCount, 0);
    });

    test('user switch clears previous user data and isolates conversations', () async {
      // User Alice
      final authAlice = AuthProvider();
      authAlice.setUserForTesting(
        const User(id: 'usr_alice', username: 'Alice', phone: '+111'),
      );
      provider.syncAuth(authAlice);

      // Pre-populate a message for Alice in store
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_alice',
        sessionId: 'sess_1',
        senderUserId: 'usr_alice',
        senderDeviceId: 'usr_alice_d1',
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        senderCurve25519Key: 'key_alice',
      );
      await store.persistOutgoingBeforeTransport(
        currentUserId: 'usr_alice',
        currentDeviceId: 'usr_alice_d1',
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        conversationId: 'conv_alice_bob',
        clientMessageId: 'cm_1',
        plaintext: 'Hello Bob from Alice',
        envelope: envelope,
        olmMessageType: 0,
      );

      await provider.loadConversations();
      expect(provider.conversations.length, 1);
      expect(provider.conversations.first.conversationId, 'conv_alice_bob');

      // Switch to User Charlie
      final authCharlie = AuthProvider();
      authCharlie.setUserForTesting(
        const User(id: 'usr_charlie', username: 'Charlie', phone: '+222'),
      );
      provider.syncAuth(authCharlie);

      await Future.delayed(const Duration(milliseconds: 50));
      // Charlie should have zero conversations (strict isolation)
      expect(provider.userId, 'usr_charlie');
      expect(provider.conversations, isEmpty);
    });
  });

  group('ChatProvider - Conversation & Message Operations', () {
    setUp(() {
      final auth = AuthProvider();
      auth.setUserForTesting(
        const User(id: testUserId, username: 'Alice', phone: '+1234567890'),
      );
      provider.syncAuth(auth, deviceId: testDeviceId);
    });

    test('loads conversations and in-memory previews correctly', () async {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_hello',
        sessionId: 'sess_1',
        senderUserId: testUserId,
        senderDeviceId: testDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        senderCurve25519Key: 'key_1',
      );

      await store.persistOutgoingBeforeTransport(
        currentUserId: testUserId,
        currentDeviceId: testDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        conversationId: 'conv_bob',
        clientMessageId: 'cm_preview_test',
        plaintext: 'Hey Bob, checking in!',
        envelope: envelope,
        olmMessageType: 0,
      );

      await provider.loadConversations();

      expect(provider.conversations.length, 1);
      expect(provider.conversations.first.remoteUserId, 'usr_bob');
      expect(provider.lastMessagePreview('conv_bob'), 'Hey Bob, checking in!');
    });

    test('loads messages and clears unread count for conversation', () async {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_test',
        sessionId: 'sess_1',
        senderUserId: testUserId,
        senderDeviceId: testDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        senderCurve25519Key: 'key_1',
      );

      await store.persistOutgoingBeforeTransport(
        currentUserId: testUserId,
        currentDeviceId: testDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        conversationId: 'conv_bob',
        clientMessageId: 'cm_msg_1',
        plaintext: 'First message',
        envelope: envelope,
        olmMessageType: 0,
      );

      await provider.loadMessages('conv_bob');

      final msgs = provider.messagesFor('conv_bob');
      expect(msgs.length, 1);
      expect(msgs.first.body, 'First message');
      expect(provider.unreadCount('conv_bob'), 0);
    });

    test('sendMessage sends via transport, updates previews, and reloads messages', () async {
      await provider.sendMessage(
        conversationId: 'conv_bob',
        plaintext: 'Hello from UI',
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        clientMessageId: 'cm_ui_1',
      );

      expect(fakeTransport.sentMessages, contains('Hello from UI'));
      expect(provider.lastMessagePreview('conv_bob'), 'Hello from UI');

      final msgs = provider.messagesFor('conv_bob');
      expect(msgs.length, 1);
      expect(msgs.first.body, 'Hello from UI');
      expect(msgs.first.transportState, MessageTransportState.acknowledged);
    });

    test('sendMessage failure is captured and rethrown for UI handling', () async {
      fakeTransport.throwOnSend = true;

      expect(
        () => provider.sendMessage(
          conversationId: 'conv_bob',
          plaintext: 'Will fail',
          recipientUserId: 'usr_bob',
          recipientDeviceId: 'usr_bob_d1',
          clientMessageId: 'cm_fail_1',
        ),
        throwsA(isA<TransportGeneralException>()),
      );
    });

    test('retryMessage calls transport.retryFailedMessage without re-encrypting', () async {
      // Create a message in failed state in store
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_failed',
        sessionId: 'sess_1',
        senderUserId: testUserId,
        senderDeviceId: testDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        senderCurve25519Key: 'key_1',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: testUserId,
        currentDeviceId: testDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        conversationId: 'conv_bob',
        clientMessageId: 'cm_retry_test',
        plaintext: 'Failed first attempt',
        envelope: envelope,
        olmMessageType: 0,
      );
      await store.markMessageFailed(
        currentUserId: testUserId,
        localId: msg.localId,
      );

      await provider.loadMessages('conv_bob');
      expect(provider.messagesFor('conv_bob').first.transportState,
          MessageTransportState.failed);

      // Now trigger retry through provider
      await provider.retryMessage(msg.localId);

      expect(fakeTransport.retriedLocalIds, contains(msg.localId));
      expect(provider.messagesFor('conv_bob').first.transportState,
          MessageTransportState.acknowledged);
    });

    test('reactive incoming message updates message list, preview, and unread count', () async {
      // First, persist incoming message in store as transport would do
      await store.persistIncomingAfterDecryption(
        currentUserId: testUserId,
        currentDeviceId: testDeviceId,
        senderUserId: 'usr_bob',
        senderDeviceId: 'usr_bob_d1',
        conversationId: 'conv_bob',
        clientMessageId: 'cm_in_1',
        serverMessageId: 'srv_in_1',
        plaintext: 'Hey Alice! Got your message.',
        olmMessageType: 1,
      );

      // Emit incoming event through transport stream
      final incoming = ReceivedEncryptedMessage(
        messageId: 'srv_in_1',
        clientMessageId: 'cm_in_1',
        conversationId: 'conv_bob',
        senderUserId: 'usr_bob',
        senderDeviceId: 'usr_bob_d1',
        recipientUserId: testUserId,
        recipientDeviceId: testDeviceId,
        plaintext: 'Hey Alice! Got your message.',
        sessionId: 'sess_1',
        olmMessageType: 1,
        serverReceivedAt: DateTime.now().toUtc(),
        isTofuVerified: true,
      );

      fakeTransport.emitIncoming(incoming);

      // Allow stream microtask to resolve
      await Future.delayed(const Duration(milliseconds: 50));

      expect(provider.lastMessagePreview('conv_bob'),
          'Hey Alice! Got your message.');
      expect(provider.unreadCount('conv_bob'), 1);
      expect(provider.totalUnreadCount, 1);

      final msgs = provider.messagesFor('conv_bob');
      expect(msgs.length, 1);
      expect(msgs.first.body, 'Hey Alice! Got your message.');
      expect(msgs.first.direction, MessageDirection.incoming);

      // Mark read clears the counter
      provider.markConversationRead('conv_bob');
      expect(provider.unreadCount('conv_bob'), 0);
      expect(provider.totalUnreadCount, 0);
    });

    test('incoming message for different recipient is ignored', () async {
      final incomingForOther = ReceivedEncryptedMessage(
        messageId: 'srv_other_1',
        clientMessageId: 'cm_other_1',
        conversationId: 'conv_charlie',
        senderUserId: 'usr_bob',
        senderDeviceId: 'usr_bob_d1',
        recipientUserId: 'usr_charlie', // Not testUserId (Alice)
        recipientDeviceId: 'usr_charlie_d1',
        plaintext: 'Should not appear in Alice inbox',
        sessionId: 'sess_1',
        olmMessageType: 1,
        serverReceivedAt: DateTime.now().toUtc(),
        isTofuVerified: true,
      );

      fakeTransport.emitIncoming(incomingForOther);
      await Future.delayed(const Duration(milliseconds: 50));

      expect(provider.messagesFor('conv_charlie'), isEmpty);
      expect(provider.totalUnreadCount, 0);
    });
  });
}
