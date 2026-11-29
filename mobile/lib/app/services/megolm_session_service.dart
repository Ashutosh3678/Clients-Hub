// ignore_for_file: depend_on_referenced_packages

import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:vodozemac/vodozemac.dart';

import '../models/group_chat.dart';
import 'secure_vault_service.dart';

/// Exception thrown for Megolm group crypto or session failures.
class MegolmSessionException implements Exception {
  const MegolmSessionException(this.message);
  final String message;
  @override
  String toString() => 'MegolmSessionException: $message';
}

/// Thrown when a sender is not an authorized member of the group.
class UnauthorizedGroupSenderException extends MegolmSessionException {
  const UnauthorizedGroupSenderException(super.message);
}

/// Thrown when a duplicate/replayed group message index is detected.
class ReplayAttackException extends MegolmSessionException {
  const ReplayAttackException(super.message);
}

/// Phase 4I — Native Megolm Group Session Service.
///
/// Responsibilities:
/// - Manages native Vodozemac Megolm outbound ([GroupSession]) and inbound ([InboundGroupSession]) sessions.
/// - Encrypts group messages using outbound sessions.
/// - Decrypts group messages using inbound sessions matching the sender's sessionId.
/// - Manages session rotation upon membership modifications (forward secrecy).
/// - Enforces context validation: group ID, sender user/device, epoch, and membership verification.
/// - Performs message index replay protection.
/// - Encrypts session pickles at rest in [SecureVaultService] with random 32-byte keys.
class MegolmSessionService {
  MegolmSessionService({SecureVaultService? vault})
      : _vault = vault ?? SecureVaultService.instance;

  static final MegolmSessionService instance = MegolmSessionService();

  final SecureVaultService _vault;

  // In-memory active session caches
  // key: ${userId}_${deviceId}_${groupId}
  final Map<String, ({GroupSession session, int epoch, String sessionKey})> _outboundSessions = {};

  // key: ${userId}_${deviceId}_${groupId}_${senderUserId}_${sessionId}
  final Map<String, InboundGroupSession> _inboundSessions = {};

  // Seen message indices per sender session: key -> Set<int>
  final Map<String, Set<int>> _seenMessageIndices = {};

  String _outboundKey(String u, String d, String g) => '$u|$d|$g';
  String _inboundKey(String u, String d, String g, String sUser, String sid) =>
      '$u|$d|$g|$sUser|$sid';

  Uint8List _generateRandom32Bytes() {
    final random = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => random.nextInt(256)));
  }

  // ── Outbound Session Management ────────────────────────────────────────────

  /// Returns the current active outbound session for this device in [groupId].
  /// Loads from vault if available, or creates a new one.
  Future<({GroupSession session, int epoch, String sessionKey})> getOrCreateOutboundSession({
    required String userId,
    required String deviceId,
    required String groupId,
    required int currentEpoch,
  }) async {
    final memKey = _outboundKey(userId, deviceId, groupId);
    if (_outboundSessions.containsKey(memKey)) {
      final cached = _outboundSessions[memKey]!;
      // If epoch changed, rotate automatically
      if (cached.epoch == currentEpoch) {
        return cached;
      }
    }

    // Attempt restoring from secure vault
    final pickle = await _vault.readMegolmOutboundPickle(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );
    final pickleKey = await _vault.readMegolmOutboundPickleKey(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );
    final meta = await _vault.readMegolmOutboundMeta(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );

    if (pickle != null && pickleKey != null && meta != null) {
      final storedEpoch = meta['epoch'] as int? ?? 0;
      final storedKey = meta['sessionKey'] as String?;
      if (storedEpoch == currentEpoch && storedKey != null) {
        try {
          final session = GroupSession.fromPickleEncrypted(
            pickle: pickle,
            pickleKey: pickleKey,
          );
          final entry = (session: session, epoch: storedEpoch, sessionKey: storedKey);
          _outboundSessions[memKey] = entry;
          return entry;
        } catch (e) {
          debugPrint('[MegolmSessionService] Failed to restore outbound session: $e');
        }
      }
    }

    // Create fresh outbound session
    return _createNewOutboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      epoch: currentEpoch,
    );
  }

  /// Explicitly rotates the outbound session (e.g. on member removal or epoch bump).
  ///
  /// Security invariant: Forward Secrecy.
  /// The old session is discarded, preventing removed members from decrypting future messages.
  Future<({GroupSession session, int epoch, String sessionKey})> rotateOutboundSession({
    required String userId,
    required String deviceId,
    required String groupId,
    required int newEpoch,
  }) async {
    return _createNewOutboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      epoch: newEpoch,
    );
  }

  Future<({GroupSession session, int epoch, String sessionKey})> _createNewOutboundSession({
    required String userId,
    required String deviceId,
    required String groupId,
    required int epoch,
  }) async {
    final session = GroupSession();
    final initialSessionKey = session.sessionKey;
    final pickleKey = _generateRandom32Bytes();
    final pickle = session.toPickleEncrypted(pickleKey);

    await _vault.writeMegolmOutboundPickle(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      pickle: pickle,
    );
    await _vault.writeMegolmOutboundPickleKey(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      pickleKey: pickleKey,
    );
    await _vault.writeMegolmOutboundMeta(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      metadata: {
        'sessionId': session.sessionId,
        'sessionKey': initialSessionKey,
        'epoch': epoch,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      },
    );

    final entry = (session: session, epoch: epoch, sessionKey: initialSessionKey);
    _outboundSessions[_outboundKey(userId, deviceId, groupId)] = entry;

    // Self-import: the creator can also decrypt their own messages via inbound session
    await importInboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      senderUserId: userId,
      senderDeviceId: deviceId,
      epoch: epoch,
      sessionId: session.sessionId,
      sessionKey: initialSessionKey,
    );

    return entry;
  }

  // ── Inbound Session Management ─────────────────────────────────────────────

  /// Imports a session key distributed by a group member via Olm.
  Future<InboundGroupSession> importInboundSession({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String senderDeviceId,
    required int epoch,
    required String sessionId,
    required String sessionKey,
  }) async {
    final inbound = InboundGroupSession(sessionKey);
    final pickleKey = _generateRandom32Bytes();
    final pickle = inbound.toPickleEncrypted(pickleKey);

    await _vault.writeMegolmInboundPickle(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      senderUserId: senderUserId,
      sessionId: sessionId,
      pickle: pickle,
    );
    await _vault.writeMegolmInboundPickleKey(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      senderUserId: senderUserId,
      sessionId: sessionId,
      pickleKey: pickleKey,
    );

    final memKey = _inboundKey(userId, deviceId, groupId, senderUserId, sessionId);
    _inboundSessions[memKey] = inbound;
    return inbound;
  }

  /// Retrieves an existing inbound group session from cache or vault.
  Future<InboundGroupSession?> getInboundSession({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) async {
    final memKey = _inboundKey(userId, deviceId, groupId, senderUserId, sessionId);
    if (_inboundSessions.containsKey(memKey)) {
      return _inboundSessions[memKey];
    }

    final pickle = await _vault.readMegolmInboundPickle(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      senderUserId: senderUserId,
      sessionId: sessionId,
    );
    final pickleKey = await _vault.readMegolmInboundPickleKey(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      senderUserId: senderUserId,
      sessionId: sessionId,
    );

    if (pickle == null || pickleKey == null) return null;

    try {
      final session = InboundGroupSession.fromPickleEncrypted(
        pickle: pickle,
        pickleKey: pickleKey,
      );
      _inboundSessions[memKey] = session;
      return session;
    } catch (e) {
      debugPrint('[MegolmSessionService] Failed to restore inbound session: $e');
      return null;
    }
  }

  // ── Group Message Encryption ───────────────────────────────────────────────

  /// Encrypts a message to the group using the sender's outbound Megolm session.
  Future<GroupMessageCiphertextEnvelope> encryptGroupMessage({
    required String userId,
    required String deviceId,
    required String groupId,
    required int epoch,
    required String plaintext,
    required String clientMessageId,
  }) async {
    final outbound = await getOrCreateOutboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
      currentEpoch: epoch,
    );

    final messageIndex = outbound.session.messageIndex;
    final ciphertext = outbound.session.encrypt(plaintext);

    // Update persisted outbound pickle to record advanced ratchet index
    final pickleKey = await _vault.readMegolmOutboundPickleKey(
      userId: userId,
      deviceId: deviceId,
      groupId: groupId,
    );
    if (pickleKey != null) {
      final updatedPickle = outbound.session.toPickleEncrypted(pickleKey);
      await _vault.writeMegolmOutboundPickle(
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        pickle: updatedPickle,
      );
    }

    return GroupMessageCiphertextEnvelope(
      groupId: groupId,
      epoch: outbound.epoch,
      senderUserId: userId,
      senderDeviceId: deviceId,
      sessionId: outbound.session.sessionId,
      messageIndex: messageIndex,
      ciphertext: ciphertext,
      clientMessageId: clientMessageId,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
  }

  // ── Group Message Decryption & Context Validation ──────────────────────────

  /// Decrypts a received Megolm group message after rigorous context validation.
  ///
  /// Validation steps:
  /// 1. Group membership: [senderUserId] must be an active member in [membership].
  /// 2. Epoch validation: Message epoch must be >= member's [joinedAtEpoch].
  /// 3. Replay protection: Check that [messageIndex] has not been seen for this session.
  /// 4. Inbound session lookup: Matching inbound session for [sessionId].
  /// 5. Decrypt using native Megolm engine.
  Future<String> decryptGroupMessage({
    required String userId,
    required String deviceId,
    required GroupMessageCiphertextEnvelope envelope,
    required GroupMembership membership,
  }) async {
    // 1. Group ID context validation
    if (envelope.groupId != membership.groupId) {
      throw MegolmSessionException(
        'Group ID mismatch: envelope specifies ${envelope.groupId}, but context is ${membership.groupId}',
      );
    }

    // 2. Sender membership validation
    final member = membership.getMember(envelope.senderUserId, envelope.senderDeviceId);
    if (member == null) {
      throw UnauthorizedGroupSenderException(
        'Sender ${envelope.senderUserId} (${envelope.senderDeviceId}) is not a member of group ${membership.groupId}.',
      );
    }

    // 3. Epoch validation
    if (envelope.epoch < member.joinedAtEpoch) {
      throw MegolmSessionException(
        'Message epoch ${envelope.epoch} precedes sender join epoch ${member.joinedAtEpoch}.',
      );
    }

    // 4. Replay protection
    final replayKey =
        '${envelope.groupId}|${envelope.senderUserId}|${envelope.sessionId}';
    final seen = _seenMessageIndices.putIfAbsent(replayKey, () => <int>{});
    if (seen.contains(envelope.messageIndex)) {
      throw ReplayAttackException(
        'Duplicate message index ${envelope.messageIndex} detected for session ${envelope.sessionId}. Replay attack prevented.',
      );
    }

    // 5. Inbound session retrieval
    final inbound = await getInboundSession(
      userId: userId,
      deviceId: deviceId,
      groupId: envelope.groupId,
      senderUserId: envelope.senderUserId,
      sessionId: envelope.sessionId,
    );

    if (inbound == null) {
      throw MegolmSessionException(
        'Missing inbound Megolm session for sessionId=${envelope.sessionId} from ${envelope.senderUserId}.',
      );
    }

    // 6. Decrypt
    final result = inbound.decrypt(envelope.ciphertext);
    seen.add(envelope.messageIndex);

    // 7. Persist updated inbound session ratchet
    final pickleKey = await _vault.readMegolmInboundPickleKey(
      userId: userId,
      deviceId: deviceId,
      groupId: envelope.groupId,
      senderUserId: envelope.senderUserId,
      sessionId: envelope.sessionId,
    );
    if (pickleKey != null) {
      final updatedPickle = inbound.toPickleEncrypted(pickleKey);
      await _vault.writeMegolmInboundPickle(
        userId: userId,
        deviceId: deviceId,
        groupId: envelope.groupId,
        senderUserId: envelope.senderUserId,
        sessionId: envelope.sessionId,
        pickle: updatedPickle,
      );
    }

    return result.plaintext;
  }

  /// Wipes all in-memory Megolm cached state on logout.
  void clearInMemoryState() {
    _outboundSessions.clear();
    _inboundSessions.clear();
    _seenMessageIndices.clear();
  }
}
