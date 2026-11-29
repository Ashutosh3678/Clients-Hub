// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lumen_studio/app/models/reported_message_payload.dart';
import 'package:lumen_studio/app/services/message_reporting_service.dart';

void main() {
  group('ReportedMessagePayload Model', () {
    test('toJson and fromJson serialize and restore all properties faithfully', () {
      final now = DateTime.utc(2026, 8, 20, 12, 0);
      final payload = ReportedMessagePayload(
        reportId: 'rep_123',
        conversationId: 'conv_abc',
        messageId: 'msg_999',
        senderUserId: 'bad_actor',
        senderDeviceId: 'actor_dev_1',
        reporterUserId: 'victim_user',
        reason: ReportReason.harassment,
        messageTimestamp: now.subtract(const Duration(minutes: 5)),
        reportedAt: now,
        userConsentGranted: true,
        messageBody: 'Inappropriate harassment message text',
        additionalComments: 'This user keeps sending unsolicited threats',
        hasAttachment: true,
        attachmentUrl: 'https://cdn.example.com/enc_bad.bin',
        hasLocation: true,
        locationPreview: '37.7749° N, 122.4194° W',
        isGroup: true,
        groupId: 'grp_secret_room',
      );

      final json = payload.toJson();
      final restored = ReportedMessagePayload.fromJson(json);

      expect(restored.reportId, equals('rep_123'));
      expect(restored.conversationId, equals('conv_abc'));
      expect(restored.messageId, equals('msg_999'));
      expect(restored.senderUserId, equals('bad_actor'));
      expect(restored.senderDeviceId, equals('actor_dev_1'));
      expect(restored.reporterUserId, equals('victim_user'));
      expect(restored.reason, equals(ReportReason.harassment));
      expect(restored.reason.displayName, equals('Harassment or Bullying'));
      expect(restored.userConsentGranted, isTrue);
      expect(restored.messageBody, equals('Inappropriate harassment message text'));
      expect(restored.additionalComments, equals('This user keeps sending unsolicited threats'));
      expect(restored.hasAttachment, isTrue);
      expect(restored.attachmentUrl, equals('https://cdn.example.com/enc_bad.bin'));
      expect(restored.hasLocation, isTrue);
      expect(restored.locationPreview, equals('37.7749° N, 122.4194° W'));
      expect(restored.isGroup, isTrue);
      expect(restored.groupId, equals('grp_secret_room'));
    });

    test('report reasons cover standard moderation categories', () {
      expect(ReportReason.values.length, equals(5));
      expect(ReportReason.spam.displayName, contains('Spam'));
      expect(ReportReason.harassment.displayName, contains('Harassment'));
      expect(ReportReason.abuse.displayName, contains('Abusive'));
      expect(ReportReason.inappropriate.displayName, contains('Inappropriate'));
      expect(ReportReason.other.displayName, contains('Other'));
    });
  });

  group('MessageReportingService', () {
    late MessageReportingService service;

    ReportedMessagePayload createTestPayload({
      bool userConsentGranted = true,
      String messageId = 'msg_1',
      String senderUserId = 'spammer_1',
    }) {
      return ReportedMessagePayload(
        reportId: 'rep_test_${DateTime.now().microsecondsSinceEpoch}',
        conversationId: 'conv_test_1',
        messageId: messageId,
        senderUserId: senderUserId,
        senderDeviceId: 'dev_1',
        reporterUserId: 'alice',
        reason: ReportReason.spam,
        messageTimestamp: DateTime.now().toUtc(),
        reportedAt: DateTime.now().toUtc(),
        userConsentGranted: userConsentGranted,
        messageBody: 'Buy cheap crypto now!',
      );
    }

    test('successfully submits report with user consent and authentication', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, endsWith('/chat/reports/submit'));
        expect(request.headers['Authorization'], equals('Bearer secret_jwt_token'));
        expect(request.headers['Content-Type'], contains('application/json'));

        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['userConsentGranted'], isTrue);
        expect(body['messageBody'], equals('Buy cheap crypto now!'));
        expect(body['reason'], equals('spam'));

        return http.Response(
          jsonEncode({'success': true, 'reportId': body['reportId']}),
          201,
          headers: {'content-type': 'application/json'},
        );
      });

      service = MessageReportingService(httpClient: mockClient);
      service.resetRateLimiter();

      final report = createTestPayload();
      final success = await service.submitReport(
        report: report,
        authToken: 'secret_jwt_token',
      );

      expect(success, isTrue);
    });

    test('strictly rejects submission if userConsentGranted is false', () async {
      service = MessageReportingService();
      service.resetRateLimiter();

      final unconsentedReport = createTestPayload(userConsentGranted: false);

      expect(
        () => service.submitReport(report: unconsentedReport, authToken: 'tok'),
        throwsA(
          isA<MessageReportException>().having(
            (e) => e.message,
            'message',
            contains('Explicit user consent is required'),
          ),
        ),
      );
    });

    test('strictly rejects submission if messageId or senderUserId is missing', () async {
      service = MessageReportingService();
      service.resetRateLimiter();

      final invalidReport = createTestPayload(messageId: '');

      expect(
        () => service.submitReport(report: invalidReport, authToken: 'tok'),
        throwsA(
          isA<MessageReportException>().having(
            (e) => e.message,
            'message',
            contains('missing messageId or senderUserId'),
          ),
        ),
      );
    });

    test('enforces client-side rate limiting on rapid repeated submissions', () async {
      final mockClient = MockClient((request) async {
        return http.Response(jsonEncode({'success': true}), 200);
      });

      service = MessageReportingService(httpClient: mockClient);
      service.resetRateLimiter();

      // Submit up to the rate limit (5 allowed)
      for (int i = 0; i < 5; i++) {
        final res = await service.submitReport(
          report: createTestPayload(),
          authToken: 'tok',
        );
        expect(res, isTrue);
      }

      // 6th report within 60s window must throw ReportRateLimitException
      expect(
        () => service.submitReport(report: createTestPayload(), authToken: 'tok'),
        throwsA(isA<ReportRateLimitException>()),
      );
    });

    test('handles server-side 429 rate limit response gracefully', () async {
      final mockClient = MockClient((request) async {
        return http.Response(jsonEncode({'error': 'Rate limit exceeded'}), 429);
      });

      service = MessageReportingService(httpClient: mockClient);
      service.resetRateLimiter();

      expect(
        () => service.submitReport(report: createTestPayload(), authToken: 'tok'),
        throwsA(isA<ReportRateLimitException>()),
      );
    });

    test('handles backend error responses gracefully', () async {
      final mockClient = MockClient((request) async {
        return http.Response(jsonEncode({'error': 'Internal server error'}), 500);
      });

      service = MessageReportingService(httpClient: mockClient);
      service.resetRateLimiter();

      expect(
        () => service.submitReport(report: createTestPayload(), authToken: 'tok'),
        throwsA(isA<MessageReportException>()),
      );
    });
  });
}
