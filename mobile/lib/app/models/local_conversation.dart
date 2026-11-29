// ignore_for_file: depend_on_referenced_packages

/// Phase 4F — Local Encrypted Message Storage.
///
/// Represents a locally-persisted conversation record for E2EE chat.
///
/// Security invariants:
/// - [lastMessagePreview] MUST be a ciphertext blob or omitted entirely;
///   it MUST NOT contain any decrypted plaintext message body.
/// - Participant/device context is scoped to the authenticated user tuple
///   ([currentUserId], [currentDeviceId]).
class LocalConversation {
  const LocalConversation({
    required this.conversationId,
    required this.currentUserId,
    required this.currentDeviceId,
    required this.remoteUserId,
    required this.remoteDeviceId,
    required this.createdAt,
    required this.updatedAt,
    this.lastMessagePreview,
    this.lastMessageAt,
    this.isGroup = false,
    this.groupName,
    this.remoteUsername,
  });

  /// Stable server-assigned or client-derived conversation identifier.
  final String conversationId;

  /// Authenticated local user and device — scope boundary for this record.
  final String currentUserId;
  final String currentDeviceId;

  /// Remote participant identity (or groupId for groups).
  final String remoteUserId;
  final String remoteDeviceId;

  /// Human-friendly display name or username for the remote peer, if known.
  final String? remoteUsername;

  /// Whether this conversation is a multi-user group chat.
  final bool isGroup;

  /// Display name for the group (if [isGroup] is true).
  final String? groupName;

  /// Encrypted last-message preview blob.
  /// Never contains plaintext. May be null if no message has been stored yet.
  final String? lastMessagePreview;

  /// Timestamp of the last message, used for conversation ordering.
  final DateTime? lastMessageAt;

  /// When this conversation record was first created locally.
  final DateTime createdAt;

  /// When this conversation record was last updated.
  final DateTime updatedAt;

  LocalConversation copyWith({
    String? remoteDeviceId,
    String? lastMessagePreview,
    DateTime? lastMessageAt,
    DateTime? updatedAt,
    bool? isGroup,
    String? groupName,
    String? remoteUsername,
  }) {
    return LocalConversation(
      conversationId: conversationId,
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId ?? this.remoteDeviceId,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastMessagePreview: lastMessagePreview ?? this.lastMessagePreview,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      isGroup: isGroup ?? this.isGroup,
      groupName: groupName ?? this.groupName,
      remoteUsername: remoteUsername ?? this.remoteUsername,
    );
  }

  Map<String, dynamic> toJson() => {
        'conversationId': conversationId,
        'currentUserId': currentUserId,
        'currentDeviceId': currentDeviceId,
        'remoteUserId': remoteUserId,
        'remoteDeviceId': remoteDeviceId,
        'remoteUsername': remoteUsername,
        'lastMessagePreview': lastMessagePreview,
        'lastMessageAt': lastMessageAt?.toUtc().toIso8601String(),
        'isGroup': isGroup,
        'groupName': groupName,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory LocalConversation.fromJson(Map<String, dynamic> json) {
    final conversationId = json['conversationId'];
    final currentUserId = json['currentUserId'];
    final currentDeviceId = json['currentDeviceId'];
    final remoteUserId = json['remoteUserId'];
    final remoteDeviceId = json['remoteDeviceId'];
    final createdAt = json['createdAt'];
    final updatedAt = json['updatedAt'];

    if (conversationId is! String ||
        conversationId.isEmpty ||
        currentUserId is! String ||
        currentUserId.isEmpty ||
        currentDeviceId is! String ||
        currentDeviceId.isEmpty ||
        remoteUserId is! String ||
        remoteUserId.isEmpty ||
        remoteDeviceId is! String ||
        remoteDeviceId.isEmpty ||
        createdAt is! String ||
        updatedAt is! String) {
      throw const FormatException('Malformed LocalConversation JSON: missing required fields.');
    }

    return LocalConversation(
      conversationId: conversationId,
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
      isGroup: json['isGroup'] as bool? ?? false,
      groupName: json['groupName'] as String?,
      remoteUsername: json['remoteUsername'] as String?,
      lastMessagePreview: json['lastMessagePreview'] as String?,
      lastMessageAt: json['lastMessageAt'] != null
          ? DateTime.tryParse(json['lastMessageAt'] as String)?.toUtc()
          : null,
      createdAt: DateTime.parse(createdAt).toUtc(),
      updatedAt: DateTime.parse(updatedAt).toUtc(),
    );
  }
}
