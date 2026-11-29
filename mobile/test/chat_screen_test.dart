// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_studio/app/models/device_registry.dart';
import 'package:lumen_studio/app/models/local_conversation.dart';
import 'package:lumen_studio/app/models/user.dart';
import 'package:lumen_studio/app/providers/auth_provider.dart';
import 'package:lumen_studio/app/providers/chat_provider.dart';
import 'package:lumen_studio/app/providers/theme_provider.dart';
import 'package:lumen_studio/app/screens/chat/chat_screen.dart';
import 'package:lumen_studio/app/screens/chat/conversation_list_screen.dart';
import 'package:lumen_studio/app/services/encrypted_chat_transport_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/multi_device_service.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:lumen_studio/app/theme/app_theme.dart';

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

// ── Fake Socket Client ───────────────────────────────────────────────────────

class _MockSocketClient implements ChatSocketClient {
  @override
  bool get isConnected => true;
  @override
  Stream<Map<String, dynamic>> get onMessageReceive => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get onMessageAck => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get onMessageError => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get onDeliveryReceipt => const Stream.empty();
  @override
  Stream<Map<String, dynamic>> get onReadReceipt => const Stream.empty();
  @override
  Stream<bool> get connectionStateStream => const Stream.empty();
  @override
  void emit(String event, Map<String, dynamic> data) {}
  @override
  Future<void> connect() async {}
  @override
  Future<void> disconnect() async {}
}

// ── Fake Transport ───────────────────────────────────────────────────────────

class _FakeTransport extends EncryptedChatTransportService {
  _FakeTransport({
    required super.socketClient,
    required super.cryptoService,
    super.localStore,
  }) : _testStore = localStore;

  final LocalMessageStore? _testStore;
  final List<String> sentMessages = [];
  final List<String> retriedIds = [];

  @override
  Stream<ReceivedEncryptedMessage> get incomingMessages => const Stream.empty();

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
    sentMessages.add(plaintext);

    if (_testStore != null) {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_test',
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
        serverMessageId: 'srv_test_ack',
      );
    }

    return SentMessageAck(
      messageId: 'srv_test_ack',
      clientMessageId: clientMessageId,
      conversationId: conversationId,
      serverReceivedAt: DateTime.now().toUtc(),
      isDuplicate: false,
    );
  }

  @override
  Future<FanOutResult> sendToAllDevices({
    required String currentUserId,
    required String currentDeviceId,
    required String conversationId,
    required String baseClientMessageId,
    required String plaintext,
    required List<KnownDevice> targetDevices,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    sentMessages.add(plaintext);

    if (_testStore != null) {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_test',
        sessionId: 'sess_1',
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: targetDevices.isNotEmpty ? targetDevices.first.userId : 'target',
        recipientDeviceId: targetDevices.isNotEmpty ? targetDevices.first.deviceId : 'target_dev',
        senderCurve25519Key: 'key_1',
      );
      final msg = await _testStore.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: targetDevices.isNotEmpty ? targetDevices.first.userId : 'target',
        recipientDeviceId: targetDevices.isNotEmpty ? targetDevices.first.deviceId : 'target_dev',
        conversationId: conversationId,
        clientMessageId: baseClientMessageId,
        plaintext: plaintext,
        envelope: envelope,
        olmMessageType: 0,
      );
      await _testStore.markMessageAcknowledged(
        currentUserId: currentUserId,
        localId: msg.localId,
        serverMessageId: 'srv_test_ack',
      );
    }

    return FanOutResult(
      clientMessageId: baseClientMessageId,
      results: targetDevices
          .map<DeviceDeliveryResult>((d) => DeviceDeliveryResult(
                userId: d.userId,
                deviceId: d.deviceId,
                success: true,
              ))
          .toList(),
    );
  }

  @override
  Future<SentMessageAck> retryFailedMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String localId,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    retriedIds.add(localId);
    if (_testStore != null) {
      await _testStore.markMessageAcknowledged(
        currentUserId: currentUserId,
        localId: localId,
        serverMessageId: 'srv_retried',
      );
    }
    return SentMessageAck(
      messageId: 'srv_retried',
      clientMessageId: 'cm_retried',
      conversationId: 'conv_test',
      serverReceivedAt: DateTime.now().toUtc(),
      isDuplicate: false,
    );
  }
}

// ── Fake Multi-Device Service ────────────────────────────────────────────────
// Returns an empty fan-out list so sendMessage falls back to the
// single-device path and calls transport.sendEncryptedMessage directly.

class _FakeMultiDeviceService extends MultiDeviceService {
  _FakeMultiDeviceService() : super(vault: null);

  @override
  Future<List<KnownDevice>> buildFanOutList({
    required String senderUserId,
    required String senderDeviceId,
    required String recipientUserId,
  }) async =>
      const [];
}

// ── Widget Test Harness ──────────────────────────────────────────────────────

Widget _buildTestApp({
  required Widget child,
  required ChatProvider chatProvider,
  ThemeData? theme,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ChatProvider>.value(value: chatProvider),
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
      ),
    ],
    child: MaterialApp(
      theme: theme ?? AppTheme.dark,
      home: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockSecureStorageAdapter secureStorage;
  late SharedPreferences prefs;
  late LocalMessageStore store;
  late _FakeTransport fakeTransport;
  late ChatProvider chatProvider;

  const currentUserId = 'usr_alice';
  const currentDeviceId = 'usr_alice_d1';
  const remoteUserId = 'usr_bob';
  const remoteDeviceId = 'usr_bob_d1';
  const testConvId = 'conv_alice_bob';

  final testConv = LocalConversation(
    conversationId: testConvId,
    currentUserId: currentUserId,
    currentDeviceId: currentDeviceId,
    remoteUserId: remoteUserId,
    remoteDeviceId: remoteDeviceId,
    createdAt: DateTime.now().toUtc(),
    updatedAt: DateTime.now().toUtc(),
    lastMessageAt: DateTime.now().toUtc(),
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    secureStorage = _MockSecureStorageAdapter();
    store = LocalMessageStore(
      secureStorage: secureStorage,
      prefs: prefs,
    );

    final socket = _MockSocketClient();
    final cryptoStub = OlmMessageCryptoService.instance;

    fakeTransport = _FakeTransport(
      socketClient: socket,
      cryptoService: cryptoStub,
      localStore: store,
    );

    chatProvider = ChatProvider(
      store: store,
      transport: fakeTransport,
      multiDeviceService: _FakeMultiDeviceService(),
    );

    final auth = AuthProvider();
    auth.setUserForTesting(
      const User(id: currentUserId, username: 'Alice', phone: '+12345'),
    );
    chatProvider.syncAuth(auth, deviceId: currentDeviceId);
  });

  group('ConversationListScreen Widget Tests', () {
    testWidgets('renders empty state with E2EE badge when no conversations exist',
        (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: const ConversationListScreen(),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Messages'), findsOneWidget);
      expect(find.text('No conversations yet'), findsOneWidget);
      expect(find.text('End-to-end encrypted'), findsOneWidget);
      expect(find.byIcon(Icons.chat_bubble_outline_rounded), findsWidgets);
    });

    testWidgets('renders conversation tiles when conversations exist',
        (tester) async {
      // Pre-populate an outgoing message in the store
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_hello',
        sessionId: 'sess_1',
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: remoteUserId,
        recipientDeviceId: remoteDeviceId,
        senderCurve25519Key: 'key_1',
      );

      await store.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: remoteUserId,
        recipientDeviceId: remoteDeviceId,
        conversationId: testConvId,
        clientMessageId: 'cm_widget_test',
        plaintext: 'Hi Bob, are the photos ready?',
        envelope: envelope,
        olmMessageType: 0,
      );

      await chatProvider.loadConversations();

      await tester.pumpWidget(
        _buildTestApp(
          child: const ConversationListScreen(),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(remoteUserId), findsOneWidget);
      expect(find.text('Hi Bob, are the photos ready?'), findsOneWidget);
    });

    testWidgets('search bar filters conversations by remoteUserId',
        (tester) async {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_1',
        sessionId: 'sess_1',
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: 'usr_charlie',
        recipientDeviceId: 'usr_charlie_d1',
        senderCurve25519Key: 'key_1',
      );

      // Add Charlie
      await store.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: 'usr_charlie',
        recipientDeviceId: 'usr_charlie_d1',
        conversationId: 'conv_charlie',
        clientMessageId: 'cm_charlie',
        plaintext: 'Hey Charlie!',
        envelope: envelope,
        olmMessageType: 0,
      );

      // Add Bob
      await store.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: 'usr_bob',
        recipientDeviceId: 'usr_bob_d1',
        conversationId: 'conv_bob',
        clientMessageId: 'cm_bob',
        plaintext: 'Hey Bob!',
        envelope: envelope,
        olmMessageType: 0,
      );

      await chatProvider.loadConversations();

      await tester.pumpWidget(
        _buildTestApp(
          child: const ConversationListScreen(),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('usr_bob'), findsOneWidget);
      expect(find.text('usr_charlie'), findsOneWidget);

      // Enter "charlie" in search
      await tester.enterText(find.byType(TextField), 'charlie');
      await tester.pumpAndSettle();

      expect(find.text('usr_charlie'), findsOneWidget);
      expect(find.text('usr_bob'), findsNothing);
    });
  });

  group('ChatScreen Widget Tests', () {
    testWidgets('renders empty conversation state with security badge',
        (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: ChatScreen(conversation: testConv),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(remoteUserId), findsOneWidget);
      expect(find.text('Start the conversation'), findsOneWidget);
      expect(find.text('Olm E2EE · Signal Protocol'), findsOneWidget);
    });

    testWidgets('renders incoming and outgoing bubbles with status',
        (tester) async {
      // 1. Add outgoing message
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_out',
        sessionId: 'sess_1',
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: remoteUserId,
        recipientDeviceId: remoteDeviceId,
        senderCurve25519Key: 'key_1',
      );

      final outMsg = await store.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: remoteUserId,
        recipientDeviceId: remoteDeviceId,
        conversationId: testConvId,
        clientMessageId: 'cm_out_1',
        plaintext: 'Sent by me',
        envelope: envelope,
        olmMessageType: 0,
      );
      await store.markMessageAcknowledged(
        currentUserId: currentUserId,
        localId: outMsg.localId,
        serverMessageId: 'srv_1',
      );

      // 2. Add incoming message
      await store.persistIncomingAfterDecryption(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        senderUserId: remoteUserId,
        senderDeviceId: remoteDeviceId,
        conversationId: testConvId,
        clientMessageId: 'cm_in_1',
        serverMessageId: 'srv_in_1',
        plaintext: 'Received from Bob',
        olmMessageType: 1,
      );

      await tester.pumpWidget(
        _buildTestApp(
          child: ChatScreen(conversation: testConv),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Sent by me'), findsOneWidget);
      expect(find.text('Received from Bob'), findsOneWidget);
      // Double check icon indicates acknowledged
      expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);
    });

    testWidgets('typing and pressing send emits message through transport',
        (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: ChatScreen(conversation: testConv),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      // Enter message in input field
      await tester.enterText(find.byType(TextField), 'Test message from UI');
      await tester.pumpAndSettle();

      // Tap send button
      await tester.tap(find.byIcon(Icons.send_rounded));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (fakeTransport.sentMessages.isNotEmpty) break;
      }

      expect(fakeTransport.sentMessages, contains('Test message from UI'));
      expect(find.text('Test message from UI'), findsOneWidget);
    });

    testWidgets('failed message displays error icon and retry tap works',
        (tester) async {
      final envelope = OlmCiphertextEnvelope(
        version: 1,
        algorithm: 'm.olm.v1.curve25519-aes-sha2',
        messageType: 0,
        ciphertext: 'cipher_fail',
        sessionId: 'sess_1',
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: remoteUserId,
        recipientDeviceId: remoteDeviceId,
        senderCurve25519Key: 'key_1',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: remoteUserId,
        recipientDeviceId: remoteDeviceId,
        conversationId: testConvId,
        clientMessageId: 'cm_failed_widget',
        plaintext: 'Failed message',
        envelope: envelope,
        olmMessageType: 0,
      );
      await store.markMessageFailed(
        currentUserId: currentUserId,
        localId: msg.localId,
      );

      await tester.pumpWidget(
        _buildTestApp(
          child: ChatScreen(conversation: testConv),
          chatProvider: chatProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Failed message'), findsOneWidget);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);

      // Tap retry icon
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pumpAndSettle();

      expect(fakeTransport.retriedIds, contains(msg.localId));
    });

    testWidgets('renders cleanly in light mode without overflow',
        (tester) async {
      await tester.pumpWidget(
        _buildTestApp(
          child: ChatScreen(conversation: testConv),
          chatProvider: chatProvider,
          theme: AppTheme.light,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(remoteUserId), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
