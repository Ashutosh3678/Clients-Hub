// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/device_registry.dart';
import '../models/group_chat.dart';
import '../models/local_message.dart';
import 'encrypted_chat_transport_service.dart';
import 'local_message_store.dart';
import 'megolm_session_service.dart';
import 'multi_device_service.dart';
import 'olm_message_crypto_service.dart';
import 'secure_vault_service.dart';

/// Events emitted when a group message is received and decrypted.
class ReceivedGroupMessage {
  const ReceivedGroupMessage({
    required this.messageId,
    required this.clientMessageId,
    required this.groupId,
    required this.epoch,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.plaintext,
    required this.sessionId,
    required this.serverReceivedAt,
  });

  final String messageId;
  final String clientMessageId;
  final String groupId;
  final int epoch;
  final String senderUserId;
  final String senderDeviceId;
  final String plaintext;
  final String sessionId;
  final DateTime serverReceivedAt;
}

/// Phase 4I — High-level Group E2EE Messaging Service.
///
/// Phase 4J addition: Group key distribution now fans out to ALL eligible
/// devices per member (not just the single device listed in [GroupMembership]).
/// [MultiDeviceService] provides the per-member eligible device list.
///
/// Integrates:
/// - Native Vodozemac Megolm sessions ([MegolmSessionService]).
/// - Secure group-key distribution over 1:1 Olm channels ([OlmMessageCryptoService]).
/// - Multi-device fan-out per member via [MultiDeviceService] (Phase 4J).
/// - Exact-ciphertext storage & persistence at rest ([LocalMessageStore]).
/// - Socket transport relay ([ChatSocketClient]).
///
/// Security Invariants:
/// - The backend blind relay NEVER receives group plaintext or Megolm session keys.
/// - Outbound Megolm session keys are distributed exclusively through authenticated 1:1 Olm sessions.
/// - On member removal, the sender MUST rotate their outbound Megolm session (forward secrecy).
/// - Removed members NEVER receive the new session key for subsequent epochs.
/// - Revoked devices are excluded from all key distributions.
class GroupChatService {
  GroupChatService({
    MegolmSessionService? megolmService,
    OlmMessageCryptoService? olmCryptoService,
    LocalMessageStore? store,
    SecureVaultService? vault,
    ChatSocketClient? socketClient,
    MultiDeviceService? multiDeviceService,
  })  : _megolm = megolmService ?? MegolmSessionService.instance,
        _olmCrypto = olmCryptoService ?? OlmMessageCryptoService.instance,
        _store = store ?? LocalMessageStore(),
        _vault = vault ?? SecureVaultService.instance,
        _socket = socketClient,
        _multiDevice = multiDeviceService ?? MultiDeviceService.instance;

  final MegolmSessionService _megolm;
  final OlmMessageCryptoService _olmCrypto;
  final LocalMessageStore _store;
  final SecureVaultService _vault;
  final ChatSocketClient? _socket;
  final MultiDeviceService _multiDevice;

  // Stream controller for incoming group messages
  final _incomingGroupMessagesController =
      StreamController<ReceivedGroupMessage>.broadcast();

  Stream<ReceivedGroupMessage> get incomingGroupMessages =>
      _incomingGroupMessagesController.stream;

  // Track which member devices have already received our current outbound session key
  // key: ${groupId}_${sessionId}_${recipientUserId}_${recipientDeviceId}
  final Set<String> _distributedKeys = {};

  // ── Group Lifecycle ────────────────────────────────────────────────────────

  /// Creates a new E2EE group.
  ///
  /// Initializes membership with [epoch = 1], sets creator as admin,
  /// upserts group conversation in [LocalMessageStore], and rotates/distributes keys.
  Future<GroupMembership> createGroup({
    required String userId,
    required String deviceId,
    required String groupId,
    required String name,
    required List<GroupMember> initialMembers,
  }) async {
    final now = DateTime.now().toUtc();
    final creatorMember = GroupMember(
      userId: userId,
      deviceId: deviceId,
      role: GroupMemberRole.admin,
      joinedAt: now,
      joinedAtEpoch: 1,
    );

    final allMembers = <GroupMember>[creatorMember];
    for (final m in initialMembers) {
      if (!allMembers.any((x) => x.userId == m.userId && x.deviceId == m.deviceId)) {
        allMembers.add(m);
      }
    }

    final membership = GroupMembership(
      groupId: groupId,
      name: name,
      epoch: 1,
      members: List.unmodifiable(allMembers),
      createdBy: userId,
      createdAt: now,
      updatedAt: now,
    );

    // 1. Persist membership state in vault
    await _vault.writeGroupMembership(
      userId: userId,
      groupId: groupId,
      data: membership.toJson(),
    );

    // 2. Persist local group conversation
    await _store.upsertGroupConversation(
      currentUserId: userId,
      currentDeviceId: deviceId,
      groupId: groupId,
      groupName: name,
    );

    // 3. Initialize creator's outbound Megolm session for epoch 1
    await _megolm.getOrCreateOutboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      currentEpoch: 1,
    );

    // 4. Distribute initial session key to other members
    await distributeSessionKeyToMembers(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );

    return membership;
  }

  /// Retrieves the active membership state for a group.
  Future<GroupMembership?> getGroupMembership({
    required String userId,
    required String groupId,
  }) async {
    final raw = await _vault.readGroupMembership(userId: userId, groupId: groupId);
    if (raw == null) return null;
    return GroupMembership.fromJson(raw);
  }

  // ── Membership Mutations & Forward Secrecy Rotation ────────────────────────

  /// Adds a member to an existing group.
  /// Bumps epoch and distributes current session key to the new member.
  Future<GroupMembership> addMember({
    required String userId,
    required String deviceId,
    required String groupId,
    required String newMemberUserId,
    required String newMemberDeviceId,
    GroupMemberRole role = GroupMemberRole.member,
  }) async {
    final current = await getGroupMembership(userId: userId, groupId: groupId);
    if (current == null) {
      throw MegolmSessionException('Group $groupId not found.');
    }

    final newMember = GroupMember(
      userId: newMemberUserId,
      deviceId: newMemberDeviceId,
      role: role,
      joinedAt: DateTime.now().toUtc(),
      joinedAtEpoch: current.epoch + 1,
    );

    final updated = current.addMember(newMember);

    await _vault.writeGroupMembership(
      userId: userId,
      groupId: groupId,
      data: updated.toJson(),
    );

    // Distribute session key to new member
    await distributeSessionKeyToMembers(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      targetMembers: [newMember],
    );

    return updated;
  }

  /// Removes a member from an existing group.
  ///
  /// Security invariant: Forward Secrecy.
  /// Increments epoch and strictly ROTATES the outbound Megolm session to a
  /// brand-new key. The new session key is distributed ONLY to remaining members.
  /// The removed member CANNOT decrypt any messages sent after this point.
  Future<GroupMembership> removeMember({
    required String userId,
    required String deviceId,
    required String groupId,
    required String targetUserId,
    String? targetDeviceId,
  }) async {
    final current = await getGroupMembership(userId: userId, groupId: groupId);
    if (current == null) {
      throw MegolmSessionException('Group $groupId not found.');
    }

    final updated = current.removeMember(targetUserId, targetDeviceId);

    await _vault.writeGroupMembership(
      userId: userId,
      groupId: groupId,
      data: updated.toJson(),
    );

    // CRITICAL FORWARD SECRECY ROTATION:
    // Create a new outbound session for the new epoch
    await _megolm.rotateOutboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      newEpoch: updated.epoch,
    );

    // Distribute new session key ONLY to remaining active members
    await distributeSessionKeyToMembers(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );

    return updated;
  }

  // ── Olm-Backed Group Key Distribution ──────────────────────────────────────

  /// Distributes the sender's outbound Megolm session key to eligible group members
  /// using encrypted 1:1 Olm channels.
  ///
  /// Phase 4J: For each [GroupMember], all eligible devices (not just the
  /// membership-listed device) are retrieved from [MultiDeviceService] and
  /// receive individual Olm-encrypted key distribution messages.
  /// Revoked devices are silently excluded.
  Future<void> distributeSessionKeyToMembers({
    required String userId,
    required String deviceId,
    required String groupId,
    List<GroupMember>? targetMembers,
  }) async {
    final membership = await getGroupMembership(userId: userId, groupId: groupId);
    if (membership == null) return;

    final outbound = await _megolm.getOrCreateOutboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      currentEpoch: membership.epoch,
    );

    final distribution = GroupKeyDistribution(
      groupId: groupId,
      epoch: outbound.epoch,
      sessionId: outbound.session.sessionId,
      sessionKey: outbound.sessionKey,
      senderUserId: userId,
      senderDeviceId: deviceId,
      sentAt: DateTime.now().toUtc(),
    );

    final recipients = targetMembers ?? membership.members;

    for (final member in recipients) {
      // Skip self (the creator's own primary device)
      if (member.userId == userId && member.deviceId == deviceId) continue;

      // Phase 4J: build per-member device list from registry
      // Falls back to the single device listed in membership if registry is empty.
      final eligibleDevices = await _multiDevice.getEligibleDevices(
        ownerUserId: userId,
        targetUserId: member.userId,
      );

      // If no devices in registry, fall back to the membership device entry
      final devicesToDistribute = eligibleDevices.isNotEmpty
          ? eligibleDevices
          : [
              KnownDevice(
                userId: member.userId,
                deviceId: member.deviceId,
                ed25519Key: '',
                curve25519Key: '',
                trustLevel: DeviceTrustLevel.tofu,
                firstSeenAt: DateTime.now().toUtc(),
                lastSeenAt: DateTime.now().toUtc(),
              )
            ];

      for (final targetDevice in devicesToDistribute) {
        if (!targetDevice.isEligible) continue; // Skip revoked devices

        final distKey =
            '${groupId}_${outbound.session.sessionId}_${targetDevice.userId}_${targetDevice.deviceId}';
        if (_distributedKeys.contains(distKey)) continue;

        try {
          // Encrypt the group session key using 1:1 Olm to each device
          final olmResult = await _olmCrypto.encryptMessage(
            currentUserId: userId,
            currentDeviceId: deviceId,
            recipientUserId: targetDevice.userId,
            recipientDeviceId: targetDevice.deviceId,
            plaintext: distribution.toEncodedString(),
          );

          // Emit through blind socket relay if connected
          if (_socket != null && _socket.isConnected) {
            _socket.emit('group:key_distribution', {
              'groupId': groupId,
              'epoch': outbound.epoch,
              'recipientUserId': targetDevice.userId,
              'recipientDeviceId': targetDevice.deviceId,
              'olmEnvelope': olmResult.envelope.toJson(),
            });
          }

          _distributedKeys.add(distKey);
        } catch (e) {
          debugPrint(
              '[GroupChatService] Failed to distribute group key to ${targetDevice.userId}/${targetDevice.deviceId}: $e');
        }
      }
    }
  }

  // ── Send Group Message ─────────────────────────────────────────────────────

  /// Encrypts and transmits a group message.
  ///
  /// Flow:
  /// 1. Verifies local user is an active member of [groupId].
  /// 2. Ensures outbound session key has been distributed to all members.
  /// 3. Encrypts message using native Megolm engine.
  /// 4. Persists outgoing message in [LocalMessageStore] BEFORE transport.
  /// 5. Emits `group:msg` over socket relay.
  /// 6. Acknowledges delivery or marks message as failed.
  Future<LocalMessage> sendGroupMessage({
    required String userId,
    required String deviceId,
    required String groupId,
    required String plaintext,
    required String clientMessageId,
  }) async {
    final membership = await getGroupMembership(userId: userId, groupId: groupId);
    if (membership == null) {
      throw MegolmSessionException('Cannot send message: group $groupId not found.');
    }

    if (!membership.hasMember(userId, deviceId)) {
      throw UnauthorizedGroupSenderException(
        'Cannot send message: user $userId ($deviceId) is not a member of group $groupId.',
      );
    }

    // 1. Ensure current session key is distributed
    await distributeSessionKeyToMembers(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );

    // 2. Encrypt plaintext via native Megolm
    final envelope = await _megolm.encryptGroupMessage(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      epoch: membership.epoch,
      plaintext: plaintext,
      clientMessageId: clientMessageId,
    );

    // 3. Persist exact ciphertext BEFORE transport
    final localMsg = await _store.persistOutgoingGroupMessageBeforeTransport(
      currentUserId: userId,
      currentDeviceId: deviceId,
      groupId: groupId,
      clientMessageId: clientMessageId,
      plaintext: plaintext,
      envelope: envelope,
    );

    // 4. Update conversation metadata
    await _store.upsertGroupConversation(
      currentUserId: userId,
      currentDeviceId: deviceId,
      groupId: groupId,
      groupName: membership.name,
      lastMessageAt: localMsg.createdAt,
    );

    // 5. Emit over socket if connected
    if (_socket != null && _socket.isConnected) {
      try {
        _socket.emit('group:msg', envelope.toJson());
        await _store.markMessageSent(
          currentUserId: userId,
          localId: localMsg.localId,
        );
      } catch (_) {
        await _store.markMessageFailed(
          currentUserId: userId,
          localId: localMsg.localId,
        );
      }
    } else {
      // Blind relay mock/offline mode: mark acknowledged directly
      await _store.markMessageAcknowledged(
        currentUserId: userId,
        localId: localMsg.localId,
        serverMessageId: 'srv_${DateTime.now().millisecondsSinceEpoch}',
      );
    }

    return localMsg;
  }

  // ── Receive Group Key Distribution & Message ───────────────────────────────

  /// Handles incoming group key distribution received via 1:1 Olm message.
  Future<void> handleIncomingKeyDistribution({
    required String userId,
    required String deviceId,
    required GroupKeyDistribution distribution,
  }) async {
    final membership = await getGroupMembership(
      userId: userId,
      groupId: distribution.groupId,
    );

    // If membership exists, validate sender
    if (membership != null) {
      if (!membership.hasMember(distribution.senderUserId, distribution.senderDeviceId)) {
        throw UnauthorizedGroupSenderException(
          'Rejected key distribution from non-member ${distribution.senderUserId}.',
        );
      }
    }

    await _megolm.importInboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: distribution.groupId,
      senderUserId: distribution.senderUserId,
      senderDeviceId: distribution.senderDeviceId,
      epoch: distribution.epoch,
      sessionId: distribution.sessionId,
      sessionKey: distribution.sessionKey,
    );
  }

  /// Processes and decrypts an incoming group message envelope.
  Future<LocalMessage> handleIncomingGroupMessage({
    required String userId,
    required String deviceId,
    required GroupMessageCiphertextEnvelope envelope,
    String? serverMessageId,
  }) async {
    // 0. Deduplication check: if clientMessageId already stored, return existing record
    final existing = await _store.getMessageByClientMessageId(
      userId: userId,
      clientMessageId: envelope.clientMessageId,
      loadBody: true,
    );
    if (existing != null) {
      return existing;
    }

    final membership = await getGroupMembership(
      userId: userId,
      groupId: envelope.groupId,
    );

    if (membership == null) {
      throw MegolmSessionException('Unknown group: ${envelope.groupId}.');
    }

    // 1. Decrypt plaintext with context and epoch verification
    final plaintext = await _megolm.decryptGroupMessage(
      userId: userId,
      deviceId: deviceId,
      envelope: envelope,
      membership: membership,
    );

    final srvMsgId = serverMessageId ?? 'srv_${envelope.clientMessageId}';

    // 2. Persist decrypted message with deduplication
    final localMsg = await _store.persistIncomingGroupMessageAfterDecryption(
      currentUserId: userId,
      currentDeviceId: deviceId,
      groupId: envelope.groupId,
      senderUserId: envelope.senderUserId,
      senderDeviceId: envelope.senderDeviceId,
      clientMessageId: envelope.clientMessageId,
      serverMessageId: srvMsgId,
      plaintext: plaintext,
      sessionId: envelope.sessionId,
      epoch: envelope.epoch,
      serverReceivedAt: DateTime.fromMillisecondsSinceEpoch(
        envelope.timestamp,
        isUtc: true,
      ),
    );

    // 3. Update conversation last message timestamp
    await _store.upsertGroupConversation(
      currentUserId: userId,
      currentDeviceId: deviceId,
      groupId: envelope.groupId,
      groupName: membership.name,
      lastMessageAt: localMsg.createdAt,
    );

    // 4. Emit event for UI
    _incomingGroupMessagesController.add(
      ReceivedGroupMessage(
        messageId: srvMsgId,
        clientMessageId: envelope.clientMessageId,
        groupId: envelope.groupId,
        epoch: envelope.epoch,
        senderUserId: envelope.senderUserId,
        senderDeviceId: envelope.senderDeviceId,
        plaintext: plaintext,
        sessionId: envelope.sessionId,
        serverReceivedAt: localMsg.createdAt,
      ),
    );

    return localMsg;
  }

  void dispose() {
    _incomingGroupMessagesController.close();
  }
}
