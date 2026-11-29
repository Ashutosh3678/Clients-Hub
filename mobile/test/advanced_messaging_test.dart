// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumen_studio/app/models/local_message.dart';
import 'package:lumen_studio/app/models/quoted_message_reference.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ── In-memory SecureStorageAdapter for tests ──────────────────────────────────

class _InMemorySecureAdapter implements SecureStorageAdapter {
  final Map<String, String> _data = {};

  @override
  Future<void> write({required String key, required String value}) async {
    _data[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => _data[key];

  @override
  Future<void> delete({required String key}) async {
    _data.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _data.clear();
  }
}

OlmCiphertextEnvelope _dummyEnvelope() {
  return const OlmCiphertextEnvelope(
    version: 1,
    algorithm: 'm.olm.v1.curve25519-aes-sha2',
    messageType: 1,
    ciphertext: 'dummy_ciphertext_base64',
    sessionId: 'dummy_session_id',
    senderUserId: 'alice',
    senderDeviceId: 'alice_dev',
    recipientUserId: 'bob',
    recipientDeviceId: 'bob_dev',
    senderCurve25519Key: 'dummy_curve25519_key',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('QuotedMessageReference', () {
    test('toJson/fromJson roundtrip', () {
      const original = QuotedMessageReference(
        messageId: 'msg_123',
        senderUserId: 'alice',
        snippet: 'Hello, are we still shooting at 3pm?',
        attachmentType: 'image',
      );
      final json = original.toJson();
      final restored = QuotedMessageReference.fromJson(json);

      expect(restored.messageId, 'msg_123');
      expect(restored.senderUserId, 'alice');
      expect(restored.snippet, 'Hello, are we still shooting at 3pm?');
      expect(restored.attachmentType, 'image');
    });

    test('handles missing optional attachmentType', () {
      final ref = QuotedMessageReference.fromJson({
        'messageId': 'm1',
        'senderUserId': 'bob',
        'snippet': 'Just text',
      });
      expect(ref.attachmentType, isNull);
    });
  });

  group('LocalMessage metadata serialization (Phase 4O fields)', () {
    test('serializes and deserializes replyTo, isEdited, editedAt, isDeleted, reactions', () {
      final now = DateTime.utc(2026, 1, 1, 12, 0);
      final editedAt = DateTime.utc(2026, 1, 1, 12, 5);
      final original = LocalMessage(
        localId: 'loc_1',
        clientMessageId: 'cli_1',
        conversationId: 'conv_1',
        senderUserId: 'alice',
        senderDeviceId: 'dev_1',
        recipientUserId: 'bob',
        recipientDeviceId: 'dev_2',
        body: 'Reply with reaction',
        direction: MessageDirection.outgoing,
        transportState: MessageTransportState.sent,
        olmMessageType: 1,
        createdAt: now,
        replyTo: const QuotedMessageReference(
          messageId: 'orig_msg',
          senderUserId: 'bob',
          snippet: 'Original text',
        ),
        isEdited: true,
        editedAt: editedAt,
        isDeleted: false,
        reactions: {
          '👍': ['alice', 'bob'],
          '❤️': ['charlie'],
        },
      );

      final metaJson = original.toMetaJson();
      final restored = LocalMessage.fromMetaJson(metaJson, body: original.body);

      expect(restored.replyTo?.messageId, 'orig_msg');
      expect(restored.replyTo?.senderUserId, 'bob');
      expect(restored.replyTo?.snippet, 'Original text');
      expect(restored.isEdited, isTrue);
      expect(restored.editedAt, editedAt);
      expect(restored.isDeleted, isFalse);
      expect(restored.reactions['👍'], ['alice', 'bob']);
      expect(restored.reactions['❤️'], ['charlie']);
    });

    test('defaults Phase 4O fields gracefully when absent from legacy metadata', () {
      final legacyJson = {
        'localId': 'loc_legacy',
        'clientMessageId': 'cli_legacy',
        'conversationId': 'conv_1',
        'senderUserId': 'alice',
        'senderDeviceId': 'dev_1',
        'recipientUserId': 'bob',
        'recipientDeviceId': 'dev_2',
        'olmMessageType': 1,
        'direction': 'incoming',
        'transportState': 'acknowledged',
        'createdAt': DateTime.utc(2026, 1, 1).toIso8601String(),
      };

      final restored = LocalMessage.fromMetaJson(legacyJson, body: 'Legacy body');
      expect(restored.replyTo, isNull);
      expect(restored.isEdited, isFalse);
      expect(restored.editedAt, isNull);
      expect(restored.isDeleted, isFalse);
      expect(restored.reactions, isEmpty);
    });
  });

  group('LocalMessageStore - Phase 4O operations', () {
    late _InMemorySecureAdapter secure;
    late LocalMessageStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      secure = _InMemorySecureAdapter();
      store = LocalMessageStore(secureStorage: secure);
    });

    test('persistOutgoingBeforeTransport stores replyTo', () async {
      const replyRef = QuotedMessageReference(
        messageId: 'target_msg_id',
        senderUserId: 'bob',
        snippet: 'Original question',
      );

      final payloadJson = jsonEncode({
        'body': 'My reply text',
        'replyTo': replyRef.toJson(),
      });

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_dev',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'reply_msg_1',
        plaintext: payloadJson,
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
      );

      expect(msg.body, 'My reply text');
      expect(msg.replyTo, isNotNull);
      expect(msg.replyTo?.messageId, 'target_msg_id');
      expect(msg.replyTo?.snippet, 'Original question');

      // Verify reloaded from store
      final loaded = await store.getMessageByLocalId(
        userId: 'alice',
        localId: msg.localId,
      );
      expect(loaded?.body, 'My reply text');
      expect(loaded?.replyTo?.messageId, 'target_msg_id');
    });

    test('editMessageBody updates body and sets isEdited flag', () async {
      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_dev',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'orig_msg_1',
        plaintext: 'Initial text with typo',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
      );

      final editTime = DateTime.utc(2026, 1, 1, 14, 0);
      await store.editMessageBody(
        userId: 'alice',
        localId: msg.localId,
        newBody: 'Initial text with fix',
        editedAt: editTime,
      );

      final updated = await store.getMessageByLocalId(
        userId: 'alice',
        localId: msg.localId,
      );
      expect(updated?.body, 'Initial text with fix');
      expect(updated?.isEdited, isTrue);
      expect(updated?.editedAt, editTime);
    });

    test('markMessageDeleted replaces body with tombstone and clears sensitive metadata', () async {
      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_dev',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'to_delete_msg',
        plaintext: 'Secret content to be revoked',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
      );

      final deleteTime = DateTime.utc(2026, 1, 1, 14, 30);
      await store.markMessageDeleted(
        userId: 'alice',
        localId: msg.localId,
        deletedAt: deleteTime,
      );

      final updated = await store.getMessageByLocalId(
        userId: 'alice',
        localId: msg.localId,
      );
      expect(updated?.isDeleted, isTrue);
      expect(updated?.body, 'This message was deleted');

      // Check ciphertext envelope was erased
      final env = await store.getOutgoingCiphertextEnvelope(
        userId: 'alice',
        localId: msg.localId,
      );
      expect(env, isNull);
    });

    test('deleteMessageForMe removes message locally from conversation index and storage', () async {
      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_dev',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'delete_for_me_msg',
        plaintext: 'Only I want this gone',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
      );

      final beforeList = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_ab',
      );
      expect(beforeList.length, 1);

      await store.deleteMessageForMe(
        userId: 'alice',
        localId: msg.localId,
        conversationId: 'conv_ab',
      );

      final afterList = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_ab',
      );
      expect(afterList, isEmpty);

      final afterGet = await store.getMessageByLocalId(
        userId: 'alice',
        localId: msg.localId,
      );
      expect(afterGet, isNull);
    });

    test('updateMessageReactions persists emoji reactions', () async {
      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_dev',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'react_msg_1',
        plaintext: 'Please react',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
      );

      await store.updateMessageReactions(
        userId: 'alice',
        localId: msg.localId,
        reactions: {
          '👍': ['alice', 'bob'],
          '🎉': ['charlie'],
        },
      );

      final updated = await store.getMessageByLocalId(
        userId: 'alice',
        localId: msg.localId,
      );
      expect(updated?.reactions['👍'], ['alice', 'bob']);
      expect(updated?.reactions['🎉'], ['charlie']);
    });

    test('persistIncomingAfterDecryption handles edit propagation', () async {
      // First, store the original message
      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'orig_alice_msg',
        serverMessageId: 'srv_1',
        plaintext: 'Original proposal: \$500',
        olmMessageType: 1,
      );

      // Now, receive encrypted edit payload from alice
      final editPayload = jsonEncode({
        'type': 'edit',
        'targetMessageId': 'orig_alice_msg',
        'newBody': 'Updated proposal: \$600',
        'editedAt': DateTime.utc(2026, 1, 1, 15, 0).toIso8601String(),
      });

      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'edit_control_msg',
        serverMessageId: 'srv_2',
        plaintext: editPayload,
        olmMessageType: 1,
      );

      // The original message must be updated with new body and isEdited flag
      final target = await store.getMessageByClientMessageId(
        userId: 'bob',
        clientMessageId: 'orig_alice_msg',
      );
      expect(target?.body, 'Updated proposal: \$600');
      expect(target?.isEdited, isTrue);

      // And no duplicate clutter message should be added to the conversation
      final allMsgs = await store.getConversationMessages(
        userId: 'bob',
        conversationId: 'conv_ab',
      );
      expect(allMsgs.length, 1);
    });

    test('persistIncomingAfterDecryption handles delete propagation', () async {
      // First, store original message
      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'msg_to_be_revoked',
        serverMessageId: 'srv_1',
        plaintext: 'Accidental message',
        olmMessageType: 1,
      );

      // Receive delete tombstone payload from alice
      final deletePayload = jsonEncode({
        'type': 'delete',
        'targetMessageId': 'msg_to_be_revoked',
        'deletedAt': DateTime.utc(2026, 1, 1, 16, 0).toIso8601String(),
      });

      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'delete_control_msg',
        serverMessageId: 'srv_2',
        plaintext: deletePayload,
        olmMessageType: 1,
      );

      final target = await store.getMessageByClientMessageId(
        userId: 'bob',
        clientMessageId: 'msg_to_be_revoked',
      );
      expect(target?.isDeleted, isTrue);
      expect(target?.body, 'This message was deleted');

      final allMsgs = await store.getConversationMessages(
        userId: 'bob',
        conversationId: 'conv_ab',
      );
      expect(allMsgs.length, 1);
    });

    test('persistIncomingAfterDecryption handles reaction propagation', () async {
      // Store original message
      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'photo_msg',
        serverMessageId: 'srv_1',
        plaintext: 'Check this photo',
        olmMessageType: 1,
      );

      // Alice reacts with ❤️
      final reactAddPayload = jsonEncode({
        'type': 'reaction',
        'targetMessageId': 'photo_msg',
        'emoji': '❤️',
        'action': 'add',
      });

      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'react_control_1',
        serverMessageId: 'srv_2',
        plaintext: reactAddPayload,
        olmMessageType: 1,
      );

      var target = await store.getMessageByClientMessageId(
        userId: 'bob',
        clientMessageId: 'photo_msg',
      );
      expect(target?.reactions['❤️'], contains('alice'));

      // Alice removes ❤️ reaction
      final reactRemovePayload = jsonEncode({
        'type': 'reaction',
        'targetMessageId': 'photo_msg',
        'emoji': '❤️',
        'action': 'remove',
      });

      await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'react_control_2',
        serverMessageId: 'srv_3',
        plaintext: reactRemovePayload,
        olmMessageType: 1,
      );

      target = await store.getMessageByClientMessageId(
        userId: 'bob',
        clientMessageId: 'photo_msg',
      );
      expect(target?.reactions.containsKey('❤️'), isFalse);
    });

    test('persistIncomingAfterDecryption handles reply reference propagation', () async {
      final replyPayload = jsonEncode({
        'body': 'Sounds perfect!',
        'replyTo': {
          'messageId': 'quoted_msg_id',
          'senderUserId': 'bob',
          'snippet': 'Does 2pm work?',
        },
      });

      final msg = await store.persistIncomingAfterDecryption(
        currentUserId: 'bob',
        currentDeviceId: 'bob_dev',
        senderUserId: 'alice',
        senderDeviceId: 'alice_dev',
        conversationId: 'conv_ab',
        clientMessageId: 'reply_msg_alice',
        serverMessageId: 'srv_4',
        plaintext: replyPayload,
        olmMessageType: 1,
      );

      expect(msg.body, 'Sounds perfect!');
      expect(msg.replyTo?.messageId, 'quoted_msg_id');
      expect(msg.replyTo?.senderUserId, 'bob');
      expect(msg.replyTo?.snippet, 'Does 2pm work?');
    });
  });
}
