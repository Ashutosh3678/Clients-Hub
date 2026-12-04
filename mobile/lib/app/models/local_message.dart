// ignore_for_file: depend_on_referenced_packages

import 'encrypted_attachment.dart';
import 'encrypted_location.dart';
import 'quoted_message_reference.dart';

/// Phase 4F — Local Encrypted Message Storage.
///
/// Direction of a locally-persisted message.
enum MessageDirection {
  /// Message was sent by the current local device.
  outgoing,

  /// Message was received from the remote participant.
  incoming,
}

/// Transport state of an outgoing message.
///
/// [pending] — persisted locally, not yet emitted over transport.
/// [sent] — emitted over socket; not yet server-acknowledged.
/// [acknowledged] — server blind relay confirmed receipt via `msg:ack`.
/// [failed] — transport failed; exact persisted ciphertext available for retry.
enum MessageTransportState {
  pending,
  sent,
  acknowledged,
  failed,
}

/// Phase 4F — Locally persisted E2EE message record.
///
/// Security invariants:
/// - [body] is held in memory during active processing, but persisted
///   strictly encrypted at rest in [FlutterSecureStorage]; it MUST NOT
///   be written to persistent plaintext storage or unencrypted shared_preferences.
/// - [ciphertextEnvelopeJson] is the serialized [OlmCiphertextEnvelope] for
///   outgoing messages; preserved in secure storage so retry does not require re-encryption.
/// - Outgoing messages MUST be persisted (with exact ciphertext) BEFORE
///   transport is attempted.
/// - Incoming messages MUST be persisted AFTER successful decryption and
///   context validation; not before.
class LocalMessage {
  const LocalMessage({
    required this.localId,
    required this.clientMessageId,
    required this.conversationId,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.recipientUserId,
    required this.recipientDeviceId,
    required this.body,
    required this.direction,
    required this.transportState,
    required this.olmMessageType,
    required this.createdAt,
    this.serverMessageId,
    this.ciphertextEnvelopeJson,
    this.sessionId,
    this.isGroup = false,
    this.groupId,
    this.epoch,
    this.attachment,
    this.location,
    this.replyTo,
    this.isEdited = false,
    this.editedAt,
    this.isDeleted = false,
    this.reactions = const {},
  });

  /// Stable local UUID/identifier for this message.
  final String localId;

  /// Deduplication key shared with the backend relay.
  final String clientMessageId;

  /// Server-assigned message ID, populated after `msg:ack`.
  final String? serverMessageId;

  /// Conversation this message belongs to.
  final String conversationId;

  /// Sender and recipient identity context.
  final String senderUserId;
  final String senderDeviceId;
  final String recipientUserId;
  final String recipientDeviceId;

  /// Whether this is a Megolm group message.
  final bool isGroup;

  /// Target group identifier (if [isGroup] is true).
  final String? groupId;

  /// Group epoch version (if [isGroup] is true).
  final int? epoch;

  /// Optional encrypted media / file attachment metadata (Phase 4K).
  final EncryptedAttachment? attachment;

  /// Optional encrypted location metadata (Phase 4L).
  final EncryptedLocation? location;

  /// Optional quoted reference for message replies (Phase 4O).
  final QuotedMessageReference? replyTo;

  /// Whether this text message has been edited (Phase 4O).
  final bool isEdited;

  /// Timestamp of the latest edit (if [isEdited] is true).
  final DateTime? editedAt;

  /// Whether this message has been deleted for everyone (Phase 4O tombstone).
  final bool isDeleted;

  /// Map of emoji reactions to list of reacting user IDs (Phase 4O).
  final Map<String, List<String>> reactions;

  /// Plaintext message body (in memory only).
  /// Persisted encrypted at rest in secure storage, NEVER in SharedPreferences.
  final String body;

  /// Serialized OlmCiphertextEnvelope JSON for outgoing messages,
  /// preserved exactly so retry does not require re-encryption.
  /// Null for incoming messages.
  final String? ciphertextEnvelopeJson;

  /// Olm message type (0 = PreKeyMessage, 1 = NormalMessage, 2 = MegolmGroupMessage).
  final int olmMessageType;

  /// Whether this is an outgoing or incoming message.
  final MessageDirection direction;

  /// Transport delivery state (relevant for outgoing messages).
  final MessageTransportState transportState;

  /// Olm session identifier bound to this message.
  final String? sessionId;

  /// When this message was created (or received) locally.
  final DateTime createdAt;

  LocalMessage copyWith({
    String? serverMessageId,
    String? recipientDeviceId,
    int? olmMessageType,
    String? sessionId,
    MessageTransportState? transportState,
    String? body,
    String? ciphertextEnvelopeJson,
    bool? isGroup,
    String? groupId,
    int? epoch,
    EncryptedAttachment? attachment,
    EncryptedLocation? location,
    QuotedMessageReference? replyTo,
    bool? isEdited,
    DateTime? editedAt,
    bool? isDeleted,
    Map<String, List<String>>? reactions,
  }) {
    return LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      serverMessageId: serverMessageId ?? this.serverMessageId,
      conversationId: conversationId,
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId ?? this.recipientDeviceId,
      body: body ?? this.body,
      ciphertextEnvelopeJson: ciphertextEnvelopeJson ?? this.ciphertextEnvelopeJson,
      olmMessageType: olmMessageType ?? this.olmMessageType,
      direction: direction,
      transportState: transportState ?? this.transportState,
      sessionId: sessionId ?? this.sessionId,
      createdAt: createdAt,
      isGroup: isGroup ?? this.isGroup,
      groupId: groupId ?? this.groupId,
      epoch: epoch ?? this.epoch,
      attachment: attachment ?? this.attachment,
      location: location ?? this.location,
      replyTo: replyTo ?? this.replyTo,
      isEdited: isEdited ?? this.isEdited,
      editedAt: editedAt ?? this.editedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      reactions: reactions ?? this.reactions,
    );
  }

  /// Serializes non-sensitive metadata for [SharedPreferences].
  /// Plaintext [body] and [ciphertextEnvelopeJson] are strictly EXCLUDED.
  Map<String, dynamic> toMetaJson() => {
        'localId': localId,
        'clientMessageId': clientMessageId,
        'serverMessageId': serverMessageId,
        'conversationId': conversationId,
        'senderUserId': senderUserId,
        'senderDeviceId': senderDeviceId,
        'recipientUserId': recipientUserId,
        'recipientDeviceId': recipientDeviceId,
        'olmMessageType': olmMessageType,
        'direction': direction.name,
        'transportState': transportState.name,
        'sessionId': sessionId,
        'isGroup': isGroup,
        'groupId': groupId,
        'epoch': epoch,
        'createdAt': createdAt.toUtc().toIso8601String(),
        if (attachment != null) 'attachment': attachment!.toJson(),
        if (location != null) 'location': location!.toJson(),
        if (replyTo != null) 'replyTo': replyTo!.toJson(),
        'isEdited': isEdited,
        if (editedAt != null) 'editedAt': editedAt!.toUtc().toIso8601String(),
        'isDeleted': isDeleted,
        if (reactions.isNotEmpty) 'reactions': reactions,
      };

  factory LocalMessage.fromMetaJson(
    Map<String, dynamic> json, {
    required String body,
    String? ciphertextEnvelopeJson,
  }) {
    final localId = json['localId'];
    final clientMessageId = json['clientMessageId'];
    final conversationId = json['conversationId'];
    final senderUserId = json['senderUserId'];
    final senderDeviceId = json['senderDeviceId'];
    final recipientUserId = json['recipientUserId'];
    final recipientDeviceId = json['recipientDeviceId'];
    final olmMessageType = json['olmMessageType'];
    final directionStr = json['direction'];
    final transportStateStr = json['transportState'];
    final createdAt = json['createdAt'];

    if (localId is! String ||
        localId.isEmpty ||
        clientMessageId is! String ||
        clientMessageId.isEmpty ||
        conversationId is! String ||
        conversationId.isEmpty ||
        senderUserId is! String ||
        senderUserId.isEmpty ||
        senderDeviceId is! String ||
        senderDeviceId.isEmpty ||
        recipientUserId is! String ||
        recipientUserId.isEmpty ||
        recipientDeviceId is! String ||
        recipientDeviceId.isEmpty ||
        olmMessageType is! int ||
        directionStr is! String ||
        transportStateStr is! String ||
        createdAt is! String) {
      throw const FormatException('Malformed LocalMessage metadata JSON: missing required fields.');
    }

    return LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      serverMessageId: json['serverMessageId'] as String?,
      conversationId: conversationId,
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      body: body,
      ciphertextEnvelopeJson: ciphertextEnvelopeJson,
      olmMessageType: olmMessageType,
      direction: directionStr == 'outgoing'
          ? MessageDirection.outgoing
          : MessageDirection.incoming,
      transportState: MessageTransportState.values.firstWhere(
        (e) => e.name == transportStateStr,
        orElse: () => MessageTransportState.pending,
      ),
      sessionId: json['sessionId'] as String?,
      isGroup: json['isGroup'] as bool? ?? false,
      groupId: json['groupId'] as String?,
      epoch: json['epoch'] as int?,
      attachment: json['attachment'] != null
          ? EncryptedAttachment.fromJson(
              json['attachment'] as Map<String, dynamic>)
          : null,
      location: json['location'] != null
          ? EncryptedLocation.fromJson(
              json['location'] as Map<String, dynamic>)
          : null,
      replyTo: json['replyTo'] != null
          ? QuotedMessageReference.fromJson(
              json['replyTo'] as Map<String, dynamic>)
          : null,
      isEdited: json['isEdited'] as bool? ?? false,
      editedAt: json['editedAt'] != null
          ? DateTime.tryParse(json['editedAt'] as String)?.toUtc()
          : null,
      isDeleted: json['isDeleted'] as bool? ?? false,
      reactions: json['reactions'] != null
          ? (json['reactions'] as Map).map(
              (k, v) => MapEntry(
                k.toString(),
                (v as List).map((e) => e.toString()).toList(),
              ),
            )
          : const {},
      createdAt: DateTime.parse(createdAt).toUtc(),
    );
  }
}
