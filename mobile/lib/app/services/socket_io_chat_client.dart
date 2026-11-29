import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io_client;
import 'encrypted_chat_transport_service.dart';

/// Production-ready Socket.IO client adapter for real-time E2EE messaging.
/// Works locally, on LAN, and across remote staging/production domains (App Store & Play Store).
class SocketIoChatClient implements ChatSocketClient {
  SocketIoChatClient({
    required this.serverUrl,
    required this.token,
    required this.deviceId,
  });

  final String serverUrl;
  final String token;
  final String deviceId;

  io_client.Socket? _socket;
  bool _disposed = false;

  final _receiveController = StreamController<Map<String, dynamic>>.broadcast();
  final _ackController = StreamController<Map<String, dynamic>>.broadcast();
  final _errorController = StreamController<Map<String, dynamic>>.broadcast();
  final _deliveryReceiptController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _readReceiptController =
      StreamController<Map<String, dynamic>>.broadcast();
  final _connectionStateController = StreamController<bool>.broadcast();
  final _sessionTerminatedController =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Fires when the server revokes this device's session.
  Stream<Map<String, dynamic>> get onSessionTerminated =>
      _sessionTerminatedController.stream;

  @override
  bool get isConnected => _socket?.connected ?? false;

  @override
  Stream<Map<String, dynamic>> get onMessageReceive =>
      _receiveController.stream;

  @override
  Stream<Map<String, dynamic>> get onMessageAck => _ackController.stream;

  @override
  Stream<Map<String, dynamic>> get onMessageError => _errorController.stream;

  @override
  Stream<Map<String, dynamic>> get onDeliveryReceipt =>
      _deliveryReceiptController.stream;

  @override
  Stream<Map<String, dynamic>> get onReadReceipt =>
      _readReceiptController.stream;

  @override
  Stream<bool> get connectionStateStream => _connectionStateController.stream;

  @override
  Future<void> connect() async {
    if (_disposed) return;
    if (_socket != null && _socket!.connected) return;

    final completer = Completer<void>();

    try {
      _socket?.dispose();

      // forceNew: socket_io_client caches one Manager per URL. Without it a
      // second account signing in on the same phone reuses the first
      // account's socket and auth token.
      final opts = io_client.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': token, 'deviceId': deviceId})
          .setExtraHeaders({'x-device-id': deviceId})
          .enableForceNew()
          .disableAutoConnect()
          .enableReconnection()
          .setReconnectionAttempts(double.infinity)
          .setReconnectionDelay(1000)
          .setReconnectionDelayMax(5000)
          .build();

      final socket = io_client.io(serverUrl, opts);
      _socket = socket;

      socket.onConnect((_) {
        debugPrint(
          '[SocketIoChatClient] Connected to $serverUrl (device: $deviceId)',
        );
        if (!_connectionStateController.isClosed) {
          _connectionStateController.add(true);
        }
        if (!completer.isCompleted) {
          completer.complete();
        }
      });

      socket.onDisconnect((reason) {
        debugPrint('[SocketIoChatClient] Disconnected: $reason');
        if (!_connectionStateController.isClosed) {
          _connectionStateController.add(false);
        }
      });

      socket.onConnectError((err) {
        debugPrint('[SocketIoChatClient] Connection error: $err');
        if (!completer.isCompleted) {
          completer
              .complete(); // Don't block caller indefinitely on transient network errors
        }
      });

      socket.on('msg:receive', (data) {
        if (!_receiveController.isClosed && data is Map) {
          _receiveController.add(Map<String, dynamic>.from(data));
        }
      });

      socket.on('msg:ack', (data) {
        if (!_ackController.isClosed && data is Map) {
          _ackController.add(Map<String, dynamic>.from(data));
        }
      });

      socket.on('msg:error', (data) {
        if (!_errorController.isClosed && data is Map) {
          _errorController.add(Map<String, dynamic>.from(data));
        }
      });

      socket.on('msg:delivery_receipt', (data) {
        if (!_deliveryReceiptController.isClosed && data is Map) {
          _deliveryReceiptController.add(Map<String, dynamic>.from(data));
        }
      });

      socket.on('msg:read_receipt', (data) {
        if (!_readReceiptController.isClosed && data is Map) {
          _readReceiptController.add(Map<String, dynamic>.from(data));
        }
      });

      // The server revoked this device (signed in elsewhere / account deleted).
      // Stop reconnecting, otherwise the client would retry forever with a
      // device the server will keep rejecting.
      socket.on('session:terminated', (data) {
        debugPrint('[SocketIoChatClient] Session terminated by server: $data');
        if (!_sessionTerminatedController.isClosed) {
          _sessionTerminatedController.add(
            data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{},
          );
        }
        disconnect();
      });

      socket.connect();

      // Timeout fallback to let app flow continue if offline
      Future.delayed(const Duration(seconds: 5), () {
        if (!completer.isCompleted) {
          completer.complete();
        }
      });
    } catch (e) {
      debugPrint('[SocketIoChatClient] Failed to initialize socket: $e');
      if (!completer.isCompleted) completer.complete();
    }

    return completer.future;
  }

  @override
  void emit(String event, Map<String, dynamic> data) {
    if (_disposed || _socket == null) return;
    _socket?.emit(event, data);
  }

  @override
  Future<void> disconnect() async {
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
    if (!_connectionStateController.isClosed) {
      _connectionStateController.add(false);
    }
  }

  void dispose() {
    _disposed = true;
    disconnect();
    _receiveController.close();
    _ackController.close();
    _errorController.close();
    _deliveryReceiptController.close();
    _readReceiptController.close();
    _connectionStateController.close();
    _sessionTerminatedController.close();
  }
}
