import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/device_push_token.dart';
import 'api_config.dart';

/// Exceptions for push token management.
class PushTokenException implements Exception {
  const PushTokenException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Phase 4N — Push Token Registration Service.
///
/// Responsibilities:
/// - Registers device push tokens with the blind backend notification relay.
/// - Unregisters push tokens upon user logout or account switch.
/// - Handles token refreshes and invalidation.
/// - Persists current token association locally in device storage.
class PushTokenRegistrationService {
  PushTokenRegistrationService({
    http.Client? httpClient,
    SharedPreferences? prefs,
  }) : _httpClient = httpClient ?? http.Client() {
    _prefs = prefs;
  }

  /// Named constructor for unit tests: accepts an injected [httpClient].
  factory PushTokenRegistrationService.forTesting({
    required http.Client httpClient,
    SharedPreferences? prefs,
  }) =>
      PushTokenRegistrationService(httpClient: httpClient, prefs: prefs);

  static final PushTokenRegistrationService instance = PushTokenRegistrationService();

  final http.Client _httpClient;
  SharedPreferences? _prefs;

  Future<SharedPreferences> _getPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  static const String _prefTokenKeyPrefix = 'push_token_';

  String _currentPlatform() {
    if (kIsWeb) return 'web';
    if (Platform.isAndroid) return 'android';
    if (Platform.isIOS) return 'ios';
    return 'other';
  }

  /// Registers or refreshes a push token for [userId] and [deviceId].
  Future<bool> registerToken({
    required String userId,
    required String deviceId,
    required String pushToken,
    String? authToken,
  }) async {
    if (userId.isEmpty || deviceId.isEmpty || pushToken.isEmpty) {
      throw const PushTokenException('userId, deviceId, and pushToken must not be empty.');
    }

    final tokenRecord = DevicePushToken(
      token: pushToken,
      userId: userId,
      deviceId: deviceId,
      platform: _currentPlatform(),
      updatedAt: DateTime.now().toUtc(),
      isActive: true,
    );

    // Save locally
    final prefs = await _getPrefs();
    await prefs.setString('$_prefTokenKeyPrefix$userId', jsonEncode(tokenRecord.toJson()));

    // Synchronize with backend push registry
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/notifications/register-token');
    try {
      final response = await _httpClient.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          if (authToken != null && authToken.isNotEmpty) 'Authorization': 'Bearer $authToken',
        },
        body: jsonEncode(tokenRecord.toJson()),
      );

      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      debugPrint('[PushTokenRegistrationService] Failed to sync token with backend: $e');
      // Return true if stored locally even if network temporarily failed (offline retryable)
      return true;
    }
  }

  /// Removes push token on logout or account change.
  Future<bool> unregisterToken({
    required String userId,
    required String deviceId,
    String? authToken,
  }) async {
    if (userId.isEmpty) return true;

    final prefs = await _getPrefs();
    final cached = prefs.getString('$_prefTokenKeyPrefix$userId');
    await prefs.remove('$_prefTokenKeyPrefix$userId');

    String? token;
    if (cached != null) {
      try {
        final parsed = DevicePushToken.fromJson(jsonDecode(cached) as Map<String, dynamic>);
        token = parsed.token;
      } catch (_) {}
    }

    final unregisterPayload = <String, dynamic>{
      'userId': userId,
      'deviceId': deviceId,
    };
    if (token != null) {
      unregisterPayload['token'] = token;
    }

    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/notifications/unregister-token');
    try {
      final response = await _httpClient.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          if (authToken != null && authToken.isNotEmpty) 'Authorization': 'Bearer $authToken',
        },
        body: jsonEncode(unregisterPayload),
      );

      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[PushTokenRegistrationService] Failed to unregister token on backend: $e');
      return true;
    }
  }

  /// Gets the currently cached push token record for [userId].
  Future<DevicePushToken?> getRegisteredToken(String userId) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString('$_prefTokenKeyPrefix$userId');
    if (raw == null) return null;
    try {
      return DevicePushToken.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
