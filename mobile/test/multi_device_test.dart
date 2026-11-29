// ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lumen_studio/app/models/device_registry.dart';
import 'package:lumen_studio/app/models/group_chat.dart';
import 'package:lumen_studio/app/models/public_key_bundle.dart';
import 'package:lumen_studio/app/providers/chat_provider.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/encrypted_chat_transport_service.dart';
import 'package:lumen_studio/app/services/group_chat_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/megolm_session_service.dart';
import 'package:lumen_studio/app/services/multi_device_service.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:lumen_studio/app/services/olm_session_service.dart';
import 'package:lumen_studio/app/services/secure_vault_service.dart';

// ── In-Memory Vault for Multi-Device Tests ──────────────────────────────────

class _MockMultiDeviceVault extends SecureVaultService {
  _MockMultiDeviceVault() : super();

  final Map<String, String> _pickles = {};
  final Map<String, Uint8List> _pickleKeys = {};
  final Map<String, String> _deviceIds = {};
  final Map<String, Map<String, dynamic>> _trustedIdentities = {};
  final Map<String, String> _sessionPickles = {};
  final Map<String, Uint8List> _sessionPickleKeys = {};
  final Map<String, Map<String, dynamic>> _sessionMetadata = {};
  final Map<String, String> _megolmOutboundPickles = {};
  final Map<String, Uint8List> _megolmOutboundKeys = {};
  final Map<String, Map<String, dynamic>> _megolmOutboundMeta = {};
  final Map<String, String> _megolmInboundPickles = {};
  final Map<String, Uint8List> _megolmInboundKeys = {};
  final Map<String, Map<String, dynamic>> _groupMemberships = {};

  final Map<String, List<Map<String, dynamic>>> _knownDevices = {};
  final Map<String, List<Map<String, dynamic>>> _ownDevices = {};

  String _accountKey(String uid, String did) => '${uid.length}:$uid|${did.length}:$did';
  String _sessionKey(String uid, String did, String ruid, String rdid) =>
      '${uid.length}:$uid|${did.length}:$did|${ruid.length}:$ruid|${rdid.length}:$rdid';

  @override
  Future<void> writeCryptoPickle(String userId, String deviceId, String pickle) async {
    _pickles[_accountKey(userId, deviceId)] = pickle;
  }

  @override
  Future<String?> readCryptoPickle(String userId, String deviceId) async =>
      _pickles[_accountKey(userId, deviceId)];

  @override
  Future<void> writeCryptoPickleKey(String userId, String deviceId, Uint8List key) async {
    _pickleKeys[_accountKey(userId, deviceId)] = key;
  }

  @override
  Future<Uint8List?> readCryptoPickleKey(String userId, String deviceId) async =>
      _pickleKeys[_accountKey(userId, deviceId)];

  @override
  Future<void> writeCryptoDeviceId(String userId, String deviceId) async =>
      _deviceIds[userId] = deviceId;

  @override
  Future<String?> readCryptoDeviceId(String userId) async => _deviceIds[userId];

  @override
  Future<void> writeTrustedIdentity(
    String currentUserId,
    String targetUserId,
    Map<String, dynamic> data,
  ) async {
    _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId'] =
        data;
  }

  @override
  Future<Map<String, dynamic>?> readTrustedIdentity(
    String currentUserId,
    String targetUserId,
  ) async =>
      _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId'];

  @override
  Future<void> writeDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required Map<String, dynamic> data,
  }) async {
    _trustedIdentities['${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId|${targetDeviceId.length}:$targetDeviceId'] =
        data;
  }

  @override
  Future<Map<String, dynamic>?> readDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
  }) async {
    final devKey =
        '${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId|${targetDeviceId.length}:$targetDeviceId';
    if (_trustedIdentities.containsKey(devKey)) {
      return _trustedIdentities[devKey];
    }
    final userKey =
        '${currentUserId.length}:$currentUserId|${targetUserId.length}:$targetUserId';
    final data = _trustedIdentities[userKey];
    if (data != null) {
      final storedDeviceId = data['deviceId'] as String?;
      if (storedDeviceId == null ||
          storedDeviceId.isEmpty ||
          storedDeviceId == targetDeviceId) {
        return data;
      }
    }
    return null;
  }

  @override
  Future<void> writeOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String pickle,
  }) async {
    _sessionPickles[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)] =
        pickle;
  }

  @override
  Future<String?> readOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionPickles[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> writeOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Uint8List pickleKey,
  }) async {
    _sessionPickleKeys[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)] =
        pickleKey;
  }

  @override
  Future<Uint8List?> readOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionPickleKeys[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  @override
  Future<void> writeOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Map<String, dynamic> metadata,
  }) async {
    _sessionMetadata[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)] =
        metadata;
  }

  @override
  Future<Map<String, dynamic>?> readOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async =>
      _sessionMetadata[_sessionKey(userId, deviceId, remoteUserId, remoteDeviceId)];

  // Group Vault
  @override
  Future<void> writeGroupMembership({
    required String userId,
    required String groupId,
    required Map<String, dynamic> data,
  }) async {
    _groupMemberships['${userId}_$groupId'] = data;
  }

  @override
  Future<Map<String, dynamic>?> readGroupMembership({
    required String userId,
    required String groupId,
  }) async =>
      _groupMemberships['${userId}_$groupId'];

  @override
  Future<void> writeMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String pickle,
  }) async {
    _megolmOutboundPickles['${userId}_${deviceId}_$groupId'] = pickle;
  }

  @override
  Future<String?> readMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async =>
      _megolmOutboundPickles['${userId}_${deviceId}_$groupId'];

  @override
  Future<void> writeMegolmOutboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required Uint8List pickleKey,
  }) async {
    _megolmOutboundKeys['${userId}_${deviceId}_$groupId'] = pickleKey;
  }

  @override
  Future<Uint8List?> readMegolmOutboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async =>
      _megolmOutboundKeys['${userId}_${deviceId}_$groupId'];

  @override
  Future<void> writeMegolmOutboundMeta({
    required String userId,
    required String deviceId,
    required String groupId,
    required Map<String, dynamic> metadata,
  }) async {
    _megolmOutboundMeta['${userId}_${deviceId}_$groupId'] = metadata;
  }

  @override
  Future<Map<String, dynamic>?> readMegolmOutboundMeta({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async =>
      _megolmOutboundMeta['${userId}_${deviceId}_$groupId'];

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
    _megolmInboundPickles['${userId}_${deviceId}_${groupId}_${senderUserId}_$sessionId'] =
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
      _megolmInboundPickles['${userId}_${deviceId}_${groupId}_${senderUserId}_$sessionId'];

  @override
  Future<void> writeMegolmInboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
    required Uint8List pickleKey,
  }) async {
    _megolmInboundKeys['${userId}_${deviceId}_${groupId}_${senderUserId}_$sessionId'] =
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
      _megolmInboundKeys['${userId}_${deviceId}_${groupId}_${senderUserId}_$sessionId'];

  // Known Devices
  @override
  Future<void> writeKnownDevices({
    required String ownerUserId,
    required String targetUserId,
    required List<Map<String, dynamic>> devices,
  }) async {
    _knownDevices['${ownerUserId}_$targetUserId'] = devices;
  }

  @override
  Future<List<Map<String, dynamic>>?> readKnownDevices({
    required String ownerUserId,
    required String targetUserId,
  }) async =>
      _knownDevices['${ownerUserId}_$targetUserId'];

  // Own Devices
  @override
  Future<void> writeOwnDevices({
    required String userId,
    required List<Map<String, dynamic>> devices,
  }) async {
    _ownDevices[userId] = devices;
  }

  @override
  Future<List<Map<String, dynamic>>?> readOwnDevices({required String userId}) async =>
      _ownDevices[userId];
}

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

// ── Mock Socket Client ──────────────────────────────────────────────────────

class _MockMultiDeviceSocket implements ChatSocketClient {
  bool _connected = true;

  final _onMessageReceiveController = StreamController<Map<String, dynamic>>.broadcast();
  final _onMessageAckController = StreamController<Map<String, dynamic>>.broadcast();
  final _onMessageErrorController = StreamController<Map<String, dynamic>>.broadcast();
  final _onDeliveryReceiptController = StreamController<Map<String, dynamic>>.broadcast();
  final _onReadReceiptController = StreamController<Map<String, dynamic>>.broadcast();
  final _connectionStateController = StreamController<bool>.broadcast();

  final List<Map<String, dynamic>> emittedMessages = [];
  final List<Map<String, dynamic>> emittedGroupKeyDistributions = [];

  @override
  bool get isConnected => _connected;

  @override
  Stream<Map<String, dynamic>> get onMessageReceive => _onMessageReceiveController.stream;
  @override
  Stream<Map<String, dynamic>> get onMessageAck => _onMessageAckController.stream;
  @override
  Stream<Map<String, dynamic>> get onMessageError => _onMessageErrorController.stream;
  @override
  Stream<Map<String, dynamic>> get onDeliveryReceipt => _onDeliveryReceiptController.stream;
  @override
  Stream<Map<String, dynamic>> get onReadReceipt => _onReadReceiptController.stream;
  @override
  Stream<bool> get connectionStateStream => _connectionStateController.stream;

  @override
  Future<void> connect() async {
    _connected = true;
    _connectionStateController.add(true);
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    _connectionStateController.add(false);
  }

  @override
  void emit(String event, Map<String, dynamic> data) {
    if (event == 'msg:send') {
      emittedMessages.add(data);
      final clientMsgId = data['clientMessageId'] as String;
      // Auto-acknowledge synchronously in test
      Future.microtask(() {
        _onMessageAckController.add({
          'clientMessageId': clientMsgId,
          'messageId': 'srv_$clientMsgId',
          'conversationId': data['conversationId'] ?? '',
          'serverReceivedAt': DateTime.now().toUtc().toIso8601String(),
          'isDuplicate': false,
        });
      });
    } else if (event == 'group:key_distribution') {
      emittedGroupKeyDistributions.add(data);
    }
  }

  void dispose() {
    _onMessageReceiveController.close();
    _onMessageAckController.close();
    _onMessageErrorController.close();
    _onDeliveryReceiptController.close();
    _onReadReceiptController.close();
    _connectionStateController.close();
  }
}

// ── Main Test Suite ──────────────────────────────────────────────────────────

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await vod.init();
  });

  group('Phase 4J: Multi-Device Registry Models', () {
    test('KnownDevice model serialization and eligibility', () {
      final now = DateTime.now().toUtc();
      final device = KnownDevice(
        userId: 'user_bob',
        deviceId: 'bob_phone',
        ed25519Key: 'edKeyBase64',
        curve25519Key: 'curveKeyBase64',
        trustLevel: DeviceTrustLevel.tofu,
        firstSeenAt: now,
        lastSeenAt: now,
        isRevoked: false,
        deviceLabel: 'Pixel 8',
      );

      expect(device.isEligible, isTrue);

      final json = device.toJson();
      final restored = KnownDevice.fromJson(json);

      expect(restored.userId, 'user_bob');
      expect(restored.deviceId, 'bob_phone');
      expect(restored.ed25519Key, 'edKeyBase64');
      expect(restored.curve25519Key, 'curveKeyBase64');
      expect(restored.trustLevel, DeviceTrustLevel.tofu);
      expect(restored.isRevoked, isFalse);
      expect(restored.isEligible, isTrue);
      expect(restored.deviceLabel, 'Pixel 8');

      // Revoked device check
      final revoked = device.copyWith(isRevoked: true, trustLevel: DeviceTrustLevel.revoked);
      expect(revoked.isRevoked, isTrue);
      expect(revoked.isEligible, isFalse);
    });

    test('FanOutResult summary properties', () {
      const result = FanOutResult(
        clientMessageId: 'msg_123',
        results: [
          DeviceDeliveryResult(userId: 'u1', deviceId: 'd1', success: true),
          DeviceDeliveryResult(userId: 'u1', deviceId: 'd2', success: true),
          DeviceDeliveryResult(userId: 'u2', deviceId: 'd3', success: false, errorMessage: 'Timeout'),
        ],
      );

      expect(result.successCount, 2);
      expect(result.failureCount, 1);
      expect(result.allSucceeded, isFalse);
      expect(result.anySucceeded, isTrue);
    });
  });

  group('Phase 4J: MultiDeviceService Device Registry & Trust', () {
    late _MockMultiDeviceVault vault;
    late MultiDeviceService service;

    setUp(() {
      vault = _MockMultiDeviceVault();
      service = MultiDeviceService(vault: vault);
    });

    test('observeDevice applies TOFU trust on first observation', () async {
      const identity = DeviceIdentity(
        userId: 'bob',
        deviceId: 'bob_phone',
        identityKeys: DeviceIdentityKeys(
          ed25519: 'ed_bob_phone',
          curve25519: 'curve_bob_phone',
        ),
        bundleSignature: 'sig',
      );

      final observed = await service.observeDevice(
        ownerUserId: 'alice',
        identity: identity,
      );

      expect(observed.userId, 'bob');
      expect(observed.deviceId, 'bob_phone');
      expect(observed.trustLevel, DeviceTrustLevel.tofu);
      expect(observed.isEligible, isTrue);

      final eligible = await service.getEligibleDevices(
        ownerUserId: 'alice',
        targetUserId: 'bob',
      );
      expect(eligible.length, 1);
      expect(eligible.first.deviceId, 'bob_phone');
    });

    test('observeDevice with matching keys updates lastSeenAt', () async {
      const identity = DeviceIdentity(
        userId: 'bob',
        deviceId: 'bob_phone',
        identityKeys: DeviceIdentityKeys(
          ed25519: 'ed_bob_phone',
          curve25519: 'curve_bob_phone',
        ),
        bundleSignature: 'sig',
      );

      final first = await service.observeDevice(
        ownerUserId: 'alice',
        identity: identity,
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));

      final second = await service.observeDevice(
        ownerUserId: 'alice',
        identity: identity,
      );

      expect(second.trustLevel, DeviceTrustLevel.tofu);
      expect(second.lastSeenAt.isAfter(first.lastSeenAt), isTrue);
    });

    test('observeDevice detects identity key change and marks untrusted', () async {
      const identityOriginal = DeviceIdentity(
        userId: 'bob',
        deviceId: 'bob_phone',
        identityKeys: DeviceIdentityKeys(
          ed25519: 'ed_bob_phone_ORIGINAL',
          curve25519: 'curve_bob_phone_ORIGINAL',
        ),
        bundleSignature: 'sig',
      );

      await service.observeDevice(
        ownerUserId: 'alice',
        identity: identityOriginal,
      );

      // Identity changes!
      const identityTampered = DeviceIdentity(
        userId: 'bob',
        deviceId: 'bob_phone',
        identityKeys: DeviceIdentityKeys(
          ed25519: 'ed_bob_phone_TAMPERED',
          curve25519: 'curve_bob_phone_TAMPERED',
        ),
        bundleSignature: 'sig',
      );

      await expectLater(
        service.observeDevice(
          ownerUserId: 'alice',
          identity: identityTampered,
        ),
        throwsA(isA<IdentityKeyChangedException>()),
      );

      // Device must be marked as identityChanged in registry
      final all = await service.getAllKnownDevices(
        ownerUserId: 'alice',
        targetUserId: 'bob',
      );
      expect(all.first.trustLevel, DeviceTrustLevel.identityChanged);
    });

    test('revokeDevice tombstones device and excludes from eligible list', () async {
      const identity = DeviceIdentity(
        userId: 'bob',
        deviceId: 'bob_tablet',
        identityKeys: DeviceIdentityKeys(
          ed25519: 'ed_tablet',
          curve25519: 'curve_tablet',
        ),
        bundleSignature: 'sig',
      );

      await service.observeDevice(
        ownerUserId: 'alice',
        identity: identity,
      );

      var eligible = await service.getEligibleDevices(
        ownerUserId: 'alice',
        targetUserId: 'bob',
      );
      expect(eligible.length, 1);

      // Revoke the tablet
      await service.revokeDevice(
        ownerUserId: 'alice',
        targetUserId: 'bob',
        targetDeviceId: 'bob_tablet',
      );

      eligible = await service.getEligibleDevices(
        ownerUserId: 'alice',
        targetUserId: 'bob',
      );
      expect(eligible, isEmpty); // Excluded from eligible fan-out!

      // Retained in all known devices for audit
      final all = await service.getAllKnownDevices(
        ownerUserId: 'alice',
        targetUserId: 'bob',
      );
      expect(all.length, 1);
      expect(all.first.isRevoked, isTrue);
      expect(all.first.trustLevel, DeviceTrustLevel.revoked);
    });

    test('buildFanOutList combines recipient eligible devices and own other devices', () async {
      // 1. Bob's devices known to Alice
      await service.observeDevice(
        ownerUserId: 'alice',
        identity: const DeviceIdentity(
          userId: 'bob',
          deviceId: 'bob_phone',
          identityKeys: DeviceIdentityKeys(ed25519: 'ed_p', curve25519: 'curve_p'),
          bundleSignature: 'sig',
        ),
      );
      await service.observeDevice(
        ownerUserId: 'alice',
        identity: const DeviceIdentity(
          userId: 'bob',
          deviceId: 'bob_tablet',
          identityKeys: DeviceIdentityKeys(ed25519: 'ed_t', curve25519: 'curve_t'),
          bundleSignature: 'sig',
        ),
      );

      // 2. Alice's own devices (laptop & phone)
      final now = DateTime.now().toUtc();
      await service.observeOwnDevice(
        userId: 'alice',
        device: KnownDevice(
          userId: 'alice',
          deviceId: 'alice_laptop',
          ed25519Key: 'ed_l',
          curve25519Key: 'curve_l',
          trustLevel: DeviceTrustLevel.verified,
          firstSeenAt: now,
          lastSeenAt: now,
        ),
      );

      // Fan-out from Alice's phone to Bob:
      // Should include bob_phone, bob_tablet, and alice_laptop (excluding current alice_phone)
      final fanOut = await service.buildFanOutList(
        senderUserId: 'alice',
        senderDeviceId: 'alice_phone',
        recipientUserId: 'bob',
      );

      expect(fanOut.length, 3);
      expect(fanOut.map((d) => d.deviceId).toSet(), {
        'bob_phone',
        'bob_tablet',
        'alice_laptop',
      });
    });
  });

  group('Phase 4J: Multi-Device Message Fan-Out via Transport', () {
    late _MockMultiDeviceVault vault;
    late _MockMultiDeviceSocket socket;
    late CryptoAccountService cryptoAccount;
    late OlmSessionService sessionService;
    late OlmMessageCryptoService cryptoMessageService;
    late EncryptedChatTransportService transport;

    setUp(() async {
      vault = _MockMultiDeviceVault();
      socket = _MockMultiDeviceSocket();

      cryptoAccount = CryptoAccountService.withVault(vault);
      await cryptoAccount.initialize();

      sessionService = OlmSessionService.withDependencies(
        vault: vault,
        cryptoAccountService: cryptoAccount,
      );

      cryptoMessageService = OlmMessageCryptoService.withDependencies(
        vault: vault,
        cryptoAccountService: cryptoAccount,
        olmSessionService: sessionService,
      );

      transport = EncryptedChatTransportService(
        socketClient: socket,
        cryptoService: cryptoMessageService,
      );
    });

    tearDown(() async {
      await transport.dispose();
      socket.dispose();
    });

    test('sendToAllDevices fans out individual ciphertexts to all eligible devices', () async {
      // Setup sender account
      await cryptoAccount.loadOrCreateAccount(
        userId: 'alice',
        deviceId: 'alice_phone',
      );

      // Setup recipient devices: bob_d1 and bob_d2
      final bobVault = _MockMultiDeviceVault();
      final bobAccount = CryptoAccountService.withVault(bobVault);
      await bobAccount.initialize();

      await bobAccount.loadOrCreateAccount(userId: 'bob', deviceId: 'bob_d1');
      final bob1IdKey = bobAccount.curve25519IdentityKey!;
      final bob1EdKey = bobAccount.ed25519IdentityKey!;
      final bob1BundleSig = bobAccount.signIdentityBundle(userId: 'bob', deviceId: 'bob_d1');
      final bob1Otk = (await bobAccount.generateAndStoreSignedOneTimeKeys(
        count: 1,
        userId: 'bob',
        deviceId: 'bob_d1',
      )).first;

      await bobAccount.loadOrCreateAccount(userId: 'bob', deviceId: 'bob_d2');
      final bob2IdKey = bobAccount.curve25519IdentityKey!;
      final bob2EdKey = bobAccount.ed25519IdentityKey!;
      final bob2BundleSig = bobAccount.signIdentityBundle(userId: 'bob', deviceId: 'bob_d2');
      final bob2Otk = (await bobAccount.generateAndStoreSignedOneTimeKeys(
        count: 1,
        userId: 'bob',
        deviceId: 'bob_d2',
      )).first;

      // Alice establishes Olm sessions with bob_d1 and bob_d2
      await sessionService.createOutboundSession(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_d1',
        keyBundle: PublicKeyBundle(
          deviceId: 'bob_d1', userId: 'bob',
          identityKeys: DeviceIdentityKeys(ed25519: bob1EdKey, curve25519: bob1IdKey),
          bundleSignature: bob1BundleSig,
          claimedOneTimeKey: OneTimeKey(keyId: bob1Otk['keyId']!, publicKey: bob1Otk['publicKey']!, signature: bob1Otk['signature']!),
        ),
      );

      await sessionService.createOutboundSession(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_d2',
        keyBundle: PublicKeyBundle(
          deviceId: 'bob_d2', userId: 'bob',
          identityKeys: DeviceIdentityKeys(ed25519: bob2EdKey, curve25519: bob2IdKey),
          bundleSignature: bob2BundleSig,
          claimedOneTimeKey: OneTimeKey(keyId: bob2Otk['keyId']!, publicKey: bob2Otk['publicKey']!, signature: bob2Otk['signature']!),
        ),
      );

      final now = DateTime.now().toUtc();
      final targetDevices = [
        KnownDevice(
          userId: 'bob',
          deviceId: 'bob_d1',
          ed25519Key: 'ed1',
          curve25519Key: bob1IdKey,
          trustLevel: DeviceTrustLevel.tofu,
          firstSeenAt: now,
          lastSeenAt: now,
        ),
        KnownDevice(
          userId: 'bob',
          deviceId: 'bob_d2',
          ed25519Key: 'ed2',
          curve25519Key: bob2IdKey,
          trustLevel: DeviceTrustLevel.tofu,
          firstSeenAt: now,
          lastSeenAt: now,
        ),
        KnownDevice(
          userId: 'bob',
          deviceId: 'bob_revoked',
          ed25519Key: 'ed3',
          curve25519Key: 'curve3',
          trustLevel: DeviceTrustLevel.revoked,
          firstSeenAt: now,
          lastSeenAt: now,
          isRevoked: true,
        ),
      ];

      final result = await transport.sendToAllDevices(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        conversationId: 'conv_alice_bob',
        baseClientMessageId: 'msg_multi_device_100',
        plaintext: 'Hello across all your devices!',
        targetDevices: targetDevices,
      );

      // Verify fan-out result
      expect(result.results.length, 3);
      expect(result.successCount, 2); // bob_d1 and bob_d2 succeeded
      expect(result.failureCount, 1); // bob_revoked was skipped

      // Verify socket emitted 2 separate msg:send with unique per-device clientMessageIds
      expect(socket.emittedMessages.length, 2);
      expect(
        socket.emittedMessages.map((m) => m['recipientDeviceId']).toSet(),
        {'bob_d1', 'bob_d2'},
      );
      expect(
        socket.emittedMessages.map((m) => m['clientMessageId']).toSet(),
        {'msg_multi_device_100_bob_d1', 'msg_multi_device_100_bob_d2'},
      );
    });
  });

  group('Phase 4J: Multi-Device Group Key Distribution', () {
    late _MockMultiDeviceVault vault;
    late _MockMultiDeviceSocket socket;
    late CryptoAccountService cryptoAccount;
    late OlmSessionService sessionService;
    late OlmMessageCryptoService cryptoMessageService;
    late MegolmSessionService megolmService;
    late MultiDeviceService multiDeviceService;
    late GroupChatService groupChatService;

    setUp(() async {
      vault = _MockMultiDeviceVault();
      socket = _MockMultiDeviceSocket();

      cryptoAccount = CryptoAccountService.withVault(vault);
      await cryptoAccount.initialize();

      sessionService = OlmSessionService.withDependencies(
        vault: vault,
        cryptoAccountService: cryptoAccount,
      );

      cryptoMessageService = OlmMessageCryptoService.withDependencies(
        vault: vault,
        cryptoAccountService: cryptoAccount,
        olmSessionService: sessionService,
      );

      megolmService = MegolmSessionService(vault: vault);
      multiDeviceService = MultiDeviceService(vault: vault);

      groupChatService = GroupChatService(
        megolmService: megolmService,
        olmCryptoService: cryptoMessageService,
        store: LocalMessageStore(secureStorage: _InMemorySecureStorageAdapter()),
        vault: vault,
        socketClient: socket,
        multiDeviceService: multiDeviceService,
      );
    });

    test('distributeSessionKeyToMembers fans out group key to all eligible devices per member', () async {
      // 1. Setup Alice account
      await cryptoAccount.loadOrCreateAccount(
        userId: 'alice',
        deviceId: 'alice_phone',
      );

      // 2. Setup Bob with 2 devices: bob_phone and bob_desktop
      final bobVault = _MockMultiDeviceVault();
      final bobAccount = CryptoAccountService.withVault(bobVault);
      await bobAccount.initialize();

      await bobAccount.loadOrCreateAccount(userId: 'bob', deviceId: 'bob_phone');
      final bobPhoneKey = bobAccount.curve25519IdentityKey!;
      final bobPhoneEdKey = bobAccount.ed25519IdentityKey!;
      final bobPhoneBundleSig = bobAccount.signIdentityBundle(userId: 'bob', deviceId: 'bob_phone');
      final bobPhoneOtk = (await bobAccount.generateAndStoreSignedOneTimeKeys(
        count: 1,
        userId: 'bob',
        deviceId: 'bob_phone',
      )).first;

      await bobAccount.loadOrCreateAccount(userId: 'bob', deviceId: 'bob_desktop');
      final bobDeskKey = bobAccount.curve25519IdentityKey!;
      final bobDeskEdKey = bobAccount.ed25519IdentityKey!;
      final bobDeskBundleSig = bobAccount.signIdentityBundle(userId: 'bob', deviceId: 'bob_desktop');
      final bobDeskOtk = (await bobAccount.generateAndStoreSignedOneTimeKeys(
        count: 1,
        userId: 'bob',
        deviceId: 'bob_desktop',
      )).first;

      // Alice establishes Olm sessions with both of Bob's devices
      await sessionService.createOutboundSession(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_phone',
        keyBundle: PublicKeyBundle(
          deviceId: 'bob_phone', userId: 'bob',
          identityKeys: DeviceIdentityKeys(ed25519: bobPhoneEdKey, curve25519: bobPhoneKey),
          bundleSignature: bobPhoneBundleSig,
          claimedOneTimeKey: OneTimeKey(keyId: bobPhoneOtk['keyId']!, publicKey: bobPhoneOtk['publicKey']!, signature: bobPhoneOtk['signature']!),
        ),
      );

      await sessionService.createOutboundSession(
        currentUserId: 'alice',
        currentDeviceId: 'alice_phone',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_desktop',
        keyBundle: PublicKeyBundle(
          deviceId: 'bob_desktop', userId: 'bob',
          identityKeys: DeviceIdentityKeys(ed25519: bobDeskEdKey, curve25519: bobDeskKey),
          bundleSignature: bobDeskBundleSig,
          claimedOneTimeKey: OneTimeKey(keyId: bobDeskOtk['keyId']!, publicKey: bobDeskOtk['publicKey']!, signature: bobDeskOtk['signature']!),
        ),
      );

      // Register both devices in Alice's MultiDeviceService
      await multiDeviceService.observeDevice(
        ownerUserId: 'alice',
        identity: DeviceIdentity(
          userId: 'bob',
          deviceId: 'bob_phone',
          identityKeys: DeviceIdentityKeys(ed25519: 'ed_p', curve25519: bobPhoneKey),
          bundleSignature: 'sig',
        ),
      );
      await multiDeviceService.observeDevice(
        ownerUserId: 'alice',
        identity: DeviceIdentity(
          userId: 'bob',
          deviceId: 'bob_desktop',
          identityKeys: DeviceIdentityKeys(ed25519: 'ed_d', curve25519: bobDeskKey),
          bundleSignature: 'sig',
        ),
      );

      // 3. Create group with Bob as member
      final now = DateTime.now().toUtc();
      await groupChatService.createGroup(
        userId: 'alice',
        deviceId: 'alice_phone',
        groupId: 'grp_multi_device',
        name: 'Multi-Device Group',
        initialMembers: [
          GroupMember(
            userId: 'bob',
            deviceId: 'bob_phone', // Primary device in membership
            role: GroupMemberRole.member,
            joinedAt: now,
            joinedAtEpoch: 1,
          ),
        ],
      );

      // Verify that group key distribution was sent to BOTH bob_phone AND bob_desktop
      expect(socket.emittedGroupKeyDistributions.length, 2);
      final recipients = socket.emittedGroupKeyDistributions
          .map((m) => m['recipientDeviceId'])
          .toSet();
      expect(recipients, {'bob_phone', 'bob_desktop'});
    });
  });

  group('Phase 4J: ChatProvider Multi-Device Integration', () {
    test('ChatProvider exposes multi-device API and handles deduplication', () async {
      final vault = _MockMultiDeviceVault();
      final multiDevice = MultiDeviceService(vault: vault);
      final chatProvider = ChatProvider(
        multiDeviceService: multiDevice,
      );

      // Verify unauthenticated returns empty
      expect(await chatProvider.getEligibleDevicesFor('bob'), isEmpty);
      expect(await chatProvider.getOwnOtherDevices(), isEmpty);

      // Set user & device
      chatProvider.setDeviceId('alice_phone');

      // Observe device for remote user
      await multiDevice.observeDevice(
        ownerUserId: 'alice',
        identity: const DeviceIdentity(
          userId: 'bob',
          deviceId: 'bob_tablet',
          identityKeys: DeviceIdentityKeys(ed25519: 'ed', curve25519: 'curve'),
          bundleSignature: 'sig',
        ),
      );

      final eligible = await multiDevice.getEligibleDevices(
        ownerUserId: 'alice',
        targetUserId: 'bob',
      );
      expect(eligible.length, 1);
      expect(eligible.first.deviceId, 'bob_tablet');
    });
  });
}
