// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_studio/app/models/group_chat.dart';
import 'package:lumen_studio/app/services/group_chat_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/megolm_session_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── In-Memory Vault for Group E2EE Tests ────────────────────────────────────

class _MockGroupVault extends SecureVaultService {
  _MockGroupVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, String> _sessionPickles = {};
  final Map<String, Uint8List> _sessionPickleKeys = {};
  final Map<String, Map<String, dynamic>> _sessionMetadata = {};

  // Megolm mappings
  final Map<String, String> _megolmOutboundPickles = {};
  final Map<String, Uint8List> _megolmOutboundKeys = {};
  final Map<String, Map<String, dynamic>> _megolmOutboundMetas = {};
  final Map<String, String> _megolmInboundPickles = {};
  final Map<String, Uint8List> _megolmInboundKeys = {};
  final Map<String, Map<String, dynamic>> _groupMemberships = {};

  String _pKey(String u, String d) => '$u|$d';
  String _sKey(String u, String d, String ru, String rd) => '$u|$d|$ru|$rd';
  String _mOutKey(String u, String d, String g) => '$u|$d|$g';
  String _mInKey(String u, String d, String g, String su, String sid) => '$u|$d|$g|$su|$sid';
  String _gKey(String u, String g) => '$u|$g';

  // Olm Account
  @override
  Future<void> writeCryptoPickle(String userId, String deviceId, String pickle) async {
    _pickles[_pKey(userId, deviceId)] = pickle;
  }

  @override
  Future<String?> readCryptoPickle(String userId, String deviceId) async =>
      _pickles[_pKey(userId, deviceId)];

  @override
  Future<void> writeCryptoPickleKey(String userId, String deviceId, Uint8List key) async {
    _pickleKeys[_pKey(userId, deviceId)] = key;
  }

  @override
  Future<Uint8List?> readCryptoPickleKey(String userId, String deviceId) async =>
      _pickleKeys[_pKey(userId, deviceId)];

  @override
  Future<void> writeCryptoDeviceId(String userId, String deviceId) async =>
      _deviceIds[userId] = deviceId;

  @override
  Future<String?> readCryptoDeviceId(String userId) async => _deviceIds[userId];

  // Olm 1:1 Sessions
  @override
  Future<void> writeOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String pickle,
  }) async {
    _sessionPickles[_sKey(userId, deviceId, remoteUserId, remoteDeviceId)] = pickle;
  }

  @override
  Future<String?> readOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionPickles[_sKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> writeOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Uint8List pickleKey,
  }) async {
    _sessionPickleKeys[_sKey(userId, deviceId, remoteUserId, remoteDeviceId)] = pickleKey;
  }

  @override
  Future<Uint8List?> readOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionPickleKeys[_sKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> writeOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Map<String, dynamic> metadata,
  }) async {
    _sessionMetadata[_sKey(userId, deviceId, remoteUserId, remoteDeviceId)] =
        Map<String, dynamic>.from(metadata);
  }

  @override
  Future<Map<String, dynamic>?> readOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionMetadata[_sKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  // Megolm Outbound
  @override
  Future<void> writeMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String pickle,
  }) async {
    _megolmOutboundPickles[_mOutKey(userId, deviceId, groupId)] = pickle;
  }

  @override
  Future<String?> readMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async =>
      _megolmOutboundPickles[_mOutKey(userId, deviceId, groupId)];

  @override
  Future<void> writeMegolmOutboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required Uint8List pickleKey,
  }) async {
    _megolmOutboundKeys[_mOutKey(userId, deviceId, groupId)] = pickleKey;
  }

  @override
  Future<Uint8List?> readMegolmOutboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async =>
      _megolmOutboundKeys[_mOutKey(userId, deviceId, groupId)];

  @override
  Future<void> writeMegolmOutboundMeta({
    required String userId,
    required String deviceId,
    required String groupId,
    required Map<String, dynamic> metadata,
  }) async {
    _megolmOutboundMetas[_mOutKey(userId, deviceId, groupId)] =
        Map<String, dynamic>.from(metadata);
  }

  @override
  Future<Map<String, dynamic>?> readMegolmOutboundMeta({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async =>
      _megolmOutboundMetas[_mOutKey(userId, deviceId, groupId)];

  // Megolm Inbound
  @override
  Future<void> writeMegolmInboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
    required String pickle,
  }) async {
    _megolmInboundPickles[_mInKey(userId, deviceId, groupId, senderUserId, sessionId)] =
        pickle;
  }

  @override
  Future<String?> readMegolmInboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) async =>
      _megolmInboundPickles[_mInKey(userId, deviceId, groupId, senderUserId, sessionId)];

  @override
  Future<void> writeMegolmInboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
    required Uint8List pickleKey,
  }) async {
    _megolmInboundKeys[_mInKey(userId, deviceId, groupId, senderUserId, sessionId)] =
        pickleKey;
  }

  @override
  Future<Uint8List?> readMegolmInboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) async =>
      _megolmInboundKeys[_mInKey(userId, deviceId, groupId, senderUserId, sessionId)];

  // Group Membership
  @override
  Future<void> writeGroupMembership({
    required String userId,
    required String groupId,
    required Map<String, dynamic> data,
  }) async {
    _groupMemberships[_gKey(userId, groupId)] = Map<String, dynamic>.from(data);
  }

  @override
  Future<Map<String, dynamic>?> readGroupMembership({
    required String userId,
    required String groupId,
  }) async {
    final val = _groupMemberships[_gKey(userId, groupId)];
    return val == null ? null : Map<String, dynamic>.from(val);
  }

  @override
  Future<void> deleteGroupMembership({
    required String userId,
    required String groupId,
  }) async {
    _groupMemberships.remove(_gKey(userId, groupId));
  }
}

// ── In-Memory Secure Storage Adapter for LocalMessageStore ──────────────────

class _InMemorySecureStorageAdapter implements SecureStorageAdapter {
  final Map<String, String> _data = {};

  @override
  Future<void> write({required String key, required String value}) async =>
      _data[key] = value;

  @override
  Future<String?> read({required String key}) async => _data[key];

  @override
  Future<void> delete({required String key}) async => _data.remove(key);

  @override
  Future<void> deleteAll() async => _data.clear();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await vod.init();
  });

  group('Phase 4I — MegolmSessionService Native Operations', () {
    late _MockGroupVault vault;
    late MegolmSessionService megolmService;

    const aliceId = 'alice_user';
    const aliceDev = 'alice_dev';
    const groupId = 'group_production_shoot';

    setUp(() {
      vault = _MockGroupVault();
      megolmService = MegolmSessionService(vault: vault);
    });

    test('1. Creates and persists an outbound Megolm group session', () async {
      final outbound = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 1,
      );

      expect(outbound.session.sessionId, isNotEmpty);
      expect(outbound.session.sessionKey, isNotEmpty);
      expect(outbound.epoch, equals(1));
      expect(outbound.session.messageIndex, equals(0));

      // Check persistent vault state
      final pickle = await vault.readMegolmOutboundPickle(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
      );
      final pickleKey = await vault.readMegolmOutboundPickleKey(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
      );
      final meta = await vault.readMegolmOutboundMeta(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
      );

      expect(pickle, isNotNull);
      expect(pickleKey, isNotNull);
      expect(pickleKey!.length, equals(32));
      expect(meta!['sessionId'], equals(outbound.session.sessionId));
    });

    test('2. Encrypts message using Megolm session and advances ratchet index', () async {
      const plaintext = 'Call time tomorrow is 6:00 AM at Chennai central.';
      final envelope = await megolmService.encryptGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        epoch: 1,
        plaintext: plaintext,
        clientMessageId: 'cmsg_001',
      );

      expect(envelope.groupId, equals(groupId));
      expect(envelope.epoch, equals(1));
      expect(envelope.messageIndex, equals(0));
      expect(envelope.ciphertext, isNotEmpty);
      expect(envelope.ciphertext, isNot(contains(plaintext)));

      // Second message advances index
      final envelope2 = await megolmService.encryptGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        epoch: 1,
        plaintext: 'Bring 85mm prime lens.',
        clientMessageId: 'cmsg_002',
      );

      expect(envelope2.messageIndex, equals(1));
    });

    test('3. Inbound group session imports session key and decrypts ciphertext', () async {
      const bobId = 'bob_user';
      const bobDev = 'bob_dev';

      // Alice creates outbound session and encrypts
      final outbound = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 1,
      );

      const plaintext = 'Secret location: 13.0827, 80.2707';
      final envelope = await megolmService.encryptGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        epoch: 1,
        plaintext: plaintext,
        clientMessageId: 'cmsg_geo',
      );

      // Bob imports Alice's session key
      await megolmService.importInboundSession(
        userId: bobId,
        deviceId: bobDev,
        groupId: groupId,
        senderUserId: aliceId,
        senderDeviceId: aliceDev,
        epoch: 1,
        sessionId: outbound.session.sessionId,
        sessionKey: outbound.sessionKey,
      );

      final membership = GroupMembership(
        groupId: groupId,
        name: 'Photo Shoot',
        epoch: 1,
        members: [
          GroupMember(
            userId: aliceId,
            deviceId: aliceDev,
            role: GroupMemberRole.admin,
            joinedAt: DateTime.now().toUtc(),
          ),
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
        createdBy: aliceId,
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
      );

      final decrypted = await megolmService.decryptGroupMessage(
        userId: bobId,
        deviceId: bobDev,
        envelope: envelope,
        membership: membership,
      );

      expect(decrypted, equals(plaintext));
    });

    test('4. Rejects duplicate message index replay attack', () async {
      const bobId = 'bob_user';
      const bobDev = 'bob_dev';

      final outbound = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 1,
      );

      final envelope = await megolmService.encryptGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        epoch: 1,
        plaintext: 'Test Replay',
        clientMessageId: 'cmsg_rep',
      );

      await megolmService.importInboundSession(
        userId: bobId,
        deviceId: bobDev,
        groupId: groupId,
        senderUserId: aliceId,
        senderDeviceId: aliceDev,
        epoch: 1,
        sessionId: outbound.session.sessionId,
        sessionKey: outbound.sessionKey,
      );

      final membership = GroupMembership(
        groupId: groupId,
        name: 'Photo Shoot',
        epoch: 1,
        members: [
          GroupMember(
            userId: aliceId,
            deviceId: aliceDev,
            role: GroupMemberRole.admin,
            joinedAt: DateTime.now().toUtc(),
          ),
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
        createdBy: aliceId,
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
      );

      // First decrypt succeeds
      await megolmService.decryptGroupMessage(
        userId: bobId,
        deviceId: bobDev,
        envelope: envelope,
        membership: membership,
      );

      // Replayed message index fails with ReplayAttackException
      expect(
        () => megolmService.decryptGroupMessage(
          userId: bobId,
          deviceId: bobDev,
          envelope: envelope,
          membership: membership,
        ),
        throwsA(isA<ReplayAttackException>()),
      );
    });

    test('5. Rejects message from unauthorized sender not in membership', () async {
      const eveId = 'eve_imposter';
      const eveDev = 'eve_dev';
      const bobId = 'bob_user';
      const bobDev = 'bob_dev';

      // Eve creates her own group session
      final eveOutbound = await megolmService.getOrCreateOutboundSession(
        userId: eveId,
        deviceId: eveDev,
        groupId: groupId,
        currentEpoch: 1,
      );

      final envelope = await megolmService.encryptGroupMessage(
        userId: eveId,
        deviceId: eveDev,
        groupId: groupId,
        epoch: 1,
        plaintext: 'Malicious payload',
        clientMessageId: 'cmsg_eve',
      );

      // Bob imports key from Eve
      await megolmService.importInboundSession(
        userId: bobId,
        deviceId: bobDev,
        groupId: groupId,
        senderUserId: eveId,
        senderDeviceId: eveDev,
        epoch: 1,
        sessionId: eveOutbound.session.sessionId,
        sessionKey: eveOutbound.sessionKey,
      );

      // Membership where Eve is NOT a member
      final membership = GroupMembership(
        groupId: groupId,
        name: 'Photo Shoot',
        epoch: 1,
        members: [
          GroupMember(
            userId: aliceId,
            deviceId: aliceDev,
            role: GroupMemberRole.admin,
            joinedAt: DateTime.now().toUtc(),
          ),
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
        createdBy: aliceId,
        createdAt: DateTime.now().toUtc(),
        updatedAt: DateTime.now().toUtc(),
      );

      expect(
        () => megolmService.decryptGroupMessage(
          userId: bobId,
          deviceId: bobDev,
          envelope: envelope,
          membership: membership,
        ),
        throwsA(isA<UnauthorizedGroupSenderException>()),
      );
    });
  });

  group('Phase 4I — Forward Secrecy & Membership Rotation', () {
    late _MockGroupVault vault;
    late MegolmSessionService megolmService;
    late GroupChatService groupChatService;
    late LocalMessageStore localStore;

    const aliceId = 'alice_lead';
    const aliceDev = 'alice_dev1';
    const bobId = 'bob_assistant';
    const bobDev = 'bob_dev1';
    const charlieId = 'charlie_temp';
    const charlieDev = 'charlie_dev1';
    const groupId = 'group_production';

    setUp(() async {
      vault = _MockGroupVault();
      megolmService = MegolmSessionService(vault: vault);
      localStore = LocalMessageStore(
        secureStorage: _InMemorySecureStorageAdapter(),
      );
      groupChatService = GroupChatService(
        megolmService: megolmService,
        store: localStore,
        vault: vault,
      );
    });

    test('6. Group creation initializes epoch 1 and outbound session', () async {
      final membership = await groupChatService.createGroup(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        name: 'Production Crew',
        initialMembers: [
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
      );

      expect(membership.epoch, equals(1));
      expect(membership.members.length, equals(2)); // Alice + Bob
      expect(membership.hasMember(aliceId), isTrue);
      expect(membership.hasMember(bobId), isTrue);

      final outbound = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 1,
      );
      expect(outbound.epoch, equals(1));
    });

    test('7. Adding member increments epoch to 2', () async {
      await groupChatService.createGroup(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        name: 'Production Crew',
        initialMembers: [
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
      );

      final updated = await groupChatService.addMember(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        newMemberUserId: charlieId,
        newMemberDeviceId: charlieDev,
      );

      expect(updated.epoch, equals(2));
      expect(updated.members.length, equals(3));
      expect(updated.hasMember(charlieId), isTrue);
    });

    test('8. Forward Secrecy: Removing Charlie rotates outbound session to epoch 3; Charlie cannot decrypt future messages', () async {
      // 1. Create group with Alice, Bob, and Charlie (epoch 1)
      await groupChatService.createGroup(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        name: 'Production Crew',
        initialMembers: [
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
          GroupMember(
            userId: charlieId,
            deviceId: charlieDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
      );

      // Get Alice's epoch 1 session
      final sessionEpoch1 = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 1,
      );
      final sessionId1 = sessionEpoch1.session.sessionId;

      // Charlie gets session 1 key
      await megolmService.importInboundSession(
        userId: charlieId,
        deviceId: charlieDev,
        groupId: groupId,
        senderUserId: aliceId,
        senderDeviceId: aliceDev,
        epoch: 1,
        sessionId: sessionId1,
        sessionKey: sessionEpoch1.sessionKey,
      );

      // 2. Charlie is REMOVED from the group (advances epoch to 2)
      final membershipAfterRemoval = await groupChatService.removeMember(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        targetUserId: charlieId,
      );

      expect(membershipAfterRemoval.epoch, equals(2));
      expect(membershipAfterRemoval.hasMember(charlieId), isFalse);

      // Alice's outbound session was rotated!
      final sessionEpoch2 = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 2,
      );
      final sessionId2 = sessionEpoch2.session.sessionId;

      expect(sessionId2, isNot(equals(sessionId1))); // Completely new Megolm session!

      // 3. Alice sends a secret message in epoch 2
      final envelopeEpoch2 = await megolmService.encryptGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        epoch: 2,
        plaintext: 'Confidential client contract details for Alice and Bob only.',
        clientMessageId: 'cmsg_secret_epoch2',
      );

      expect(envelopeEpoch2.sessionId, equals(sessionId2));

      // 4. Charlie attempts to decrypt with his old keys -> FAILS!
      expect(
        () => megolmService.decryptGroupMessage(
          userId: charlieId,
          deviceId: charlieDev,
          envelope: envelopeEpoch2,
          membership: membershipAfterRemoval,
        ),
        throwsA(isA<MegolmSessionException>()),
      );
    });

    test('9. Outgoing message persists exact ciphertext before transport for safe retry', () async {
      await groupChatService.createGroup(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        name: 'Production Crew',
        initialMembers: [
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
      );

      const plaintext = 'Retrying upload after network drop.';
      final localMsg = await groupChatService.sendGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        plaintext: plaintext,
        clientMessageId: 'cmsg_retry_test',
      );

      expect(localMsg.body, equals(plaintext));
      expect(localMsg.isGroup, isTrue);
      expect(localMsg.groupId, equals(groupId));
      expect(localMsg.ciphertextEnvelopeJson, isNotNull);

      // Check stored envelope
      final storedEnvelope = await localStore.getOutgoingGroupCiphertextEnvelope(
        userId: aliceId,
        localId: localMsg.localId,
      );
      expect(storedEnvelope, isNotNull);
    });

    test('10. Incoming group message deduplication preserves single local entry', () async {
      final membership = await groupChatService.createGroup(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        name: 'Production Crew',
        initialMembers: [
          GroupMember(
            userId: bobId,
            deviceId: bobDev,
            role: GroupMemberRole.member,
            joinedAt: DateTime.now().toUtc(),
          ),
        ],
      );

      // Provision Bob with group membership and Alice's session key
      await vault.writeGroupMembership(
        userId: bobId,
        groupId: groupId,
        data: membership.toJson(),
      );

      final outbound = await megolmService.getOrCreateOutboundSession(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        currentEpoch: 1,
      );
      await megolmService.importInboundSession(
        userId: bobId,
        deviceId: bobDev,
        groupId: groupId,
        senderUserId: aliceId,
        senderDeviceId: aliceDev,
        epoch: 1,
        sessionId: outbound.session.sessionId,
        sessionKey: outbound.sessionKey,
      );

      final envelope = await megolmService.encryptGroupMessage(
        userId: aliceId,
        deviceId: aliceDev,
        groupId: groupId,
        epoch: 1,
        plaintext: 'Duplicate delivery test message',
        clientMessageId: 'cmsg_dedup_001',
      );

      // Bob receives message 1st time
      final msg1 = await groupChatService.handleIncomingGroupMessage(
        userId: bobId,
        deviceId: bobDev,
        envelope: envelope,
        serverMessageId: 'srv_001',
      );

      expect(msg1.body, equals('Duplicate delivery test message'));

      // Bob receives same clientMessageId 2nd time (network redelivery)
      final msg2 = await groupChatService.handleIncomingGroupMessage(
        userId: bobId,
        deviceId: bobDev,
        envelope: envelope,
        serverMessageId: 'srv_001',
      );

      // Deduplication returns existing localId without duplicating records
      expect(msg2.localId, equals(msg1.localId));

      final allMsgs = await localStore.getConversationMessages(
        userId: bobId,
        conversationId: groupId,
      );
      expect(allMsgs.length, equals(1));
    });
  });

  group('Phase 4I — Models and Serialization Tests', () {
    test('11. GroupMember serialization round-trips cleanly', () {
      final now = DateTime.now().toUtc();
      final member = GroupMember(
        userId: 'alice',
        deviceId: 'alice_d1',
        role: GroupMemberRole.admin,
        joinedAt: now,
        joinedAtEpoch: 1,
      );

      final json = member.toJson();
      final restored = GroupMember.fromJson(json);

      expect(restored.userId, equals('alice'));
      expect(restored.deviceId, equals('alice_d1'));
      expect(restored.role, equals(GroupMemberRole.admin));
      expect(restored.joinedAtEpoch, equals(1));
      expect(restored.isAdmin, isTrue);
    });

    test('12. GroupMembership serialization round-trips cleanly', () {
      final now = DateTime.now().toUtc();
      final membership = GroupMembership(
        groupId: 'grp_123',
        name: 'Studio Team',
        epoch: 3,
        members: [
          GroupMember(
            userId: 'alice',
            deviceId: 'alice_d1',
            role: GroupMemberRole.admin,
            joinedAt: now,
          ),
        ],
        createdBy: 'alice',
        createdAt: now,
        updatedAt: now,
      );

      final json = membership.toJson();
      final restored = GroupMembership.fromJson(json);

      expect(restored.groupId, equals('grp_123'));
      expect(restored.name, equals('Studio Team'));
      expect(restored.epoch, equals(3));
      expect(restored.members.length, equals(1));
    });

    test('13. GroupKeyDistribution serialization round-trips cleanly', () {
      final now = DateTime.now().toUtc();
      final dist = GroupKeyDistribution(
        groupId: 'grp_test',
        epoch: 1,
        sessionId: 'session_abc',
        sessionKey: 'key_xyz_123',
        senderUserId: 'alice',
        senderDeviceId: 'alice_d1',
        sentAt: now,
      );

      final encoded = dist.toEncodedString();
      final restored = GroupKeyDistribution.fromEncodedString(encoded);

      expect(restored.groupId, equals('grp_test'));
      expect(restored.epoch, equals(1));
      expect(restored.sessionId, equals('session_abc'));
      expect(restored.sessionKey, equals('key_xyz_123'));
      expect(restored.senderUserId, equals('alice'));
    });

    test('14. GroupMessageCiphertextEnvelope serialization round-trips cleanly', () {
      final envelope = GroupMessageCiphertextEnvelope(
        groupId: 'grp_001',
        epoch: 2,
        senderUserId: 'alice',
        senderDeviceId: 'alice_d1',
        sessionId: 'sess_1',
        messageIndex: 4,
        ciphertext: 'cipher_data_blob',
        clientMessageId: 'cmsg_4',
        timestamp: 1700000000000,
      );

      final encoded = envelope.toEncodedString();
      final restored = GroupMessageCiphertextEnvelope.fromEncodedString(encoded);

      expect(restored.groupId, equals('grp_001'));
      expect(restored.epoch, equals(2));
      expect(restored.senderUserId, equals('alice'));
      expect(restored.messageIndex, equals(4));
      expect(restored.ciphertext, equals('cipher_data_blob'));
    });
  });
}
