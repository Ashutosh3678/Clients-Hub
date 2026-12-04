import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/device_registry.dart';
import '../models/local_message.dart';
import 'api_config.dart';
import 'local_message_store.dart';
import 'olm_message_crypto_service.dart';

/// Abstract Socket.IO transport adapter interface.
/// Allows production WebSocket / Socket.IO implementations as well as
/// deterministic in-memory mock implementations for automated tests.
abstract class ChatSocketClient {
  bool get isConnected;
  Stream<Map<String, dynamic>> get onMessageReceive;
  Stream<Map<String, dynamic>> get onMessageAck;
  Stream<Map<String, dynamic>> get onMessageError;
  Stream<Map<String, dynamic>> get onDeliveryReceipt;
  Stream<Map<String, dynamic>> get onReadReceipt;
  Stream<bool> get connectionStateStream;

  void emit(String event, Map<String, dynamic> data);
  Future<void> connect();
  Future<void> disconnect();
}

/// Confirmation returned when a message has been encrypted and acknowledged
/// by the blind relay.
class SentMessageAck {
  const SentMessageAck({
    required this.messageId,
    required this.clientMessageId,
    required this.conversationId,
    required this.serverReceivedAt,
    required this.isDuplicate,
  });

  final String messageId;
  final String clientMessageId;
  final String conversationId;
  final DateTime serverReceivedAt;
  final bool isDuplicate;
}

/// Incoming decrypted message received via the encrypted transport relay.
class ReceivedEncryptedMessage {
  const ReceivedEncryptedMessage({
    required this.messageId,
    required this.clientMessageId,
    required this.conversationId,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.recipientUserId,
    required this.recipientDeviceId,
    required this.plaintext,
    required this.sessionId,
    required this.olmMessageType,
    required this.serverReceivedAt,
    required this.isTofuVerified,
  });

  final String messageId;
  final String clientMessageId;
  final String conversationId;
  final String senderUserId;
  final String senderDeviceId;
  final String recipientUserId;
  final String recipientDeviceId;
  final String plaintext;
  final String sessionId;
  final int olmMessageType;
  final DateTime serverReceivedAt;
  final bool isTofuVerified;
}

/// Phase 4E.1 — Encrypted Chat Transport Service.
///
/// Integrates client-side E2EE Olm message encryption and decryption
/// ([OlmMessageCryptoService]) with the backend blind message relay
/// ([ChatSocketClient]).
///
/// Security Invariants:
/// - The backend blind relay NEVER receives plaintext content or keys.
/// - The transport layer receives only serialized `olmPayload` containing
///   `messageType` (0 or 1) and base64 `ciphertext`.
/// - Outbound messages are encrypted and their ratchets persisted before
///   emitting over transport.
/// - Outbound messages are NOT automatically re-encrypted on network timeouts
///   to strictly prevent ratchet divergence / double-ratchet step reuse.
/// - Inbound messages are validated, decrypted client-side, and authenticated
///   against device/context boundaries.
/// - Delivery acknowledgments (`msg:delivered`) are emitted only AFTER the
///   encrypted envelope is successfully decrypted and validated on the client.
class EncryptedChatTransportService {
  EncryptedChatTransportService({
    required ChatSocketClient socketClient,
    required OlmMessageCryptoService cryptoService,
    LocalMessageStore? localStore,
    this.localUserId,
    this.localDeviceId,
    this.readAuthToken,
    http.Client? httpClient,
  })  : _socket = socketClient,
        _crypto = cryptoService,
        _store = localStore,
        _http = httpClient ?? http.Client() {
    _initSubscriptions();
  }

  final ChatSocketClient _socket;
  final OlmMessageCryptoService _crypto;
  final LocalMessageStore? _store;
  final http.Client _http;
  final String? localUserId;
  final String? localDeviceId;

  /// Returns the signed-in access token so a message can be posted over HTTP
  /// when the socket is not connected. Null skips the HTTP fallback.
  final String? Function()? readAuthToken;

  final StreamController<ReceivedEncryptedMessage> _incomingMessagesController =
      StreamController<ReceivedEncryptedMessage>.broadcast();

  final Map<String, Completer<SentMessageAck>> _pendingAcks = {};
  final List<StreamSubscription> _subscriptions = [];

  Stream<ReceivedEncryptedMessage> get incomingMessages =>
      _incomingMessagesController.stream;

  void _initSubscriptions() {
    _subscriptions.add(
      _socket.onMessageAck.listen(_handleServerAck),
    );
    _subscriptions.add(
      _socket.onMessageError.listen(_handleServerError),
    );
    _subscriptions.add(
      _socket.onMessageReceive.listen(_handleIncomingRelayMessage),
    );
  }

  /// Sends an end-to-end encrypted message over the blind relay transport.
  ///
  /// Steps:
  /// 1. Verifies socket connection state.
  /// 2. Encrypts [plaintext] via [OlmMessageCryptoService.encryptMessage] using
  ///    the established Olm session for `(recipientUserId, recipientDeviceId)`.
  ///    (Ratchet state is safely mutated and persisted before transport).
  /// 3. Formats the blind relay payload containing ONLY `olmPayload: { messageType, ciphertext }`.
  ///    No plaintext or private keys are ever included.
  /// 4. Emits `msg:send` over the socket and awaits backend acknowledgment (`msg:ack`).
  /// 5. Rejection or timeout returns typed [TransportException] without re-encrypting.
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
    _validateClientMessageId(clientMessageId);

    // 1. Encrypt message locally using genuine Vodozemac Olm session
    final encrypted = await _crypto.encryptMessage(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      plaintext: plaintext,
    );

    // 2. Persist outgoing message before transport attempt (if store configured)
    final store = _store;
    LocalMessage? localMessage;
    if (store != null) {
      localMessage = await store.persistOutgoingBeforeTransport(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        conversationId: conversationId,
        clientMessageId: clientMessageId,
        plaintext: plaintext,
        envelope: encrypted.envelope,
        olmMessageType: encrypted.envelope.messageType,
        sessionId: encrypted.sessionId,
      );
    }

    // 3. Prepare transport envelope with blind olmPayload (NO PLAINTEXT)
    final transportPayload = <String, dynamic>{
      'conversationId': conversationId,
      'recipientUserId': recipientUserId,
      'recipientDeviceId': recipientDeviceId,
      'clientMessageId': clientMessageId,
      'tempId': clientMessageId,
      'olmPayload': {
        'messageType': encrypted.envelope.messageType,
        'ciphertext': encrypted.envelope.ciphertext,
      },
    };

    // 4. Deliver the ciphertext. Prefer the live socket, and fall back to HTTP
    // so a message still reaches the other photographer when the socket is down.
    // The same clientMessageId makes a second delivery idempotent.
    try {
      final ack = await _deliverEnvelope(
        payload: transportPayload,
        clientMessageId: clientMessageId,
        senderDeviceId: currentDeviceId,
        timeout: timeout,
      );
      if (localMessage != null && store != null) {
        await store.markMessageAcknowledged(
          currentUserId: currentUserId,
          localId: localMessage.localId,
          serverMessageId: ack.messageId,
        );
      }
      return ack;
    } catch (e) {
      if (localMessage != null && store != null) {
        await store.markMessageFailed(
          currentUserId: currentUserId,
          localId: localMessage.localId,
        );
      }
      rethrow;
    }
  }

  Future<SentMessageAck> _deliverEnvelope({
    required Map<String, dynamic> payload,
    required String clientMessageId,
    required String senderDeviceId,
    required Duration timeout,
  }) async {
    if (_socket.isConnected) {
      final completer = Completer<SentMessageAck>();
      _pendingAcks[clientMessageId] = completer;
      _socket.emit('msg:send', payload);
      try {
        return await completer.future.timeout(
          timeout,
          onTimeout: () {
            _pendingAcks.remove(clientMessageId);
            throw TransportTimeoutException(
              'Timeout waiting for message acknowledgment (clientMessageId: $clientMessageId).',
            );
          },
        );
      } on TransportTimeoutException {
        final httpAck = await _postEnvelope(payload, senderDeviceId: senderDeviceId);
        if (httpAck != null) return httpAck;
        rethrow;
      }
    }

    final httpAck = await _postEnvelope(payload, senderDeviceId: senderDeviceId);
    if (httpAck != null) return httpAck;
    throw const TransportNotConnectedException('Socket is not connected.');
  }

  /// Posts the same blind ciphertext the socket would send. Returns null when
  /// HTTP is not configured or the server cannot be reached.
  Future<SentMessageAck?> _postEnvelope(
    Map<String, dynamic> payload, {
    required String senderDeviceId,
  }) async {
    final token = readAuthToken?.call();
    final conversationId = payload['conversationId'] as String? ?? '';
    if (token == null || token.isEmpty || conversationId.isEmpty || senderDeviceId.isEmpty) {
      return null;
    }
    try {
      final uri = Uri.parse(
        '${ApiConfig.baseUrl}/chat/conversations/$conversationId/messages',
      );
      final response = await _http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'x-device-id': senderDeviceId,
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200 && response.statusCode != 201) {
        return null;
      }
      final body = jsonDecode(response.body);
      if (body is! Map) return null;
      final map = Map<String, dynamic>.from(body);
      if (map['success'] != true || (map['messageId'] as String? ?? '').isEmpty) {
        return null;
      }
      return SentMessageAck(
        messageId: map['messageId'] as String,
        clientMessageId: map['clientMessageId'] as String? ?? payload['clientMessageId'] as String? ?? '',
        conversationId: map['conversationId'] as String? ?? conversationId,
        serverReceivedAt: DateTime.tryParse(map['serverReceivedAt'] as String? ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
        isDuplicate: map['isDuplicate'] as bool? ?? false,
      );
    } catch (_) {
      return null;
    }
  }

  /// Retries sending a previously failed outgoing message without re-encrypting.
  ///
  /// Reuses the exact persisted [OlmCiphertextEnvelope] stored at rest,
  /// preserving ratchet state and preventing double-advance / divergence.
  Future<SentMessageAck> retryFailedMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String localId,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final store = _store;
    if (store == null) {
      throw const TransportGeneralException('LocalMessageStore is not configured for retry.');
    }

    final message = await store.getMessageByLocalId(
      userId: currentUserId,
      localId: localId,
      loadBody: false,
    );

    if (message == null) {
      throw TransportValidationException('Message with localId $localId not found.');
    }

    if (message.direction != MessageDirection.outgoing) {
      throw const TransportValidationException('Cannot retry an incoming message.');
    }

    final envelope = await store.getOutgoingCiphertextEnvelope(
      userId: currentUserId,
      localId: localId,
    );

    if (envelope == null) {
      throw TransportValidationException('Persisted ciphertext envelope not found for localId $localId.');
    }

    final transportPayload = <String, dynamic>{
      'conversationId': message.conversationId,
      'recipientUserId': message.recipientUserId,
      'recipientDeviceId': message.recipientDeviceId,
      'clientMessageId': message.clientMessageId,
      'tempId': message.clientMessageId,
      'olmPayload': {
        'messageType': envelope.messageType,
        'ciphertext': envelope.ciphertext,
      },
    };

    await store.markMessageSent(
      currentUserId: currentUserId,
      localId: localId,
    );

    try {
      final ack = await _deliverEnvelope(
        payload: transportPayload,
        clientMessageId: message.clientMessageId,
        senderDeviceId: currentDeviceId,
        timeout: timeout,
      );
      await store.markMessageAcknowledged(
        currentUserId: currentUserId,
        localId: localId,
        serverMessageId: ack.messageId,
      );
      return ack;
    } catch (e) {
      await store.markMessageFailed(
        currentUserId: currentUserId,
        localId: localId,
      );
      rethrow;
    }
  }

  /// Handles incoming `msg:receive` events emitted from the backend relay.
  Future<void> _handleIncomingRelayMessage(Map<String, dynamic> raw) async {
    final messageId = raw['messageId'] as String? ?? '';
    final conversationId = raw['conversationId'] as String? ?? '';
    final clientMessageId = raw['clientMessageId'] as String? ?? '';
    final senderUserId = raw['senderUserId'] as String? ?? '';
    final senderDeviceId = raw['senderDeviceId'] as String? ?? '';
    final senderIdentityKey = raw['senderIdentityKey'] as String? ?? '';
    final recipientUserId = raw['recipientUserId'] as String? ?? '';
    final recipientDeviceId = raw['recipientDeviceId'] as String? ?? '';
    final serverReceivedAtStr = raw['serverReceivedAt'] as String? ?? '';
    final olmPayloadMap = raw['olmPayload'] as Map<String, dynamic>?;

    if (messageId.isEmpty ||
        conversationId.isEmpty ||
        senderUserId.isEmpty ||
        senderDeviceId.isEmpty ||
        recipientUserId.isEmpty ||
        recipientDeviceId.isEmpty ||
        senderIdentityKey.isEmpty ||
        olmPayloadMap == null) {
      // Discard malformed transport envelope
      return;
    }

    final messageType = olmPayloadMap['messageType'] as int?;
    final ciphertext = olmPayloadMap['ciphertext'] as String?;

    if (messageType == null || (messageType != 0 && messageType != 1) || ciphertext == null || ciphertext.trim().isEmpty) {
      return;
    }

    final resolvedRecipientId = localUserId ?? recipientUserId;
    final resolvedDeviceId = localDeviceId ?? recipientDeviceId;

    // Check for matching active session
    var expectedSession = await _crypto.getValidSession(
      currentUserId: resolvedRecipientId,
      currentDeviceId: resolvedDeviceId,
      remoteUserId: senderUserId,
      remoteDeviceId: senderDeviceId,
    );
    if (expectedSession == null && resolvedDeviceId != recipientDeviceId) {
      expectedSession = await _crypto.getValidSession(
        currentUserId: resolvedRecipientId,
        currentDeviceId: recipientDeviceId,
        remoteUserId: senderUserId,
        remoteDeviceId: senderDeviceId,
      );
    }

    // If messageType is 1, an active session must already exist
    if (messageType == 1 && expectedSession == null) {
      return;
    }

    final envelope = OlmCiphertextEnvelope(
      version: OlmMessageCryptoService.protocolVersion,
      algorithm: OlmMessageCryptoService.olmAlgorithm,
      messageType: messageType,
      ciphertext: ciphertext,
      sessionId: expectedSession?.sessionId ?? '',
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: resolvedRecipientId,
      recipientDeviceId: resolvedDeviceId,
      senderCurve25519Key: senderIdentityKey,
    );

    try {
      // Decrypt and validate inner message payload strictly on client
      final decrypted = await _crypto.decryptMessage(
        currentUserId: resolvedRecipientId,
        currentDeviceId: resolvedDeviceId,
        envelope: envelope,
        expectedSenderUserId: senderUserId,
        expectedSenderDeviceId: senderDeviceId,
      );

      final serverReceivedAt = DateTime.tryParse(serverReceivedAtStr)?.toUtc() ?? DateTime.now().toUtc();

      // Persist locally before emitting delivery ack or notifying UI
      final store = _store;
      if (store != null) {
        await store.persistIncomingAfterDecryption(
          currentUserId: resolvedRecipientId,
          currentDeviceId: resolvedDeviceId,
          senderUserId: senderUserId,
          senderDeviceId: senderDeviceId,
          conversationId: conversationId,
          clientMessageId: clientMessageId,
          serverMessageId: messageId,
          plaintext: decrypted.plaintext,
          olmMessageType: messageType,
          sessionId: decrypted.sessionId,
          serverReceivedAt: serverReceivedAt,
        );
      }

      final receivedMessage = ReceivedEncryptedMessage(
        messageId: messageId,
        clientMessageId: clientMessageId,
        conversationId: conversationId,
        senderUserId: senderUserId,
        senderDeviceId: senderDeviceId,
        recipientUserId: resolvedRecipientId,
        recipientDeviceId: resolvedDeviceId,
        plaintext: decrypted.plaintext,
        sessionId: decrypted.sessionId,
        olmMessageType: messageType,
        serverReceivedAt: serverReceivedAt,
        isTofuVerified: decrypted.isTofuVerified,
      );

      _incomingMessagesController.add(receivedMessage);

      // Send delivery acknowledgment back to relay only AFTER decryption AND persistence succeed
      _socket.emit('msg:delivered', {
        'messageId': messageId,
      });
    } catch (_) {
      // Decryption or persistence failed, session quarantined, or context tampered.
      // Discard without emitting msg:delivered or exposing plaintext.
    }
  }

  void emitDeliveryReceipt({required String messageId}) {
    _socket.emit('msg:delivered', {
      'messageId': messageId,
    });
  }

  void joinConversationRoom(String conversationId) {
    if (conversationId.isNotEmpty) {
      _socket.emit('conv:join', {'conversationId': conversationId});
    }
  }

  void leaveConversationRoom(String conversationId) {
    if (conversationId.isNotEmpty) {
      _socket.emit('conv:leave', {'conversationId': conversationId});
    }
  }

  void _handleServerAck(Map<String, dynamic> ack) {
    final clientMessageId = ack['clientMessageId'] as String? ?? ack['tempId'] as String? ?? '';
    final completer = _pendingAcks.remove(clientMessageId);
    if (completer != null && !completer.isCompleted) {
      final messageId = ack['messageId'] as String? ?? '';
      final conversationId = ack['conversationId'] as String? ?? '';
      final serverReceivedAtStr = ack['serverReceivedAt'] as String? ?? '';
      final isDuplicate = ack['isDuplicate'] as bool? ?? false;

      completer.complete(
        SentMessageAck(
          messageId: messageId,
          clientMessageId: clientMessageId,
          conversationId: conversationId,
          serverReceivedAt: DateTime.tryParse(serverReceivedAtStr)?.toUtc() ?? DateTime.now().toUtc(),
          isDuplicate: isDuplicate,
        ),
      );
    }
  }

  void _handleServerError(Map<String, dynamic> error) {
    final clientMessageId = error['clientMessageId'] as String? ?? error['tempId'] as String? ?? '';
    final completer = _pendingAcks.remove(clientMessageId);
    if (completer != null && !completer.isCompleted) {
      final code = error['code'] as String? ?? 'UNKNOWN_ERROR';
      final message = error['message'] as String? ?? 'Server rejected message';
      completer.completeError(
        TransportServerException(message: message, code: code),
      );
    }
  }

  void _validateClientMessageId(String id) {
    final regex = RegExp(r'^[a-zA-Z0-9_-]{8,128}$');
    if (!regex.hasMatch(id.trim())) {
      throw const TransportValidationException(
        'clientMessageId must be alphanumeric, dash, or underscore between 8 and 128 chars.',
      );
    }
  }

  Future<void> dispose() async {
    for (final s in _subscriptions) {
      await s.cancel();
    }
    _subscriptions.clear();
    for (final completer in _pendingAcks.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          const TransportGeneralException('Transport service disposed.'),
        );
      }
    }
    _pendingAcks.clear();
    await _incomingMessagesController.close();
  }

  // ── Phase 4J: Multi-Device Fan-Out ──────────────────────────────────────────

  /// Sends individual Olm-encrypted copies to each device in [targetDevices].
  ///
  /// Each device receives a device-specific Olm ciphertext (using that
  /// device's established session). The backend relay sees only opaque
  /// device-scoped ciphertexts — never plaintext.
  ///
  /// A per-device [clientMessageId] suffix prevents duplicate persisted records:
  ///   `${baseClientMessageId}_${deviceId}`.
  ///
  /// Returns a [FanOutResult] summarising per-device success/failure.
  /// Partial delivery (some devices failed) is considered success for
  /// already-delivered devices.
  Future<FanOutResult> sendToAllDevices({
    required String currentUserId,
    required String currentDeviceId,
    required String conversationId,
    required String baseClientMessageId,
    required String plaintext,
    required List<KnownDevice> targetDevices,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    _validateClientMessageId(baseClientMessageId);

    final results = <DeviceDeliveryResult>[];

    for (final device in targetDevices) {
      if (!device.isEligible) {
        // Revoked device — skip silently, record failure
        results.add(DeviceDeliveryResult(
          userId: device.userId,
          deviceId: device.deviceId,
          success: false,
          errorMessage: 'Device is revoked.',
        ));
        continue;
      }

      // Per-device suffix keeps clientMessageIds unique across the fan-out
      final deviceClientMsgId = '${baseClientMessageId}_${device.deviceId}';
      _validateClientMessageId(deviceClientMsgId);

      try {
        await sendEncryptedMessage(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          recipientUserId: device.userId,
          recipientDeviceId: device.deviceId,
          conversationId: conversationId,
          clientMessageId: deviceClientMsgId,
          plaintext: plaintext,
          timeout: timeout,
        );
        results.add(DeviceDeliveryResult(
          userId: device.userId,
          deviceId: device.deviceId,
          success: true,
        ));
      } catch (e) {
        results.add(DeviceDeliveryResult(
          userId: device.userId,
          deviceId: device.deviceId,
          success: false,
          errorMessage: e.toString(),
        ));
      }
    }

    return FanOutResult(
      clientMessageId: baseClientMessageId,
      results: results,
    );
  }
}

// ── Exceptions ─────────────────────────────────────────────────────────────

abstract class TransportException implements Exception {
  const TransportException(this.message);
  final String message;
  @override
  String toString() => '$runtimeType: $message';
}

class TransportGeneralException extends TransportException {
  const TransportGeneralException(super.message);
}

class TransportNotConnectedException extends TransportException {
  const TransportNotConnectedException(super.message);
}

class TransportValidationException extends TransportException {
  const TransportValidationException(super.message);
}

class TransportTimeoutException extends TransportException {
  const TransportTimeoutException(super.message);
}

class TransportServerException extends TransportException {
  const TransportServerException({
    required String message,
    required this.code,
  }) : super(message);

  final String code;

  @override
  String toString() => 'TransportServerException [$code]: $message';
}
