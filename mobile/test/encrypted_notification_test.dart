// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_studio/app/models/device_push_token.dart';
import 'package:lumen_studio/app/services/encrypted_notification_service.dart';
import 'package:lumen_studio/app/services/push_token_registration_service.dart';

void main() {
  // ── EncryptedNotificationPayload ─────────────────────────────────────────

  group('EncryptedNotificationPayload', () {
    test('toJson/fromJson roundtrip preserves routing fields', () {
      const payload = EncryptedNotificationPayload(
        conversationId: 'conv-abc',
        senderUserId: 'user-xyz',
        isGroup: true,
        clientMessageId: 'msg-001',
      );
      final json = payload.toJson();
      final restored = EncryptedNotificationPayload.fromJson(json);

      expect(restored.conversationId, 'conv-abc');
      expect(restored.senderUserId, 'user-xyz');
      expect(restored.isGroup, true);
      expect(restored.clientMessageId, 'msg-001');
    });

    test('toJson does NOT contain plaintext or message body', () {
      const payload = EncryptedNotificationPayload(
        conversationId: 'conv-abc',
        senderUserId: 'user-xyz',
      );
      final json = payload.toJson();

      // Must not have any body/plaintext/content keys
      expect(json.containsKey('body'), isFalse,
          reason: 'Notification JSON must never contain a body field');
      expect(json.containsKey('plaintext'), isFalse,
          reason: 'Notification JSON must never contain plaintext');
      expect(json.containsKey('content'), isFalse,
          reason: 'Notification JSON must never contain content field');
      expect(json.containsKey('message'), isFalse,
          reason: 'Notification JSON must never contain message field');
    });

    test('fromJson defaults isGroup to false when absent', () {
      final payload = EncryptedNotificationPayload.fromJson({
        'conversationId': 'c1',
        'senderUserId': 'u1',
        'clientMessageId': 'm1',
      });
      expect(payload.isGroup, false);
    });

    test('toJson contains only routing fields (no message body)', () {
      const payload = EncryptedNotificationPayload(
        conversationId: 'c1',
        senderUserId: 'u1',
        isGroup: false,
        clientMessageId: 'm1',
      );
      final keys = payload.toJson().keys.toSet();
      // Required routing keys
      expect(keys, containsAll({'conversationId', 'senderUserId', 'isGroup', 'clientMessageId'}));
      // No message body fields ever
      expect(keys, isNot(contains('body')));
      expect(keys, isNot(contains('plaintext')));
      expect(keys, isNot(contains('content')));
    });
  });

  // ── DevicePushToken ───────────────────────────────────────────────────────

  group('DevicePushToken', () {
    test('toJson/fromJson roundtrip', () {
      final original = DevicePushToken(
        token: 'tok-abc123',
        platform: 'android',
        userId: 'user-1',
        deviceId: 'dev-1',
        updatedAt: DateTime.utc(2024, 1, 15),
        isActive: true,
      );
      final json = original.toJson();
      final restored = DevicePushToken.fromJson(json);

      expect(restored.token, original.token);
      expect(restored.platform, original.platform);
      expect(restored.userId, original.userId);
      expect(restored.deviceId, original.deviceId);
      expect(restored.updatedAt, original.updatedAt);
      expect(restored.isActive, original.isActive);
    });

    test('fromJson defaults isActive to true when absent', () {
      final token = DevicePushToken.fromJson({
        'token': 'tok',
        'platform': 'ios',
        'userId': 'u1',
        'deviceId': 'd1',
        'updatedAt': '2024-01-01T00:00:00.000Z',
      });
      expect(token.isActive, true);
    });
  });

  // ── PushTokenRegistrationService ─────────────────────────────────────────

  group('PushTokenRegistrationService', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('registerToken POSTs to correct endpoint with token/userId/deviceId', () async {
      String? capturedUrl;
      Map<String, dynamic>? capturedBody;

      final client = MockClient((request) async {
        capturedUrl = request.url.toString();
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"success":true}', 200);
      });

      final service = PushTokenRegistrationService.forTesting(httpClient: client);
      await service.registerToken(
        pushToken: 'my-push-token',
        userId: 'user-99',
        deviceId: 'dev-99',
        authToken: 'bearer-tok',
      );

      expect(capturedUrl, contains('/notifications/register-token'));
      expect(capturedBody?['token'], 'my-push-token');
      expect(capturedBody?['userId'], 'user-99');
      expect(capturedBody?['deviceId'], 'dev-99');
    });

    test('registerToken stores token in SharedPreferences', () async {
      final client = MockClient(
        (_) async => http.Response('{"success":true}', 200),
      );

      final service = PushTokenRegistrationService.forTesting(httpClient: client);
      await service.registerToken(
        pushToken: 'stored-token',
        userId: 'user-1',
        deviceId: 'dev-1',
        authToken: 'tok',
      );

      final stored = await service.getRegisteredToken('user-1');
      expect(stored?.token, 'stored-token');
    });

    test('unregisterToken POSTs to unregister endpoint and clears local token', () async {
      // Pre-store a token
      SharedPreferences.setMockInitialValues({
        'push_token_user-1': jsonEncode({
          'token': 'old-token',
          'userId': 'user-1',
          'deviceId': 'dev-1',
          'platform': 'android',
          'updatedAt': '2024-01-01T00:00:00.000Z',
          'isActive': true,
        })
      });

      String? capturedUrl;
      final client = MockClient((request) async {
        capturedUrl = request.url.toString();
        return http.Response('{"success":true}', 200);
      });

      final service = PushTokenRegistrationService.forTesting(httpClient: client);
      await service.unregisterToken(
        userId: 'user-1',
        deviceId: 'dev-1',
        authToken: 'tok',
      );

      expect(capturedUrl, contains('/notifications/unregister-token'));
      final stored = await service.getRegisteredToken('user-1');
      expect(stored, isNull);
    });

    test('registerToken returns true even on network failure (offline resilience)', () async {
      final client = MockClient((_) async => throw Exception('network error'));

      final service = PushTokenRegistrationService.forTesting(httpClient: client);
      final result = await service.registerToken(
        pushToken: 'tok',
        userId: 'u1',
        deviceId: 'd1',
        authToken: 'bearer',
      );

      // Should succeed silently
      expect(result, isTrue);
    });

    test('registerToken rejects empty userId', () {
      final client = MockClient((_) async => http.Response('ok', 200));
      final service = PushTokenRegistrationService.forTesting(httpClient: client);

      expect(
        () => service.registerToken(pushToken: 'tok', userId: '', deviceId: 'dev'),
        throwsException,
      );
    });

    test('registerToken rejects empty deviceId', () {
      final client = MockClient((_) async => http.Response('ok', 200));
      final service = PushTokenRegistrationService.forTesting(httpClient: client);

      expect(
        () => service.registerToken(pushToken: 'tok', userId: 'user', deviceId: ''),
        throwsException,
      );
    });

    test('registerToken rejects empty pushToken', () {
      final client = MockClient((_) async => http.Response('ok', 200));
      final service = PushTokenRegistrationService.forTesting(httpClient: client);

      expect(
        () => service.registerToken(pushToken: '', userId: 'user', deviceId: 'dev'),
        throwsException,
      );
    });
  });
}
