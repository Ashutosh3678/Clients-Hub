/// Phase 4M — User-Consented Message Report Reasons.
enum ReportReason {
  spam('Spam or Scam', 'Commercial spam, phishing, financial fraud or deceptive content'),
  harassment('Harassment or Bullying', 'Targeted harassment, threats, hateful conduct or intimidation'),
  abuse('Abusive or Violent Content', 'Glorification of violence, dangerous organizations or illegal activities'),
  inappropriate('Inappropriate or Explicit Content', 'Sexually explicit material, unsolicited media or adult content'),
  other('Other Violation', 'Other safety or terms of service violation');

  const ReportReason(this.displayName, this.description);

  final String displayName;
  final String description;
}

/// Phase 4M — Reported Message Submission Payload.
///
/// Encapsulates user-consented disclosure of a single abusive message to the moderation backend.
///
/// Privacy Invariants:
/// - Only the single message explicitly selected and confirmed by the user is decrypted/included.
/// - Surrounding messages are NEVER automatically included, monitored or decrypted.
/// - The submission payload is transmitted over authenticated TLS directly to the moderation endpoint.
class ReportedMessagePayload {
  const ReportedMessagePayload({
    required this.reportId,
    required this.conversationId,
    required this.messageId,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.reporterUserId,
    required this.reason,
    required this.messageTimestamp,
    required this.reportedAt,
    required this.userConsentGranted,
    this.messageBody,
    this.additionalComments,
    this.hasAttachment = false,
    this.attachmentUrl,
    this.hasLocation = false,
    this.locationPreview,
    this.isGroup = false,
    this.groupId,
  });

  /// Client-generated unique report identifier for idempotency and tracking.
  final String reportId;

  /// Conversation identifier (1:1 conversation or group ID).
  final String conversationId;

  /// Unique message ID (localId or serverMessageId/clientMessageId).
  final String messageId;

  /// The alleged abusive sender's user ID.
  final String senderUserId;

  /// The alleged abusive sender's device ID.
  final String senderDeviceId;

  /// The user submitting the report.
  final String reporterUserId;

  /// User-selected violation reason.
  final ReportReason reason;

  /// Original creation/receipt timestamp of the reported message.
  final DateTime messageTimestamp;

  /// Timestamp when the user consented and confirmed the report.
  final DateTime reportedAt;

  /// Explicit flag confirming user understood that E2EE confidentiality is
  /// voluntarily waived for this specific submitted message.
  final bool userConsentGranted;

  /// Plaintext content of the reported message disclosed by the user.
  final String? messageBody;

  /// Optional explanation provided by the reporting user.
  final String? additionalComments;

  /// Whether the reported message has an attachment.
  final bool hasAttachment;

  /// Blind storage URL of the attachment ciphertext (if present).
  /// Note: Plaintext decryption key is NOT disclosed unless needed for illegal media verification.
  final String? attachmentUrl;

  /// Whether the reported message has shared coordinates.
  final bool hasLocation;

  /// Formatted coordinates preview if location was shared.
  final String? locationPreview;

  /// Whether the reported message originated from a group chat.
  final bool isGroup;

  /// Group identifier if [isGroup] is true.
  final String? groupId;

  Map<String, dynamic> toJson() => {
        'reportId': reportId,
        'conversationId': conversationId,
        'messageId': messageId,
        'senderUserId': senderUserId,
        'senderDeviceId': senderDeviceId,
        'reporterUserId': reporterUserId,
        'reason': reason.name,
        'messageTimestamp': messageTimestamp.toUtc().toIso8601String(),
        'reportedAt': reportedAt.toUtc().toIso8601String(),
        'userConsentGranted': userConsentGranted,
        if (messageBody != null) 'messageBody': messageBody,
        if (additionalComments != null && additionalComments!.isNotEmpty)
          'additionalComments': additionalComments,
        'hasAttachment': hasAttachment,
        if (attachmentUrl != null) 'attachmentUrl': attachmentUrl,
        'hasLocation': hasLocation,
        if (locationPreview != null) 'locationPreview': locationPreview,
        'isGroup': isGroup,
        if (groupId != null) 'groupId': groupId,
      };

  factory ReportedMessagePayload.fromJson(Map<String, dynamic> json) {
    return ReportedMessagePayload(
      reportId: json['reportId'] as String? ?? '',
      conversationId: json['conversationId'] as String? ?? '',
      messageId: json['messageId'] as String? ?? '',
      senderUserId: json['senderUserId'] as String? ?? '',
      senderDeviceId: json['senderDeviceId'] as String? ?? '',
      reporterUserId: json['reporterUserId'] as String? ?? '',
      reason: ReportReason.values.firstWhere(
        (r) => r.name == (json['reason'] as String? ?? 'other'),
        orElse: () => ReportReason.other,
      ),
      messageTimestamp: json['messageTimestamp'] != null
          ? DateTime.parse(json['messageTimestamp'] as String).toUtc()
          : DateTime.now().toUtc(),
      reportedAt: json['reportedAt'] != null
          ? DateTime.parse(json['reportedAt'] as String).toUtc()
          : DateTime.now().toUtc(),
      userConsentGranted: json['userConsentGranted'] as bool? ?? false,
      messageBody: json['messageBody'] as String?,
      additionalComments: json['additionalComments'] as String?,
      hasAttachment: json['hasAttachment'] as bool? ?? false,
      attachmentUrl: json['attachmentUrl'] as String?,
      hasLocation: json['hasLocation'] as bool? ?? false,
      locationPreview: json['locationPreview'] as String?,
      isGroup: json['isGroup'] as bool? ?? false,
      groupId: json['groupId'] as String?,
    );
  }
}
