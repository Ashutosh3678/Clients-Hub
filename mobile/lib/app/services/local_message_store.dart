// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/encrypted_attachment.dart';
import '../models/encrypted_location.dart';
import '../models/group_chat.dart';
import '../models/local_conversation.dart';
import '../models/local_message.dart';
import '../models/quoted_message_reference.dart';
import 'olm_message_crypto_service.dart';

/// Abstract adapter interface for encrypted key-value storage at rest.
/// Implemented by [DefaultSecureStorageAdapter] in production,
/// and by in-memory mock adapters during tests.
abstract class SecureStorageAdapter {
  Future<void> write({required String key, required String value});
  Future<String?> read({required String key});
  Future<void> delete({required String key});
  Future<void> deleteAll();
}

/// Default production adapter using [FlutterSecureStorage].
class DefaultSecureStorageAdapter implements SecureStorageAdapter {
  DefaultSecureStorageAdapter([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(resetOnError: true),
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<void> write({required String key, required String value}) =>
      _storage.write(key: key, value: value);

  @override
  Future<String?> read({required String key}) => _storage.read(key: key);

  @override
  Future<void> delete({required String key}) => _storage.delete(key: key);

  @override
  Future<void> deleteAll() => _storage.deleteAll();
}

/// Phase 4F — Local Encrypted Message Store.
///
/// Responsibilities:
/// - Provides reliable, user/device-scoped local persistence for E2EE conversations and messages.
/// - Strict encryption at rest: plaintext message bodies and outgoing ciphertext envelopes
///   are stored ONLY in [SecureStorageAdapter] ([FlutterSecureStorage]).
/// - [SharedPreferences] is used solely for non-sensitive indices and metadata
///   (conversation ordering, message IDs, transport state).
/// - Enforces message deduplication by `clientMessageId`.
/// - Supports outgoing persistence BEFORE transport attempt.
/// - Supports incoming persistence AFTER successful decryption.
/// - Enables exact-envelope retry without unsafe ratchet re-encryption.
/// - Wipes user-scoped storage upon logout / account switch.
class LocalMessageStore {
  LocalMessageStore({
    SecureStorageAdapter? secureStorage,
    SharedPreferences? prefs,
  })  : _secure = secureStorage ?? DefaultSecureStorageAdapter() {
    _prefs = prefs;
  }

  final SecureStorageAdapter _secure;
  SharedPreferences? _prefs;

  Future<SharedPreferences> _getPrefs() async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  // ── Key Helpers ────────────────────────────────────────────────────────────

  String _secBodyKey(String userId, String localId) =>
      'sec_msg_body_${userId.length}:$userId|${localId.length}:$localId';

  String _secEnvKey(String userId, String localId) =>
      'sec_msg_env_${userId.length}:$userId|${localId.length}:$localId';

  String _prefConvIndexKey(String userId) =>
      'conv_index_${userId.length}:$userId';

  String _prefConvKey(String userId, String convId) =>
      'conv_meta_${userId.length}:$userId|${convId.length}:$convId';

  String _prefMsgIndexKey(String userId, String convId) =>
      'msg_index_${userId.length}:$userId|${convId.length}:$convId';

  String _prefMsgMetaKey(String userId, String localId) =>
      'msg_meta_${userId.length}:$userId|${localId.length}:$localId';

  String _prefDedupKey(String userId, String clientMessageId) =>
      'msg_dedup_${userId.length}:$userId|${clientMessageId.length}:$clientMessageId';

  String _prefTrackedKeysKey(String userId) =>
      'msg_keys_tracked_${userId.length}:$userId';

  String _prefClearedAtKey(String userId, String convId) =>
      'conv_cleared_at_${userId.length}:$userId|${convId.length}:$convId';

  String _generateLocalId(String clientMessageId) {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final rand = Random().nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
    final prefix = clientMessageId.length > 8 ? clientMessageId.substring(0, 8) : clientMessageId;
    return 'loc_${timestamp}_${prefix}_$rand';
  }

  Future<void> _trackKey(String userId, String key) async {
    final prefs = await _getPrefs();
    final trackedKey = _prefTrackedKeysKey(userId);
    final list = prefs.getStringList(trackedKey) ?? [];
    if (!list.contains(key)) {
      list.add(key);
      await prefs.setStringList(trackedKey, list);
    }
  }

  // ── Outbound Message Persistence ───────────────────────────────────────────

  /// Persists an outgoing message BEFORE sending it over the transport.
  ///
  /// Stores:
  /// - Plaintext [plaintext] in secure storage (encrypted at rest).
  /// - Exact [envelope] JSON in secure storage for safe retry.
  /// - Non-sensitive metadata in SharedPreferences with status [pending].
  /// - Index and conversation updates.
  Future<LocalMessage> persistOutgoingBeforeTransport({
    required String currentUserId,
    required String currentDeviceId,
    required String recipientUserId,
    required String recipientDeviceId,
    required String conversationId,
    required String clientMessageId,
    required String plaintext,
    required OlmCiphertextEnvelope envelope,
    required int olmMessageType,
    String? sessionId,
    DateTime? timestamp,
    EncryptedAttachment? attachment,
    EncryptedLocation? location,
    QuotedMessageReference? replyTo,
  }) async {
    if (currentUserId.isEmpty ||
        currentDeviceId.isEmpty ||
        recipientUserId.isEmpty ||
        recipientDeviceId.isEmpty ||
        conversationId.isEmpty ||
        clientMessageId.isEmpty ||
        plaintext.isEmpty) {
      throw ArgumentError('Required fields for outgoing message persistence cannot be empty.');
    }

    // Auto-parse structured JSON reply, attachment, or location payload if present
    EncryptedAttachment? resolvedAttachment = attachment;
    EncryptedLocation? resolvedLocation = location;
    QuotedMessageReference? resolvedReplyTo = replyTo;
    String resolvedBody = plaintext;
    var isControlMessage = false;
    try {
      final trimmed = plaintext.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final parsed = jsonDecode(trimmed) as Map<String, dynamic>;
        final type = parsed['type'] as String?;
        if (type == 'edit' || type == 'delete' || type == 'reaction') {
          isControlMessage = true;
        }
        if (parsed['replyTo'] is Map<String, dynamic>) {
          resolvedReplyTo = QuotedMessageReference.fromJson(
            parsed['replyTo'] as Map<String, dynamic>,
          );
        }
        if (parsed['attachment'] is Map<String, dynamic>) {
          resolvedAttachment = EncryptedAttachment.fromJson(
            parsed['attachment'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        } else if (parsed['location'] is Map<String, dynamic>) {
          resolvedLocation = EncryptedLocation.fromJson(
            parsed['location'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        } else if (parsed['body'] is String) {
          resolvedBody = parsed['body'] as String;
        }
      }
    } catch (_) {}

    final prefs = await _getPrefs();
    final existingLocalId = prefs.getString(_prefDedupKey(currentUserId, clientMessageId));
    if (existingLocalId != null) {
      final existing = await getMessageByLocalId(
        userId: currentUserId,
        localId: existingLocalId,
        loadBody: false,
      );
      if (existing != null) {
        await _secure.write(
          key: _secBodyKey(currentUserId, existingLocalId),
          value: resolvedBody,
        );
        final envJson = jsonEncode(envelope.toJson());
        await _secure.write(
          key: _secEnvKey(currentUserId, existingLocalId),
          value: envJson,
        );
        final metaKey = _prefMsgMetaKey(currentUserId, existingLocalId);
        final rawMeta = prefs.getString(metaKey);
        if (rawMeta != null) {
          final meta = jsonDecode(rawMeta) as Map<String, dynamic>;
          meta['transportState'] = MessageTransportState.pending.name;
          meta['recipientDeviceId'] = recipientDeviceId;
          meta['olmMessageType'] = olmMessageType;
          if (sessionId != null) meta['sessionId'] = sessionId;
          await prefs.setString(metaKey, jsonEncode(meta));
        }
        return existing.copyWith(
          body: resolvedBody,
          ciphertextEnvelopeJson: envJson,
          transportState: MessageTransportState.pending,
          recipientDeviceId: recipientDeviceId,
          olmMessageType: olmMessageType,
          sessionId: sessionId ?? existing.sessionId,
        );
      }
    }

    final localId = _generateLocalId(clientMessageId);
    final now = timestamp ?? DateTime.now().toUtc();

    final message = LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      conversationId: conversationId,
      senderUserId: currentUserId,
      senderDeviceId: currentDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      body: resolvedBody,
      ciphertextEnvelopeJson: jsonEncode(envelope.toJson()),
      olmMessageType: olmMessageType,
      direction: MessageDirection.outgoing,
      transportState: MessageTransportState.pending,
      sessionId: sessionId,
      createdAt: now,
      attachment: resolvedAttachment,
      location: resolvedLocation,
      replyTo: resolvedReplyTo,
    );

    // 1. Store sensitive plaintext body in platform-encrypted storage
    final bodyKey = _secBodyKey(currentUserId, localId);
    await _secure.write(key: bodyKey, value: resolvedBody);
    await _trackKey(currentUserId, bodyKey);

    // 2. Store exact ciphertext envelope JSON in secure storage
    final envKey = _secEnvKey(currentUserId, localId);
    final envJson = jsonEncode(envelope.toJson());
    await _secure.write(key: envKey, value: envJson);
    await _trackKey(currentUserId, envKey);

    // 3. Store non-sensitive metadata in SharedPreferences
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    await prefs.setString(metaKey, jsonEncode(message.toMetaJson()));
    await _trackKey(currentUserId, metaKey);

    // 4. Map clientMessageId to localId for deduplication / quick lookup
    final dedupKey = _prefDedupKey(currentUserId, clientMessageId);
    await prefs.setString(dedupKey, localId);
    await _trackKey(currentUserId, dedupKey);

    // 5. Append to conversation message index (skip internal control payloads)
    if (!isControlMessage) {
      final msgIndexKey = _prefMsgIndexKey(currentUserId, conversationId);
      final msgIds = prefs.getStringList(msgIndexKey) ?? [];
      if (!msgIds.contains(localId)) {
        msgIds.add(localId);
        await prefs.setStringList(msgIndexKey, msgIds);
        await _trackKey(currentUserId, msgIndexKey);
      }
    }

    // 6. Update or create LocalConversation record
    await _upsertConversation(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: recipientDeviceId,
      conversationId: conversationId,
      lastMessageAt: now,
    );

    return message;
  }

  /// Updates an outgoing message's state to [MessageTransportState.sent].
  Future<void> markMessageSent({
    required String currentUserId,
    required String localId,
  }) async {
    await _updateTransportState(
      currentUserId: currentUserId,
      localId: localId,
      newState: MessageTransportState.sent,
    );
  }

  /// Updates an outgoing message's state to [MessageTransportState.acknowledged]
  /// and binds the backend [serverMessageId].
  Future<void> markMessageAcknowledged({
    required String currentUserId,
    required String localId,
    required String serverMessageId,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return;

    final metaMap = jsonDecode(rawMeta) as Map<String, dynamic>;
    metaMap['transportState'] = MessageTransportState.acknowledged.name;
    metaMap['serverMessageId'] = serverMessageId;
    await prefs.setString(metaKey, jsonEncode(metaMap));
  }

  /// Updates an outgoing message's state to [MessageTransportState.failed].
  Future<void> markMessageFailed({
    required String currentUserId,
    required String localId,
  }) async {
    await _updateTransportState(
      currentUserId: currentUserId,
      localId: localId,
      newState: MessageTransportState.failed,
    );
  }

  Future<void> _updateTransportState({
    required String currentUserId,
    required String localId,
    required MessageTransportState newState,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return;

    final metaMap = jsonDecode(rawMeta) as Map<String, dynamic>;
    metaMap['transportState'] = newState.name;
    await prefs.setString(metaKey, jsonEncode(metaMap));
  }

  // ── Inbound Message Persistence ────────────────────────────────────────────

  /// Persists an incoming message AFTER successful client-side decryption.
  ///
  /// Enforces:
  /// - Deduplication by `clientMessageId`.
  /// - Plaintext [plaintext] encrypted at rest via [SecureStorageAdapter].
  /// - Metadata stored in SharedPreferences.
  /// - Conversation and index updates.
  Future<LocalMessage> persistIncomingAfterDecryption({
    required String currentUserId,
    required String currentDeviceId,
    required String senderUserId,
    required String senderDeviceId,
    required String conversationId,
    required String clientMessageId,
    required String serverMessageId,
    required String plaintext,
    required int olmMessageType,
    String? sessionId,
    DateTime? serverReceivedAt,
    EncryptedAttachment? attachment,
    EncryptedLocation? location,
  }) async {
    if (currentUserId.isEmpty ||
        currentDeviceId.isEmpty ||
        senderUserId.isEmpty ||
        senderDeviceId.isEmpty ||
        conversationId.isEmpty ||
        clientMessageId.isEmpty ||
        plaintext.isEmpty) {
      throw ArgumentError('Required fields for incoming message persistence cannot be empty.');
    }

    // Auto-parse structured JSON reply, attachment, location, edit, delete, or reaction payload
    EncryptedAttachment? resolvedAttachment = attachment;
    EncryptedLocation? resolvedLocation = location;
    QuotedMessageReference? resolvedReplyTo;
    String resolvedBody = plaintext;
    try {
      final trimmed = plaintext.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final parsed = jsonDecode(trimmed) as Map<String, dynamic>;

        // Phase 4O: Edit propagation
        if (parsed['type'] == 'edit' && parsed['targetMessageId'] is String) {
          final targetId = parsed['targetMessageId'] as String;
          final targetMsg = await getMessageByClientMessageId(
            userId: currentUserId,
            clientMessageId: targetId,
          );
          if (targetMsg != null && targetMsg.senderUserId == senderUserId) {
            final newBody = parsed['newBody'] as String? ?? targetMsg.body;
            final editedAt = parsed['editedAt'] != null
                ? DateTime.tryParse(parsed['editedAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
                : DateTime.now().toUtc();
            await editMessageBody(
              userId: currentUserId,
              localId: targetMsg.localId,
              newBody: newBody,
              editedAt: editedAt,
            );
            final updated = await getMessageByLocalId(
              userId: currentUserId,
              localId: targetMsg.localId,
            );
            if (updated != null) return updated;
          }
        }

        // Phase 4O: Delete for everyone propagation
        if (parsed['type'] == 'delete' && parsed['targetMessageId'] is String) {
          final targetId = parsed['targetMessageId'] as String;
          final targetMsg = await getMessageByClientMessageId(
            userId: currentUserId,
            clientMessageId: targetId,
          );
          if (targetMsg != null && targetMsg.senderUserId == senderUserId) {
            final deletedAt = parsed['deletedAt'] != null
                ? DateTime.tryParse(parsed['deletedAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
                : DateTime.now().toUtc();
            await markMessageDeleted(
              userId: currentUserId,
              localId: targetMsg.localId,
              deletedAt: deletedAt,
            );
            final updated = await getMessageByLocalId(
              userId: currentUserId,
              localId: targetMsg.localId,
            );
            if (updated != null) return updated;
          }
        }

        // Phase 4O: Reaction propagation
        if (parsed['type'] == 'reaction' &&
            parsed['targetMessageId'] is String &&
            parsed['emoji'] is String) {
          final targetId = parsed['targetMessageId'] as String;
          final emoji = parsed['emoji'] as String;
          final action = parsed['action'] as String? ?? 'add';
          final targetMsg = await getMessageByClientMessageId(
            userId: currentUserId,
            clientMessageId: targetId,
          );
          if (targetMsg != null) {
            final currentReactions = Map<String, List<String>>.from(
              targetMsg.reactions.map((k, v) => MapEntry(k, List<String>.from(v))),
            );
            final userList = currentReactions[emoji] ?? <String>[];
            if (action == 'remove') {
              userList.remove(senderUserId);
              if (userList.isEmpty) {
                currentReactions.remove(emoji);
              } else {
                currentReactions[emoji] = userList;
              }
            } else {
              if (!userList.contains(senderUserId)) {
                userList.add(senderUserId);
              }
              currentReactions[emoji] = userList;
            }
            await updateMessageReactions(
              userId: currentUserId,
              localId: targetMsg.localId,
              reactions: currentReactions,
            );
            final updated = await getMessageByLocalId(
              userId: currentUserId,
              localId: targetMsg.localId,
            );
            if (updated != null) return updated;
          }
        }

        // Phase 4O: Reply reference
        if (parsed['replyTo'] is Map<String, dynamic>) {
          resolvedReplyTo = QuotedMessageReference.fromJson(
            parsed['replyTo'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        }

        if (parsed['attachment'] is Map<String, dynamic>) {
          resolvedAttachment = EncryptedAttachment.fromJson(
            parsed['attachment'] as Map<String, dynamic>,
          );
          resolvedBody = (parsed['body'] as String?)?.isNotEmpty == true
              ? parsed['body'] as String
              : resolvedAttachment.fileName;
        } else if (parsed['location'] is Map<String, dynamic>) {
          resolvedLocation = EncryptedLocation.fromJson(
            parsed['location'] as Map<String, dynamic>,
          );
          resolvedBody = (parsed['body'] as String?)?.isNotEmpty == true
              ? parsed['body'] as String
              : (resolvedLocation.label?.isNotEmpty == true
                  ? '📍 ${resolvedLocation.label}'
                  : '📍 Shared Location');
        } else if (parsed['body'] is String) {
          resolvedBody = parsed['body'] as String;
        }
      }
    } catch (_) {}

    final prefs = await _getPrefs();

    // Deduplication check: if clientMessageId already stored for this user, return existing
    final dedupKey = _prefDedupKey(currentUserId, clientMessageId);
    final existingLocalId = prefs.getString(dedupKey);
    if (existingLocalId != null) {
      final existingMsg = await getMessageByLocalId(
        userId: currentUserId,
        localId: existingLocalId,
      );
      if (existingMsg != null) {
        return existingMsg;
      }
    }

    final localId = _generateLocalId(clientMessageId);
    final now = serverReceivedAt ?? DateTime.now().toUtc();

    final message = LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      serverMessageId: serverMessageId,
      conversationId: conversationId,
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: currentUserId,
      recipientDeviceId: currentDeviceId,
      body: resolvedBody,
      ciphertextEnvelopeJson: null, // Incoming messages do not retain outbound envelope
      olmMessageType: olmMessageType,
      direction: MessageDirection.incoming,
      transportState: MessageTransportState.acknowledged,
      sessionId: sessionId,
      createdAt: now,
      attachment: resolvedAttachment,
      location: resolvedLocation,
      replyTo: resolvedReplyTo,
    );

    // 1. Store plaintext body in platform-encrypted storage
    final bodyKey = _secBodyKey(currentUserId, localId);
    await _secure.write(key: bodyKey, value: resolvedBody);
    await _trackKey(currentUserId, bodyKey);

    // 2. Store non-sensitive metadata in SharedPreferences
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    await prefs.setString(metaKey, jsonEncode(message.toMetaJson()));
    await _trackKey(currentUserId, metaKey);

    // 3. Store dedup mapping
    await prefs.setString(dedupKey, localId);
    await _trackKey(currentUserId, dedupKey);

    // 4. Append to conversation message index
    final msgIndexKey = _prefMsgIndexKey(currentUserId, conversationId);
    final msgIds = prefs.getStringList(msgIndexKey) ?? [];
    if (!msgIds.contains(localId)) {
      msgIds.add(localId);
      await prefs.setStringList(msgIndexKey, msgIds);
      await _trackKey(currentUserId, msgIndexKey);
    }

    // 5. Update or create LocalConversation record
    await _upsertConversation(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: senderUserId,
      remoteDeviceId: senderDeviceId,
      conversationId: conversationId,
      lastMessageAt: now,
    );

    return message;
  }

  // ── Conversation Management ────────────────────────────────────────────────

  /// Moves every message from a locally invented conversation id onto the
  /// server conversation id so both people open the same thread.
  Future<void> reassignConversationMessages({
    required String userId,
    required String fromConversationId,
    required String toConversationId,
  }) async {
    if (fromConversationId.isEmpty ||
        toConversationId.isEmpty ||
        fromConversationId == toConversationId) {
      return;
    }
    final prefs = await _getPrefs();
    final fromKey = _prefMsgIndexKey(userId, fromConversationId);
    final msgIds = List<String>.from(prefs.getStringList(fromKey) ?? const []);
    final toKey = _prefMsgIndexKey(userId, toConversationId);
    final toIds = List<String>.from(prefs.getStringList(toKey) ?? const []);
    for (final localId in msgIds) {
      final metaKey = _prefMsgMetaKey(userId, localId);
      final raw = prefs.getString(metaKey);
      if (raw == null) continue;
      try {
        final meta = jsonDecode(raw) as Map<String, dynamic>;
        meta['conversationId'] = toConversationId;
        await prefs.setString(metaKey, jsonEncode(meta));
      } catch (_) {
        continue;
      }
      if (!toIds.contains(localId)) toIds.add(localId);
    }
    if (toIds.isNotEmpty) {
      await prefs.setStringList(toKey, toIds);
      await _trackKey(userId, toKey);
    }
    await prefs.remove(fromKey);

    final convIndexKey = _prefConvIndexKey(userId);
    final convIds = List<String>.from(prefs.getStringList(convIndexKey) ?? const []);
    if (convIds.remove(fromConversationId)) {
      await prefs.setStringList(convIndexKey, convIds);
    }
    await prefs.remove(_prefConvKey(userId, fromConversationId));
  }

  /// Explicitly saves or updates a local conversation, preserving any existing
  /// friendly metadata like [remoteUsername].
  Future<void> saveConversation(LocalConversation conv) async {
    final prefs = await _getPrefs();
    final convKey = _prefConvKey(conv.currentUserId, conv.conversationId);
    final rawConv = prefs.getString(convKey);

    final LocalConversation updated;
    if (rawConv != null) {
      final existing = LocalConversation.fromJson(jsonDecode(rawConv) as Map<String, dynamic>);
      updated = existing.copyWith(
        remoteUsername: conv.remoteUsername ?? existing.remoteUsername,
        lastMessageAt: conv.lastMessageAt ?? existing.lastMessageAt,
        lastMessagePreview: conv.lastMessagePreview ?? existing.lastMessagePreview,
        updatedAt: DateTime.now().toUtc(),
      );
    } else {
      updated = conv;
    }

    await prefs.setString(convKey, jsonEncode(updated.toJson()));
    await _trackKey(conv.currentUserId, convKey);

    final convIndexKey = _prefConvIndexKey(conv.currentUserId);
    final convIds = prefs.getStringList(convIndexKey) ?? [];
    if (!convIds.contains(conv.conversationId)) {
      convIds.add(conv.conversationId);
      await prefs.setStringList(convIndexKey, convIds);
      await _trackKey(conv.currentUserId, convIndexKey);
    }
  }

  /// Persists a direct message into the local store and conversation index.
  /// Used for broadcasts, direct notices, and offline-initiated messages.
  Future<LocalMessage> saveDirectMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String recipientUserId,
    required String recipientDeviceId,
    required String conversationId,
    required String clientMessageId,
    required String plaintext,
    MessageTransportState transportState = MessageTransportState.sent,
    DateTime? timestamp,
  }) async {
    final prefs = await _getPrefs();
    final localId = _generateLocalId(clientMessageId);
    final now = timestamp ?? DateTime.now().toUtc();

    EncryptedAttachment? resolvedAttachment;
    EncryptedLocation? resolvedLocation;
    String resolvedBody = plaintext;
    try {
      final trimmed = plaintext.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final parsed = jsonDecode(trimmed) as Map<String, dynamic>;
        if (parsed['attachment'] is Map<String, dynamic>) {
          resolvedAttachment = EncryptedAttachment.fromJson(
            parsed['attachment'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        } else if (parsed['location'] is Map<String, dynamic>) {
          resolvedLocation = EncryptedLocation.fromJson(
            parsed['location'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        } else if (parsed['body'] is String) {
          resolvedBody = parsed['body'] as String;
        }
      }
    } catch (_) {}

    final message = LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      conversationId: conversationId,
      senderUserId: currentUserId,
      senderDeviceId: currentDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      body: resolvedBody,
      direction: MessageDirection.outgoing,
      transportState: transportState,
      olmMessageType: 0,
      createdAt: now,
      attachment: resolvedAttachment,
      location: resolvedLocation,
    );

    // 1. Store sensitive plaintext body in platform-encrypted storage
    final bodyKey = _secBodyKey(currentUserId, localId);
    await _secure.write(key: bodyKey, value: resolvedBody);
    await _trackKey(currentUserId, bodyKey);

    // 2. Store non-sensitive metadata in SharedPreferences
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    await prefs.setString(metaKey, jsonEncode(message.toMetaJson()));
    await _trackKey(currentUserId, metaKey);

    // 3. Store dedup mapping
    final dedupKey = _prefDedupKey(currentUserId, clientMessageId);
    await prefs.setString(dedupKey, localId);
    await _trackKey(currentUserId, dedupKey);

    // 4. Append to conversation message index
    final msgIndexKey = _prefMsgIndexKey(currentUserId, conversationId);
    final msgIds = prefs.getStringList(msgIndexKey) ?? [];
    if (!msgIds.contains(localId)) {
      msgIds.add(localId);
      await prefs.setStringList(msgIndexKey, msgIds);
      await _trackKey(currentUserId, msgIndexKey);
    }

    // 5. Update or create LocalConversation record
    await _upsertConversation(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: recipientDeviceId,
      conversationId: conversationId,
      lastMessageAt: now,
    );

    return message;
  }

  Future<void> _upsertConversation({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String conversationId,
    required DateTime lastMessageAt,
  }) async {
    final prefs = await _getPrefs();
    final convKey = _prefConvKey(currentUserId, conversationId);
    final rawConv = prefs.getString(convKey);

    final LocalConversation conv;
    if (rawConv != null) {
      final existing = LocalConversation.fromJson(jsonDecode(rawConv) as Map<String, dynamic>);
      conv = existing.copyWith(
        lastMessageAt: lastMessageAt,
        updatedAt: DateTime.now().toUtc(),
      );
    } else {
      conv = LocalConversation(
        conversationId: conversationId,
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
        lastMessageAt: lastMessageAt,
      );
    }

    await prefs.setString(convKey, jsonEncode(conv.toJson()));
    await _trackKey(currentUserId, convKey);

    // Add to user conversation list if not present
    final convIndexKey = _prefConvIndexKey(currentUserId);
    final convIds = prefs.getStringList(convIndexKey) ?? [];
    if (!convIds.contains(conversationId)) {
      convIds.add(conversationId);
      await prefs.setStringList(convIndexKey, convIds);
      await _trackKey(currentUserId, convIndexKey);
    }
  }

  // ── Phase 4I: Group Persistence Helpers ─────────────────────────────────────

  /// Creates or updates a group conversation entry in local persistence.
  Future<LocalConversation> upsertGroupConversation({
    required String currentUserId,
    required String currentDeviceId,
    required String groupId,
    required String groupName,
    DateTime? lastMessageAt,
  }) async {
    final prefs = await _getPrefs();
    final convKey = _prefConvKey(currentUserId, groupId);
    final rawConv = prefs.getString(convKey);

    final LocalConversation conv;
    final now = DateTime.now().toUtc();
    if (rawConv != null) {
      final existing = LocalConversation.fromJson(jsonDecode(rawConv) as Map<String, dynamic>);
      conv = existing.copyWith(
        groupName: groupName,
        isGroup: true,
        lastMessageAt: lastMessageAt ?? existing.lastMessageAt,
        updatedAt: now,
      );
    } else {
      conv = LocalConversation(
        conversationId: groupId,
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: groupId,
        remoteDeviceId: 'group',
        isGroup: true,
        groupName: groupName,
        createdAt: now,
        updatedAt: now,
        lastMessageAt: lastMessageAt ?? now,
      );
    }

    await prefs.setString(convKey, jsonEncode(conv.toJson()));
    await _trackKey(currentUserId, convKey);

    final convIndexKey = _prefConvIndexKey(currentUserId);
    final convIds = prefs.getStringList(convIndexKey) ?? [];
    if (!convIds.contains(groupId)) {
      convIds.add(groupId);
      await prefs.setStringList(convIndexKey, convIds);
      await _trackKey(currentUserId, convIndexKey);
    }

    return conv;
  }

  /// Persists an outgoing Megolm group message before transport.
  Future<LocalMessage> persistOutgoingGroupMessageBeforeTransport({
    required String currentUserId,
    required String currentDeviceId,
    required String groupId,
    required String clientMessageId,
    required String plaintext,
    required GroupMessageCiphertextEnvelope envelope,
    DateTime? timestamp,
    EncryptedAttachment? attachment,
    EncryptedLocation? location,
    QuotedMessageReference? replyTo,
  }) async {
    // Auto-parse structured JSON reply, attachment, or location payload if present
    EncryptedAttachment? resolvedAttachment = attachment;
    EncryptedLocation? resolvedLocation = location;
    QuotedMessageReference? resolvedReplyTo = replyTo;
    String resolvedBody = plaintext;
    var isControlMessage = false;
    try {
      final trimmed = plaintext.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final parsed = jsonDecode(trimmed) as Map<String, dynamic>;
        final type = parsed['type'] as String?;
        if (type == 'edit' || type == 'delete' || type == 'reaction') {
          isControlMessage = true;
        }
        if (parsed['replyTo'] is Map<String, dynamic>) {
          resolvedReplyTo = QuotedMessageReference.fromJson(
            parsed['replyTo'] as Map<String, dynamic>,
          );
        }
        if (parsed['attachment'] is Map<String, dynamic>) {
          resolvedAttachment = EncryptedAttachment.fromJson(
            parsed['attachment'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        } else if (parsed['location'] is Map<String, dynamic>) {
          resolvedLocation = EncryptedLocation.fromJson(
            parsed['location'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        } else if (parsed['body'] is String) {
          resolvedBody = parsed['body'] as String;
        }
      }
    } catch (_) {}

    final prefs = await _getPrefs();
    final localId = _generateLocalId(clientMessageId);
    final now = timestamp ?? DateTime.now().toUtc();

    final message = LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      conversationId: groupId,
      senderUserId: currentUserId,
      senderDeviceId: currentDeviceId,
      recipientUserId: groupId,
      recipientDeviceId: 'group',
      body: resolvedBody,
      ciphertextEnvelopeJson: envelope.toEncodedString(),
      olmMessageType: 2, // Megolm group message
      direction: MessageDirection.outgoing,
      transportState: MessageTransportState.pending,
      sessionId: envelope.sessionId,
      isGroup: true,
      groupId: groupId,
      epoch: envelope.epoch,
      createdAt: now,
      attachment: resolvedAttachment,
      location: resolvedLocation,
      replyTo: resolvedReplyTo,
    );

    // 1. Store plaintext body in platform-encrypted storage
    final bodyKey = _secBodyKey(currentUserId, localId);
    await _secure.write(key: bodyKey, value: resolvedBody);

    // 2. Store exact Megolm ciphertext envelope for retry
    final envKey = _secEnvKey(currentUserId, localId);
    await _secure.write(key: envKey, value: envelope.toEncodedString());

    // 3. Store non-sensitive metadata in SharedPreferences
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    await prefs.setString(metaKey, jsonEncode(message.toMetaJson()));
    await _trackKey(currentUserId, metaKey);

    // 4. Update message index for conversation (skip internal control payloads)
    if (!isControlMessage) {
      final msgIndexKey = _prefMsgIndexKey(currentUserId, groupId);
      final msgIds = prefs.getStringList(msgIndexKey) ?? [];
      if (!msgIds.contains(localId)) {
        msgIds.add(localId);
        await prefs.setStringList(msgIndexKey, msgIds);
        await _trackKey(currentUserId, msgIndexKey);
      }
    }

    // 5. Update deduplication index
    final dedupKey = _prefDedupKey(currentUserId, clientMessageId);
    await prefs.setString(dedupKey, localId);
    await _trackKey(currentUserId, dedupKey);

    return message;
  }

  /// Persists a received Megolm group message after successful decryption.
  Future<LocalMessage> persistIncomingGroupMessageAfterDecryption({
    required String currentUserId,
    required String currentDeviceId,
    required String groupId,
    required String senderUserId,
    required String senderDeviceId,
    required String clientMessageId,
    required String serverMessageId,
    required String plaintext,
    required String sessionId,
    required int epoch,
    DateTime? serverReceivedAt,
    EncryptedAttachment? attachment,
    EncryptedLocation? location,
  }) async {
    // Auto-parse structured JSON reply, attachment, location, edit, delete, or reaction payload
    EncryptedAttachment? resolvedAttachment = attachment;
    EncryptedLocation? resolvedLocation = location;
    QuotedMessageReference? resolvedReplyTo;
    String resolvedBody = plaintext;
    try {
      final trimmed = plaintext.trim();
      if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final parsed = jsonDecode(trimmed) as Map<String, dynamic>;

        // Phase 4O: Edit propagation
        if (parsed['type'] == 'edit' && parsed['targetMessageId'] is String) {
          final targetId = parsed['targetMessageId'] as String;
          final targetMsg = await getMessageByClientMessageId(
            userId: currentUserId,
            clientMessageId: targetId,
          );
          if (targetMsg != null && targetMsg.senderUserId == senderUserId) {
            final newBody = parsed['newBody'] as String? ?? targetMsg.body;
            final editedAt = parsed['editedAt'] != null
                ? DateTime.tryParse(parsed['editedAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
                : DateTime.now().toUtc();
            await editMessageBody(
              userId: currentUserId,
              localId: targetMsg.localId,
              newBody: newBody,
              editedAt: editedAt,
            );
            final updated = await getMessageByLocalId(
              userId: currentUserId,
              localId: targetMsg.localId,
            );
            if (updated != null) return updated;
          }
        }

        // Phase 4O: Delete for everyone propagation
        if (parsed['type'] == 'delete' && parsed['targetMessageId'] is String) {
          final targetId = parsed['targetMessageId'] as String;
          final targetMsg = await getMessageByClientMessageId(
            userId: currentUserId,
            clientMessageId: targetId,
          );
          if (targetMsg != null && targetMsg.senderUserId == senderUserId) {
            final deletedAt = parsed['deletedAt'] != null
                ? DateTime.tryParse(parsed['deletedAt'] as String)?.toUtc() ?? DateTime.now().toUtc()
                : DateTime.now().toUtc();
            await markMessageDeleted(
              userId: currentUserId,
              localId: targetMsg.localId,
              deletedAt: deletedAt,
            );
            final updated = await getMessageByLocalId(
              userId: currentUserId,
              localId: targetMsg.localId,
            );
            if (updated != null) return updated;
          }
        }

        // Phase 4O: Reaction propagation
        if (parsed['type'] == 'reaction' &&
            parsed['targetMessageId'] is String &&
            parsed['emoji'] is String) {
          final targetId = parsed['targetMessageId'] as String;
          final emoji = parsed['emoji'] as String;
          final action = parsed['action'] as String? ?? 'add';
          final targetMsg = await getMessageByClientMessageId(
            userId: currentUserId,
            clientMessageId: targetId,
          );
          if (targetMsg != null) {
            final currentReactions = Map<String, List<String>>.from(
              targetMsg.reactions.map((k, v) => MapEntry(k, List<String>.from(v))),
            );
            final userList = currentReactions[emoji] ?? <String>[];
            if (action == 'remove') {
              userList.remove(senderUserId);
              if (userList.isEmpty) {
                currentReactions.remove(emoji);
              } else {
                currentReactions[emoji] = userList;
              }
            } else {
              if (!userList.contains(senderUserId)) {
                userList.add(senderUserId);
              }
              currentReactions[emoji] = userList;
            }
            await updateMessageReactions(
              userId: currentUserId,
              localId: targetMsg.localId,
              reactions: currentReactions,
            );
            final updated = await getMessageByLocalId(
              userId: currentUserId,
              localId: targetMsg.localId,
            );
            if (updated != null) return updated;
          }
        }

        // Phase 4O: Reply reference
        if (parsed['replyTo'] is Map<String, dynamic>) {
          resolvedReplyTo = QuotedMessageReference.fromJson(
            parsed['replyTo'] as Map<String, dynamic>,
          );
          if (parsed['body'] is String) {
            resolvedBody = parsed['body'] as String;
          }
        }

        if (parsed['attachment'] is Map<String, dynamic>) {
          resolvedAttachment = EncryptedAttachment.fromJson(
            parsed['attachment'] as Map<String, dynamic>,
          );
          resolvedBody = (parsed['body'] as String?)?.isNotEmpty == true
              ? parsed['body'] as String
              : resolvedAttachment.fileName;
        } else if (parsed['location'] is Map<String, dynamic>) {
          resolvedLocation = EncryptedLocation.fromJson(
            parsed['location'] as Map<String, dynamic>,
          );
          resolvedBody = (parsed['body'] as String?)?.isNotEmpty == true
              ? parsed['body'] as String
              : (resolvedLocation.label?.isNotEmpty == true
                  ? '📍 ${resolvedLocation.label}'
                  : '📍 Shared Location');
        } else if (parsed['body'] is String) {
          resolvedBody = parsed['body'] as String;
        }
      }
    } catch (_) {}

    final prefs = await _getPrefs();

    // Deduplication check
    final dedupKey = _prefDedupKey(currentUserId, clientMessageId);
    final existingLocalId = prefs.getString(dedupKey);
    if (existingLocalId != null) {
      final existingMsg = await getMessageByLocalId(
        userId: currentUserId,
        localId: existingLocalId,
      );
      if (existingMsg != null) {
        return existingMsg;
      }
    }

    final localId = _generateLocalId(clientMessageId);
    final now = serverReceivedAt ?? DateTime.now().toUtc();

    final message = LocalMessage(
      localId: localId,
      clientMessageId: clientMessageId,
      serverMessageId: serverMessageId,
      conversationId: groupId,
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: currentUserId,
      recipientDeviceId: currentDeviceId,
      body: resolvedBody,
      ciphertextEnvelopeJson: null,
      olmMessageType: 2,
      direction: MessageDirection.incoming,
      transportState: MessageTransportState.acknowledged,
      sessionId: sessionId,
      isGroup: true,
      groupId: groupId,
      epoch: epoch,
      createdAt: now,
      attachment: resolvedAttachment,
      location: resolvedLocation,
      replyTo: resolvedReplyTo,
    );

    final bodyKey = _secBodyKey(currentUserId, localId);
    await _secure.write(key: bodyKey, value: resolvedBody);

    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    await prefs.setString(metaKey, jsonEncode(message.toMetaJson()));
    await _trackKey(currentUserId, metaKey);

    final msgIndexKey = _prefMsgIndexKey(currentUserId, groupId);
    final msgIds = prefs.getStringList(msgIndexKey) ?? [];
    if (!msgIds.contains(localId)) {
      msgIds.add(localId);
      await prefs.setStringList(msgIndexKey, msgIds);
      await _trackKey(currentUserId, msgIndexKey);
    }

    await prefs.setString(dedupKey, localId);
    await _trackKey(currentUserId, dedupKey);

    return message;
  }

  /// Updates attachment metadata and localPath/downloadState for a persisted message.
  Future<void> updateMessageAttachment({
    required String currentUserId,
    required String localId,
    required EncryptedAttachment attachment,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(currentUserId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return;
    final meta = jsonDecode(rawMeta) as Map<String, dynamic>;
    meta['attachment'] = attachment.toJson();
    await prefs.setString(metaKey, jsonEncode(meta));
  }

  /// Lists all conversations for [userId] sorted by [lastMessageAt] descending.
  Future<List<LocalConversation>> getConversations({required String userId}) async {
    final prefs = await _getPrefs();
    final convIndexKey = _prefConvIndexKey(userId);
    final convIds = prefs.getStringList(convIndexKey) ?? [];

    final list = <LocalConversation>[];
    for (final id in convIds) {
      final convKey = _prefConvKey(userId, id);
      final raw = prefs.getString(convKey);
      if (raw != null) {
        try {
          list.add(LocalConversation.fromJson(jsonDecode(raw) as Map<String, dynamic>));
        } catch (_) {}
      }
    }

    list.sort((a, b) {
      final timeA = a.lastMessageAt ?? a.updatedAt;
      final timeB = b.lastMessageAt ?? b.updatedAt;
      return timeB.compareTo(timeA);
    });

    return list;
  }

  /// Loads all messages for a conversation, sorted by [createdAt] ascending.
  Future<List<LocalMessage>> getConversationMessages({
    required String userId,
    required String conversationId,
    bool loadBodies = true,
  }) async {
    final prefs = await _getPrefs();
    final msgIndexKey = _prefMsgIndexKey(userId, conversationId);
    final msgIds = prefs.getStringList(msgIndexKey) ?? [];

    final list = <LocalMessage>[];
    for (final id in msgIds) {
      try {
        final msg = await getMessageByLocalId(
          userId: userId,
          localId: id,
          loadBody: loadBodies,
        );
        if (msg != null) {
          final trimmedBody = msg.body.trim();
          final isLegacyControl = trimmedBody.startsWith('{"type":"delete"') ||
              trimmedBody.startsWith('{"type":"edit"') ||
              trimmedBody.startsWith('{"type":"reaction"');
          if (!isLegacyControl) {
            list.add(msg);
          }
        }
      } catch (_) {
        // One corrupt record must not hide the rest of the thread.
      }
    }

    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return list;
  }

  /// Fetches a specific message by its [localId].
  Future<LocalMessage?> getMessageByLocalId({
    required String userId,
    required String localId,
    bool loadBody = true,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(userId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return null;

    final metaMap = jsonDecode(rawMeta) as Map<String, dynamic>;

    String body = '';
    if (loadBody) {
      final bodyKey = _secBodyKey(userId, localId);
      body = await _secure.read(key: bodyKey) ?? '';
    }

    String? envJson;
    final envKey = _secEnvKey(userId, localId);
    envJson = await _secure.read(key: envKey);

    return LocalMessage.fromMetaJson(
      metaMap,
      body: body,
      ciphertextEnvelopeJson: envJson,
    );
  }

  /// Fetches a message by its [clientMessageId] (deduplication lookup).
  Future<LocalMessage?> getMessageByClientMessageId({
    required String userId,
    required String clientMessageId,
    bool loadBody = true,
  }) async {
    final prefs = await _getPrefs();
    final dedupKey = _prefDedupKey(userId, clientMessageId);
    final localId = prefs.getString(dedupKey);
    if (localId == null) return null;

    return getMessageByLocalId(
      userId: userId,
      localId: localId,
      loadBody: loadBody,
    );
  }

  /// Retrieves the persisted [OlmCiphertextEnvelope] for an outgoing message.
  /// Used for exact ciphertext retry without re-encrypting.
  Future<OlmCiphertextEnvelope?> getOutgoingCiphertextEnvelope({
    required String userId,
    required String localId,
  }) async {
    final envKey = _secEnvKey(userId, localId);
    final envJson = await _secure.read(key: envKey);
    if (envJson == null || envJson.isEmpty) return null;

    try {
      final map = jsonDecode(envJson) as Map<String, dynamic>;
      return OlmCiphertextEnvelope.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  /// Retrieves the persisted [GroupMessageCiphertextEnvelope] for an outgoing group message.
  Future<GroupMessageCiphertextEnvelope?> getOutgoingGroupCiphertextEnvelope({
    required String userId,
    required String localId,
  }) async {
    final envKey = _secEnvKey(userId, localId);
    final envJson = await _secure.read(key: envKey);
    if (envJson == null || envJson.isEmpty) return null;

    try {
      final map = jsonDecode(envJson) as Map<String, dynamic>;
      return GroupMessageCiphertextEnvelope.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  // ── Phase 4O: Advanced Messaging Storage Helpers ─────────────────────────

  /// Updates message body and marks as edited (Phase 4O).
  Future<void> editMessageBody({
    required String userId,
    required String localId,
    required String newBody,
    required DateTime editedAt,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(userId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return;

    final meta = jsonDecode(rawMeta) as Map<String, dynamic>;
    meta['isEdited'] = true;
    meta['editedAt'] = editedAt.toUtc().toIso8601String();
    await prefs.setString(metaKey, jsonEncode(meta));

    // Overwrite encrypted body in secure storage
    final bodyKey = _secBodyKey(userId, localId);
    await _secure.write(key: bodyKey, value: newBody);
  }

  /// Marks a message as deleted for everyone (Phase 4O tombstone).
  Future<void> markMessageDeleted({
    required String userId,
    required String localId,
    required DateTime deletedAt,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(userId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return;

    final meta = jsonDecode(rawMeta) as Map<String, dynamic>;
    meta['isDeleted'] = true;
    meta['deletedAt'] = deletedAt.toUtc().toIso8601String();
    meta.remove('attachment');
    meta.remove('location');
    meta.remove('reactions');
    await prefs.setString(metaKey, jsonEncode(meta));

    // Erase plaintext body and set tombstone in secure storage
    final bodyKey = _secBodyKey(userId, localId);
    await _secure.write(key: bodyKey, value: 'This message was deleted');

    // Also delete any persisted outbound envelope
    final envKey = _secEnvKey(userId, localId);
    await _secure.delete(key: envKey);
  }

  /// Deletes a message locally for the current user (Phase 4O delete for me).
  Future<void> deleteMessageForMe({
    required String userId,
    required String localId,
    required String conversationId,
  }) async {
    final prefs = await _getPrefs();

    // 1. Remove from conversation message index
    final msgIndexKey = _prefMsgIndexKey(userId, conversationId);
    final msgIds = prefs.getStringList(msgIndexKey) ?? [];
    if (msgIds.contains(localId)) {
      msgIds.remove(localId);
      await prefs.setStringList(msgIndexKey, msgIds);
    }

    // 2. Remove metadata
    final metaKey = _prefMsgMetaKey(userId, localId);
    await prefs.remove(metaKey);

    // 3. Delete secure storage entries
    final bodyKey = _secBodyKey(userId, localId);
    await _secure.delete(key: bodyKey);
    final envKey = _secEnvKey(userId, localId);
    await _secure.delete(key: envKey);
  }

  /// Updates reaction list for a message (Phase 4O).
  Future<void> updateMessageReactions({
    required String userId,
    required String localId,
    required Map<String, List<String>> reactions,
  }) async {
    final prefs = await _getPrefs();
    final metaKey = _prefMsgMetaKey(userId, localId);
    final rawMeta = prefs.getString(metaKey);
    if (rawMeta == null) return;

    final meta = jsonDecode(rawMeta) as Map<String, dynamic>;
    meta['reactions'] = reactions;
    await prefs.setString(metaKey, jsonEncode(meta));
  }

  /// Returns the timestamp when the user last cleared or deleted [conversationId], if any.
  Future<DateTime?> getConversationClearedAt({
    required String userId,
    required String conversationId,
  }) async {
    final prefs = await _getPrefs();
    final raw = prefs.getString(_prefClearedAtKey(userId, conversationId));
    if (raw == null) return null;
    return DateTime.tryParse(raw)?.toUtc();
  }

  /// Clears all messages from [conversationId] on this device while keeping the
  /// conversation thread intact (WhatsApp-style "Clear chat").
  Future<void> clearConversationMessages({
    required String userId,
    required String conversationId,
  }) async {
    final prefs = await _getPrefs();
    final msgIndexKey = _prefMsgIndexKey(userId, conversationId);
    final msgIds = prefs.getStringList(msgIndexKey) ?? [];

    for (final localId in msgIds) {
      await prefs.remove(_prefMsgMetaKey(userId, localId));
      await _secure.delete(key: _secBodyKey(userId, localId));
      await _secure.delete(key: _secEnvKey(userId, localId));
    }
    await prefs.remove(msgIndexKey);

    final convKey = _prefConvKey(userId, conversationId);
    final rawConv = prefs.getString(convKey);
    if (rawConv != null) {
      try {
        final existing = LocalConversation.fromJson(
          jsonDecode(rawConv) as Map<String, dynamic>,
        );
        final updated = existing.copyWith(
          lastMessagePreview: '',
          updatedAt: DateTime.now().toUtc(),
        );
        await prefs.setString(convKey, jsonEncode(updated.toJson()));
      } catch (_) {}
    }

    final clearedKey = _prefClearedAtKey(userId, conversationId);
    await prefs.setString(clearedKey, DateTime.now().toUtc().toIso8601String());
    await _trackKey(userId, clearedKey);
  }

  /// Deletes a conversation and all its local messages from this device
  /// (WhatsApp-style "Delete chat").
  Future<void> deleteConversation({
    required String userId,
    required String conversationId,
  }) async {
    await clearConversationMessages(
      userId: userId,
      conversationId: conversationId,
    );
    final prefs = await _getPrefs();
    final convIndexKey = _prefConvIndexKey(userId);
    final convIds = prefs.getStringList(convIndexKey) ?? [];
    if (convIds.contains(conversationId)) {
      convIds.remove(conversationId);
      await prefs.setStringList(convIndexKey, convIds);
    }
    await prefs.remove(_prefConvKey(userId, conversationId));
  }

  // ── Account Isolation & Cleanup ────────────────────────────────────────────

  /// Wipes all stored conversations, messages, metadata, bodies, and envelopes
  /// for the specified [userId] upon logout or account deletion.
  Future<void> clearUserData(String userId) async {
    final prefs = await _getPrefs();
    final trackedKey = _prefTrackedKeysKey(userId);
    final trackedKeys = prefs.getStringList(trackedKey) ?? [];

    for (final key in trackedKeys) {
      if (key.startsWith('sec_')) {
        await _secure.delete(key: key);
      } else {
        await prefs.remove(key);
      }
    }

    await prefs.remove(trackedKey);
  }
}
