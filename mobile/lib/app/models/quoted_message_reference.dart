/// Phase 4O — Quoted Message Reference for E2EE Replies.
///
/// Security Invariants:
/// - Quoted references are encrypted inside the Olm/Megolm payload.
/// - Never transmitted in plaintext to relay servers or notification channels.
class QuotedMessageReference {
  const QuotedMessageReference({
    required this.messageId,
    required this.senderUserId,
    required this.snippet,
    this.attachmentType,
  });

  /// The clientMessageId or localId of the message being replied to.
  final String messageId;

  /// User ID of the sender of the quoted message.
  final String senderUserId;

  /// Sanitized plaintext snippet of the quoted text (up to 120 chars).
  final String snippet;

  /// Optional attachment type descriptor (e.g. 'image', 'video', 'document', 'location').
  final String? attachmentType;

  Map<String, dynamic> toJson() => {
        'messageId': messageId,
        'senderUserId': senderUserId,
        'snippet': snippet,
        if (attachmentType != null) 'attachmentType': attachmentType,
      };

  factory QuotedMessageReference.fromJson(Map<String, dynamic> json) {
    return QuotedMessageReference(
      messageId: json['messageId'] as String? ?? '',
      senderUserId: json['senderUserId'] as String? ?? '',
      snippet: json['snippet'] as String? ?? '',
      attachmentType: json['attachmentType'] as String?,
    );
  }
}
