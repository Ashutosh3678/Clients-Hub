import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Phase 4N — Incoming Notification Payload (Metadata only).
///
/// Security Invariants:
/// - Never includes plaintext body, media keys, or GPS coordinates.
/// - Carries solely routing identifiers (conversationId, senderUserId, isGroup).
class EncryptedNotificationPayload {
  const EncryptedNotificationPayload({
    required this.conversationId,
    required this.senderUserId,
    this.senderDisplayName,
    this.groupName,
    this.isGroup = false,
    this.clientMessageId,
  });

  final String conversationId;
  final String senderUserId;
  final String? senderDisplayName;
  final String? groupName;
  final bool isGroup;
  final String? clientMessageId;

  Map<String, dynamic> toJson() => {
        'conversationId': conversationId,
        'senderUserId': senderUserId,
        if (senderDisplayName != null) 'senderDisplayName': senderDisplayName,
        if (groupName != null) 'groupName': groupName,
        'isGroup': isGroup,
        if (clientMessageId != null) 'clientMessageId': clientMessageId,
      };

  factory EncryptedNotificationPayload.fromJson(Map<String, dynamic> json) {
    return EncryptedNotificationPayload(
      conversationId: json['conversationId'] as String? ?? '',
      senderUserId: json['senderUserId'] as String? ?? '',
      senderDisplayName: json['senderDisplayName'] as String?,
      groupName: json['groupName'] as String?,
      isGroup: json['isGroup'] as bool? ?? false,
      clientMessageId: json['clientMessageId'] as String?,
    );
  }
}

/// Phase 4N — Privacy-Preserving Notification Service.
///
/// Responsibilities:
/// - Displays local OS push alerts with sanitized, generic text (e.g., "New encrypted message").
/// - Ensures zero plaintext message content, location coordinates, or encryption keys are ever leaked in notifications.
/// - Handles notification tap callbacks and dispatches stream events for navigation routing.
class EncryptedNotificationService {
  EncryptedNotificationService({FlutterLocalNotificationsPlugin? plugin})
      : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static final EncryptedNotificationService instance = EncryptedNotificationService();

  final FlutterLocalNotificationsPlugin _plugin;
  final StreamController<EncryptedNotificationPayload> _notificationTaps =
      StreamController<EncryptedNotificationPayload>.broadcast();

  Stream<EncryptedNotificationPayload> get onNotificationTap => _notificationTaps.stream;

  static const String _channelId = 'encrypted_chat_messages';
  static const String _channelName = 'Encrypted Messages';
  static const String _channelDesc = 'Privacy-preserving notifications for new encrypted messages';

  static const AndroidNotificationDetails _androidDetails = AndroidNotificationDetails(
    _channelId,
    _channelName,
    channelDescription: _channelDesc,
    importance: Importance.high,
    priority: Priority.high,
    showWhen: true,
    enableVibration: true,
  );

  static const NotificationDetails _notificationDetails = NotificationDetails(
    android: _androidDetails,
    iOS: DarwinNotificationDetails(
      presentAlert: true,
      presentBadge: true,
      presentSound: true,
    ),
  );

  bool _initialized = false;

  /// Initializes the local notifications plugin for encrypted chat notifications.
  Future<void> initialize() async {
    if (_initialized) return;

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _plugin.initialize(
      settings: initSettings,
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload;
        if (payload != null && payload.isNotEmpty) {
          _handleRawPayload(payload);
        }
      },
    );

    _initialized = true;
  }

  /// Requests notification permission on Android 13+ and iOS.
  Future<bool> requestNotificationPermission() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      final granted = await android.requestNotificationsPermission();
      return granted ?? false;
    }

    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      final granted = await ios.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      return granted ?? false;
    }

    return true;
  }

  /// Checks whether notifications are allowed by system settings.
  Future<bool> areNotificationsEnabled() async {
    final android = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    if (android != null) {
      return await android.areNotificationsEnabled() ?? false;
    }

    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      return (await ios.checkPermissions())?.isEnabled ?? false;
    }

    return true;
  }

  static final RegExp _rawIdPattern = RegExp(r'^[a-fA-F0-9]{24}$');

  String _resolveTitle(EncryptedNotificationPayload payload) {
    if (payload.isGroup) {
      return payload.groupName?.isNotEmpty == true
          ? payload.groupName!
          : 'Group Message';
    }
    final display = payload.senderDisplayName?.trim() ?? '';
    if (display.isNotEmpty && !_rawIdPattern.hasMatch(display)) {
      return display;
    }
    final raw = payload.senderUserId.trim();
    if (raw.isNotEmpty && !_rawIdPattern.hasMatch(raw)) {
      return raw;
    }
    return 'Clients Hub';
  }

  /// Displays a privacy-preserving notification without technical jargon or raw IDs.
  ///
  /// CRITICAL PRIVACY INVARIANT:
  /// - [title] displays only the sender name or group title.
  /// - [body] is ALWAYS a generic string ("New message"), NEVER the decrypted plaintext.
  Future<void> showMessageNotification({
    required EncryptedNotificationPayload payload,
  }) async {
    final int id = payload.conversationId.hashCode.abs() % 100000;

    final String title = _resolveTitle(payload);

    // Generic privacy-preserving body text (user-friendly, no crypto jargon)
    const String body = 'New message';

    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: _notificationDetails,
        payload: '${payload.conversationId}|${payload.senderUserId}|${payload.isGroup}',
      );
    } catch (e) {
      debugPrint('[EncryptedNotificationService] Failed to show notification: $e');
    }
  }

  void _handleRawPayload(String raw) {
    try {
      final parts = raw.split('|');
      if (parts.isNotEmpty) {
        final convId = parts[0];
        final sender = parts.length > 1 ? parts[1] : '';
        final isGroup = parts.length > 2 ? parts[2] == 'true' : false;

        _notificationTaps.add(
          EncryptedNotificationPayload(
            conversationId: convId,
            senderUserId: sender,
            isGroup: isGroup,
          ),
        );
      }
    } catch (e) {
      debugPrint('[EncryptedNotificationService] Failed to parse notification payload: $e');
    }
  }

  /// Dismisses notifications for a specific conversation once read.
  Future<void> cancelForConversation(String conversationId) async {
    try {
      final int id = conversationId.hashCode.abs() % 100000;
      await _plugin.cancel(id: id);
    } catch (e) {
      debugPrint('[EncryptedNotificationService] Failed to cancel notification: $e');
    }
  }

  void dispose() {
    _notificationTaps.close();
  }
}
