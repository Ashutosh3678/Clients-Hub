// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

/// Role of a participant within an E2EE group.
enum GroupMemberRole {
  admin,
  member,
}

/// A member participant in an E2EE group.
class GroupMember {
  const GroupMember({
    required this.userId,
    required this.deviceId,
    required this.role,
    required this.joinedAt,
    this.joinedAtEpoch = 0,
  });

  final String userId;
  final String deviceId;
  final GroupMemberRole role;
  final DateTime joinedAt;
  final int joinedAtEpoch;

  bool get isAdmin => role == GroupMemberRole.admin;

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'deviceId': deviceId,
        'role': role.name,
        'joinedAt': joinedAt.toUtc().toIso8601String(),
        'joinedAtEpoch': joinedAtEpoch,
      };

  factory GroupMember.fromJson(Map<String, dynamic> json) {
    return GroupMember(
      userId: json['userId'] as String? ?? '',
      deviceId: json['deviceId'] as String? ?? '',
      role: json['role'] == 'admin'
          ? GroupMemberRole.admin
          : GroupMemberRole.member,
      joinedAt: DateTime.parse(json['joinedAt'] as String).toUtc(),
      joinedAtEpoch: json['joinedAtEpoch'] as int? ?? 0,
    );
  }
}

/// Authoritative group state, including membership list and epoch version.
///
/// Security invariant:
/// - [epoch] increments on every membership mutation (member added or removed).
/// - An epoch change requires the sender to rotate their outbound Megolm session
///   to ensure Forward Secrecy (removed members cannot decrypt new messages).
class GroupMembership {
  const GroupMembership({
    required this.groupId,
    required this.name,
    required this.epoch,
    required this.members,
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  final String groupId;
  final String name;
  final int epoch;
  final List<GroupMember> members;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  bool hasMember(String userId, [String? deviceId]) {
    return members.any((m) =>
        m.userId == userId && (deviceId == null || m.deviceId == deviceId));
  }

  GroupMember? getMember(String userId, [String? deviceId]) {
    try {
      return members.firstWhere((m) =>
          m.userId == userId && (deviceId == null || m.deviceId == deviceId));
    } catch (_) {
      return null;
    }
  }

  /// Returns a new GroupMembership with an added member and incremented epoch.
  GroupMembership addMember(GroupMember member) {
    final updated = List<GroupMember>.from(members)
      ..removeWhere((m) =>
          m.userId == member.userId && m.deviceId == member.deviceId);
    updated.add(member);
    return GroupMembership(
      groupId: groupId,
      name: name,
      epoch: epoch + 1,
      members: List.unmodifiable(updated),
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  /// Returns a new GroupMembership with a removed member and incremented epoch.
  GroupMembership removeMember(String userId, [String? deviceId]) {
    final updated = List<GroupMember>.from(members)
      ..removeWhere((m) =>
          m.userId == userId && (deviceId == null || m.deviceId == deviceId));
    return GroupMembership(
      groupId: groupId,
      name: name,
      epoch: epoch + 1,
      members: List.unmodifiable(updated),
      createdBy: createdBy,
      createdAt: createdAt,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toJson() => {
        'groupId': groupId,
        'name': name,
        'epoch': epoch,
        'members': members.map((m) => m.toJson()).toList(),
        'createdBy': createdBy,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
      };

  factory GroupMembership.fromJson(Map<String, dynamic> json) {
    final membersRaw = json['members'] as List<dynamic>? ?? const [];
    return GroupMembership(
      groupId: json['groupId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      epoch: json['epoch'] as int? ?? 0,
      members: membersRaw
          .map((m) => GroupMember.fromJson(m as Map<String, dynamic>))
          .toList(),
      createdBy: json['createdBy'] as String? ?? '',
      createdAt: DateTime.parse(json['createdAt'] as String).toUtc(),
      updatedAt: DateTime.parse(json['updatedAt'] as String).toUtc(),
    );
  }
}

/// Out-of-band group key distribution payload.
///
/// Encrypted individually to each eligible group member device via 1:1 Olm
/// (`OlmMessageCryptoService`). Never sent to backend unencrypted.
class GroupKeyDistribution {
  const GroupKeyDistribution({
    required this.groupId,
    required this.epoch,
    required this.sessionId,
    required this.sessionKey,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.sentAt,
  });

  static const String messageType = 'clientshub_group_key_v1';

  final String groupId;
  final int epoch;
  final String sessionId;
  final String sessionKey;
  final String senderUserId;
  final String senderDeviceId;
  final DateTime sentAt;

  Map<String, dynamic> toJson() => {
        'type': messageType,
        'groupId': groupId,
        'epoch': epoch,
        'sessionId': sessionId,
        'sessionKey': sessionKey,
        'senderUserId': senderUserId,
        'senderDeviceId': senderDeviceId,
        'sentAt': sentAt.toUtc().toIso8601String(),
      };

  String toEncodedString() => jsonEncode(toJson());

  factory GroupKeyDistribution.fromJson(Map<String, dynamic> json) {
    if (json['type'] != messageType) {
      throw FormatException('Invalid GroupKeyDistribution type: ${json['type']}');
    }
    return GroupKeyDistribution(
      groupId: json['groupId'] as String? ?? '',
      epoch: json['epoch'] as int? ?? 0,
      sessionId: json['sessionId'] as String? ?? '',
      sessionKey: json['sessionKey'] as String? ?? '',
      senderUserId: json['senderUserId'] as String? ?? '',
      senderDeviceId: json['senderDeviceId'] as String? ?? '',
      sentAt: DateTime.parse(json['sentAt'] as String).toUtc(),
    );
  }

  factory GroupKeyDistribution.fromEncodedString(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return GroupKeyDistribution.fromJson(decoded);
  }
}

/// Exact Megolm ciphertext envelope for a group message.
class GroupMessageCiphertextEnvelope {
  const GroupMessageCiphertextEnvelope({
    required this.groupId,
    required this.epoch,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.sessionId,
    required this.messageIndex,
    required this.ciphertext,
    required this.clientMessageId,
    required this.timestamp,
  });

  static const String envelopeType = 'clientshub_megolm_v1';

  final String groupId;
  final int epoch;
  final String senderUserId;
  final String senderDeviceId;
  final String sessionId;
  final int messageIndex;
  final String ciphertext;
  final String clientMessageId;
  final int timestamp;

  Map<String, dynamic> toJson() => {
        'type': envelopeType,
        'groupId': groupId,
        'epoch': epoch,
        'senderUserId': senderUserId,
        'senderDeviceId': senderDeviceId,
        'sessionId': sessionId,
        'messageIndex': messageIndex,
        'ciphertext': ciphertext,
        'clientMessageId': clientMessageId,
        'timestamp': timestamp,
      };

  String toEncodedString() => jsonEncode(toJson());

  factory GroupMessageCiphertextEnvelope.fromJson(Map<String, dynamic> json) {
    return GroupMessageCiphertextEnvelope(
      groupId: json['groupId'] as String? ?? '',
      epoch: json['epoch'] as int? ?? 0,
      senderUserId: json['senderUserId'] as String? ?? '',
      senderDeviceId: json['senderDeviceId'] as String? ?? '',
      sessionId: json['sessionId'] as String? ?? '',
      messageIndex: json['messageIndex'] as int? ?? 0,
      ciphertext: json['ciphertext'] as String? ?? '',
      clientMessageId: json['clientMessageId'] as String? ?? '',
      timestamp: json['timestamp'] as int? ?? 0,
    );
  }

  factory GroupMessageCiphertextEnvelope.fromEncodedString(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return GroupMessageCiphertextEnvelope.fromJson(decoded);
  }
}
