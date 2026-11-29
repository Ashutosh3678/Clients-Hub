import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/reported_message_payload.dart';
import 'api_config.dart';

/// Exception thrown when report submission fails or is rejected.
class MessageReportException implements Exception {
  const MessageReportException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Rate limit exception when user submits too many reports in a short window.
class ReportRateLimitException extends MessageReportException {
  const ReportRateLimitException(super.message, {super.statusCode});
}

/// Phase 4M — Message Reporting Service.
///
/// Responsibilities:
/// - Validates user consent, payload structure, and rate-limiting.
/// - Dispatches user-disclosed message report to the moderation backend via authenticated TLS.
/// - Protects user privacy: only the single user-consented message is ever transmitted.
class MessageReportingService {
  MessageReportingService({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  static final MessageReportingService instance = MessageReportingService();

  final http.Client _httpClient;

  /// In-memory rate limiting tracker (max 5 reports per 60 seconds per client).
  final List<DateTime> _recentSubmissions = [];
  static const int _maxReportsPerWindow = 5;
  static const Duration _windowDuration = Duration(minutes: 1);

  /// Validates and submits a user-consented message report.
  Future<bool> submitReport({
    required ReportedMessagePayload report,
    required String authToken,
  }) async {
    // 1. Mandatory consent check
    if (!report.userConsentGranted) {
      throw const MessageReportException('Explicit user consent is required to report an E2EE message.');
    }

    if (report.messageId.isEmpty || report.senderUserId.isEmpty) {
      throw const MessageReportException('Incomplete report: missing messageId or senderUserId.');
    }

    // 2. Client-side rate limiting check
    _cleanStaleRateLimitRecords();
    if (_recentSubmissions.length >= _maxReportsPerWindow) {
      throw const ReportRateLimitException(
        'Too many reports submitted. Please wait a moment before reporting another message.',
        statusCode: 429,
      );
    }

    // 3. Dispatch to moderation backend
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/reports/submit');

    try {
      final response = await _httpClient.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          if (authToken.isNotEmpty) 'Authorization': 'Bearer $authToken',
        },
        body: jsonEncode(report.toJson()),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        _recentSubmissions.add(DateTime.now());
        return true;
      } else if (response.statusCode == 429) {
        throw const ReportRateLimitException(
          'Rate limit exceeded on moderation server. Please try again later.',
          statusCode: 429,
        );
      } else {
        throw MessageReportException(
          'Server rejected report submission: ${response.statusCode}',
          statusCode: response.statusCode,
        );
      }
    } on MessageReportException {
      rethrow;
    } catch (e) {
      debugPrint('[MessageReportingService] Network error during report: $e');
      throw MessageReportException('Network error during report submission: $e');
    }
  }

  void _cleanStaleRateLimitRecords() {
    final now = DateTime.now();
    _recentSubmissions.removeWhere(
      (timestamp) => now.difference(timestamp) > _windowDuration,
    );
  }

  @visibleForTesting
  void resetRateLimiter() {
    _recentSubmissions.clear();
  }
}
