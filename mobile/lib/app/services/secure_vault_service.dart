import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/user.dart';

/// Production-grade hardware-backed encrypted storage vault.
/// Uses Android Keystore (EncryptedSharedPreferences) and iOS Keychain.
class SecureVaultService {
  SecureVaultService({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(
                resetOnError: true,
              ),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock,
              ),
            );

  static final SecureVaultService instance = SecureVaultService();

  final FlutterSecureStorage _storage;

  // Keys
  static const String _keyToken = 'sec_lumen_auth_token';
  static const String _keyUser = 'sec_lumen_user_profile';
  static const String _keyLogoPrefix = 'sec_lumen_logo_';

  // Legacy plaintext SharedPreferences keys for one-time seamless migration
  static const String _legacyKeyToken = 'lumen_auth_token';
  static const String _legacyKeyUser = 'lumen_cached_user';
  static const String _legacyKeyLogoPrefix = 'lumen_cached_studio_logo_';

  /// Performs a transparent one-time migration from legacy unencrypted
  /// SharedPreferences into the hardware-encrypted vault.
  Future<void> migrateLegacyStorage(SharedPreferences prefs) async {
    try {
      // 1. Migrate token
      final legacyToken = prefs.getString(_legacyKeyToken);
      if (legacyToken != null && legacyToken.isNotEmpty) {
        final existingSecToken = await readToken();
        if (existingSecToken == null || existingSecToken.isEmpty) {
          await writeToken(legacyToken);
        }
        await prefs.remove(_legacyKeyToken);
      }

      // 2. Migrate cached user
      final legacyUserJson = prefs.getString(_legacyKeyUser);
      if (legacyUserJson != null && legacyUserJson.isNotEmpty) {
        final existingSecUser = await readUser();
        if (existingSecUser == null) {
          try {
            final parsed = jsonDecode(legacyUserJson) as Map<String, dynamic>;
            await writeUser(User.fromJson(parsed));
          } catch (_) {}
        }
        await prefs.remove(_legacyKeyUser);
      }

      // 3. Migrate cached studio logos
      final keys = prefs.getKeys();
      for (final key in keys) {
        if (key.startsWith(_legacyKeyLogoPrefix)) {
          final logoVal = prefs.getString(key);
          final idStr = key.replaceFirst(_legacyKeyLogoPrefix, '');
          if (idStr.isNotEmpty && logoVal != null && logoVal.isNotEmpty) {
            await writeStudioLogo(idStr, logoVal);
          }
          await prefs.remove(key);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Legacy migration notice: $e');
      }
    }
  }

  // --- Auth Token ---

  Future<void> writeToken(String token) async {
    try {
      await _storage.write(key: _keyToken, value: token);
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to write token: $e');
    }
  }

  Future<String?> readToken() async {
    try {
      return await _storage.read(key: _keyToken);
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to read token: $e');
      return null;
    }
  }

  Future<void> deleteToken() async {
    try {
      await _storage.delete(key: _keyToken);
    } catch (_) {}
  }

  // --- User Profile ---

  Future<void> writeUser(User user) async {
    try {
      final jsonStr = jsonEncode(user.toJson());
      await _storage.write(key: _keyUser, value: jsonStr);
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to write user: $e');
    }
  }

  Future<User?> readUser() async {
    try {
      final raw = await _storage.read(key: _keyUser);
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return User.fromJson(map);
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to read user: $e');
      return null;
    }
  }

  Future<void> deleteUser() async {
    try {
      await _storage.delete(key: _keyUser);
    } catch (_) {}
  }

  // --- Studio Logo ---

  Future<void> writeStudioLogo(String userId, String logoUrl) async {
    try {
      if (logoUrl.isEmpty) {
        await _storage.delete(key: '$_keyLogoPrefix$userId');
      } else {
        await _storage.write(key: '$_keyLogoPrefix$userId', value: logoUrl);
      }
    } catch (_) {}
  }

  Future<String?> readStudioLogo(String userId) async {
    try {
      return await _storage.read(key: '$_keyLogoPrefix$userId');
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteStudioLogo(String userId) async {
    try {
      await _storage.delete(key: '$_keyLogoPrefix$userId');
    } catch (_) {}
  }

  // --- Wipe Session ---

  Future<void> clearAllSessionData() async {
    // Only the signed-in session. deleteAll() also erases every account's
    // encryption keys and chat text, which live in this same secure store.
    // After that wipe the other photographer can no longer decrypt messages,
    // and this account's sent text disappears from the thread.
    await deleteToken();
    await deleteUser();
  }

  // ── E2EE Crypto Storage ────────────────────────────────────────────────────
  // Keys are namespaced per (userId, deviceId) so different users on the same
  // device cannot access each other's cryptographic identities.

  static const String _keyCryptoPicklePrefix = 'sec_e2ee_account_pickle_';
  static const String _keyCryptoPickleKeyPrefix = 'sec_e2ee_pickle_key_';
  static const String _keyCryptoDeviceIdPrefix = 'sec_e2ee_device_id_';

  // --- Encrypted Pickle (Olm Account) ---

  Future<void> writeCryptoPickle(
      String userId, String deviceId, String pickle) async {
    try {
      await _storage.write(
        key: '$_keyCryptoPicklePrefix${userId}_$deviceId',
        value: pickle,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write crypto pickle: $e');
      }
      rethrow;
    }
  }

  Future<String?> readCryptoPickle(String userId, String deviceId) async {
    try {
      return await _storage.read(
        key: '$_keyCryptoPicklePrefix${userId}_$deviceId',
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read crypto pickle: $e');
      }
      return null;
    }
  }

  Future<void> deleteCryptoPickle(String userId, String deviceId) async {
    try {
      await _storage.delete(
        key: '$_keyCryptoPicklePrefix${userId}_$deviceId',
      );
    } catch (_) {}
  }

  // --- Pickle Encryption Key (32-byte AES key, stored as base64) ---

  Future<void> writeCryptoPickleKey(
      String userId, String deviceId, Uint8List key) async {
    try {
      // Store as base64 string in the hardware-backed keystore.
      // Never log the value.
      final b64 = base64Encode(key);
      await _storage.write(
        key: '$_keyCryptoPickleKeyPrefix${userId}_$deviceId',
        value: b64,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write crypto pickle key: $e');
      }
      rethrow;
    }
  }

  Future<Uint8List?> readCryptoPickleKey(
      String userId, String deviceId) async {
    try {
      final b64 = await _storage.read(
        key: '$_keyCryptoPickleKeyPrefix${userId}_$deviceId',
      );
      if (b64 == null || b64.isEmpty) return null;
      return base64Decode(b64);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read crypto pickle key: $e');
      }
      return null;
    }
  }

  Future<void> deleteCryptoPickleKey(String userId, String deviceId) async {
    try {
      await _storage.delete(
        key: '$_keyCryptoPickleKeyPrefix${userId}_$deviceId',
      );
    } catch (_) {}
  }

  // --- Device ID per User ---

  Future<void> writeCryptoDeviceId(String userId, String deviceId) async {
    try {
      await _storage.write(
        key: '$_keyCryptoDeviceIdPrefix$userId',
        value: deviceId,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write crypto device id: $e');
      }
    }
  }

  Future<String?> readCryptoDeviceId(String userId) async {
    try {
      return await _storage.read(key: '$_keyCryptoDeviceIdPrefix$userId');
    } catch (_) {
      return null;
    }
  }

  // --- Trusted Identity Keys (TOFU / Safety Numbers) ---
  static const String _keyCryptoTrustedIdentityPrefix = 'sec_e2ee_trusted_id_';

  Future<void> writeTrustedIdentity(
    String currentUserId,
    String targetUserId,
    Map<String, dynamic> data,
  ) async {
    try {
      await _storage.write(
        key: '$_keyCryptoTrustedIdentityPrefix${currentUserId}_$targetUserId',
        value: jsonEncode(data),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write trusted identity: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> readTrustedIdentity(
    String currentUserId,
    String targetUserId,
  ) async {
    try {
      final raw = await _storage.read(
        key: '$_keyCryptoTrustedIdentityPrefix${currentUserId}_$targetUserId',
      );
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read trusted identity: $e');
      }
      return null;
    }
  }

  Future<void> deleteTrustedIdentity(
    String currentUserId,
    String targetUserId,
  ) async {
    try {
      await _storage.delete(
        key: '$_keyCryptoTrustedIdentityPrefix${currentUserId}_$targetUserId',
      );
    } catch (_) {}
  }

  // --- Device-Scoped Trusted Identity Keys (Phase 4J) ---

  Future<void> writeDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
    required Map<String, dynamic> data,
  }) async {
    try {
      final key =
          '$_keyCryptoTrustedIdentityPrefix${currentUserId}_${targetUserId}_$targetDeviceId';
      await _storage.write(
        key: key,
        value: jsonEncode(data),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write device trusted identity: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> readDeviceTrustedIdentity({
    required String currentUserId,
    required String targetUserId,
    required String targetDeviceId,
  }) async {
    try {
      final devKey =
          '$_keyCryptoTrustedIdentityPrefix${currentUserId}_${targetUserId}_$targetDeviceId';
      final devRaw = await _storage.read(key: devKey);
      if (devRaw != null && devRaw.isNotEmpty) {
        return jsonDecode(devRaw) as Map<String, dynamic>;
      }
      // Fallback to general user record, checking that deviceId matches
      final userTOFU = await readTrustedIdentity(currentUserId, targetUserId);
      if (userTOFU != null) {
        final storedDev = userTOFU['deviceId'] as String?;
        if (storedDev == null ||
            storedDev.isEmpty ||
            storedDev == targetDeviceId) {
          return userTOFU;
        }
      }
      return null;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read device trusted identity: $e');
      }
      return null;
    }
  }

  // --- Verified Identities (Phase 4H Cryptographic Verification) ---
  static const String _keyCryptoVerifiedIdentityPrefix = 'sec_e2ee_verified_id_';

  Future<void> writeVerifiedIdentity(
    String currentUserId,
    String targetUserId,
    Map<String, dynamic> data,
  ) async {
    try {
      await _storage.write(
        key: '$_keyCryptoVerifiedIdentityPrefix${currentUserId}_$targetUserId',
        value: jsonEncode(data),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write verified identity: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> readVerifiedIdentity(
    String currentUserId,
    String targetUserId,
  ) async {
    try {
      final raw = await _storage.read(
        key: '$_keyCryptoVerifiedIdentityPrefix${currentUserId}_$targetUserId',
      );
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read verified identity: $e');
      }
      return null;
    }
  }

  Future<void> deleteVerifiedIdentity(
    String currentUserId,
    String targetUserId,
  ) async {
    try {
      await _storage.delete(
        key: '$_keyCryptoVerifiedIdentityPrefix${currentUserId}_$targetUserId',
      );
    } catch (_) {}
  }

  // --- Sync Metadata ---
  static const String _keyCryptoSyncMetaPrefix = 'sec_e2ee_sync_meta_';

  Future<void> writeSyncMetadata(
    String userId,
    String deviceId,
    Map<String, dynamic> data,
  ) async {
    try {
      await _storage.write(
        key: '$_keyCryptoSyncMetaPrefix${userId}_$deviceId',
        value: jsonEncode(data),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write sync metadata: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> readSyncMetadata(
    String userId,
    String deviceId,
  ) async {
    try {
      final raw = await _storage.read(
        key: '$_keyCryptoSyncMetaPrefix${userId}_$deviceId',
      );
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ── Olm Session Storage ──────────────────────────────────────────────────
  // Scoped strictly to (userId, deviceId, remoteUserId, remoteDeviceId) so that:
  // 1. User B on the same phone cannot access User A's session pickles.
  // 2. Different devices or contacts cannot collide.
  // 3. Encrypted with hardware-backed AES keys in keystore.

  static const String _keyOlmSessionPicklePrefix = 'sec_olm_session_pickle_';
  static const String _keyOlmSessionKeyPrefix = 'sec_olm_session_key_';
  static const String _keyOlmSessionMetaPrefix = 'sec_olm_session_meta_';

  String _olmSessionKey(
    String prefix, {
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) {
    final canonical =
        '${userId.length}:$userId|${deviceId.length}:$deviceId|${remoteUserId.length}:$remoteUserId|${remoteDeviceId.length}:$remoteDeviceId';
    return '$prefix$canonical';
  }

  Future<void> writeOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required String pickle,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionPicklePrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      await _storage.write(key: key, value: pickle);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write Olm session pickle: $e');
      }
      rethrow;
    }
  }

  Future<String?> readOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionPicklePrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      return await _storage.read(key: key);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read Olm session pickle: $e');
      }
      return null;
    }
  }

  Future<void> deleteOlmSessionPickle({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionPicklePrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      await _storage.delete(key: key);
    } catch (_) {}
  }

  Future<void> writeOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Uint8List pickleKey,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionKeyPrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      await _storage.write(key: key, value: base64Encode(pickleKey));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write Olm session pickle key: $e');
      }
      rethrow;
    }
  }

  Future<Uint8List?> readOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionKeyPrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      final b64 = await _storage.read(key: key);
      if (b64 == null || b64.isEmpty) return null;
      return base64Decode(b64);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to read Olm session pickle key: $e');
      }
      return null;
    }
  }

  Future<void> deleteOlmSessionPickleKey({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionKeyPrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      await _storage.delete(key: key);
    } catch (_) {}
  }

  Future<void> writeOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
    required Map<String, dynamic> metadata,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionMetaPrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      await _storage.write(key: key, value: jsonEncode(metadata));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SecureVault] Failed to write Olm session metadata: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> readOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionMetaPrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      final raw = await _storage.read(key: key);
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteOlmSessionMetadata({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    try {
      final key = _olmSessionKey(
        _keyOlmSessionMetaPrefix,
        userId: userId,
        deviceId: deviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      await _storage.delete(key: key);
    } catch (_) {}
  }

  Future<void> deleteOlmSessionAll({
    required String userId,
    required String deviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    await deleteOlmSessionPickle(
      userId: userId,
      deviceId: deviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    await deleteOlmSessionPickleKey(
      userId: userId,
      deviceId: deviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    await deleteOlmSessionMetadata(
      userId: userId,
      deviceId: deviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
  }

  // ── Phase 4I: Megolm Group Session & Membership Storage ────────────────────

  static const String _keyMegolmOutboundPrefix = 'sec_megolm_outbound_';
  static const String _keyMegolmOutboundKeyPrefix = 'sec_megolm_outkey_';
  static const String _keyMegolmOutboundMetaPrefix = 'sec_megolm_outmeta_';
  static const String _keyMegolmInboundPrefix = 'sec_megolm_inbound_';
  static const String _keyMegolmInboundKeyPrefix = 'sec_megolm_inkey_';
  static const String _keyGroupMembershipPrefix = 'sec_group_membership_';

  String _megolmOutboundKey(String prefix, {
    required String userId,
    required String deviceId,
    required String groupId,
  }) => '$prefix${userId.length}:$userId|${deviceId.length}:$deviceId|${groupId.length}:$groupId';

  String _megolmInboundKey(String prefix, {
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) => '$prefix${userId.length}:$userId|${deviceId.length}:$deviceId|${groupId.length}:$groupId|${senderUserId.length}:$senderUserId|${sessionId.length}:$sessionId';

  String _groupMembershipKey({
    required String userId,
    required String groupId,
  }) => '$_keyGroupMembershipPrefix${userId.length}:$userId|${groupId.length}:$groupId';

  // ── Outbound Group Sessions
  Future<void> writeMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String pickle,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    await _storage.write(key: key, value: pickle);
  }

  Future<String?> readMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    return _storage.read(key: key);
  }

  Future<void> deleteMegolmOutboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    await _storage.delete(key: key);
  }

  Future<void> writeMegolmOutboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required Uint8List pickleKey,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundKeyPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    await _storage.write(key: key, value: base64Encode(pickleKey));
  }

  Future<Uint8List?> readMegolmOutboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundKeyPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    final raw = await _storage.read(key: key);
    if (raw == null || raw.isEmpty) return null;
    return base64Decode(raw);
  }

  Future<void> writeMegolmOutboundMeta({
    required String userId,
    required String deviceId,
    required String groupId,
    required Map<String, dynamic> metadata,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundMetaPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    await _storage.write(key: key, value: jsonEncode(metadata));
  }

  Future<Map<String, dynamic>?> readMegolmOutboundMeta({
    required String userId,
    required String deviceId,
    required String groupId,
  }) async {
    final key = _megolmOutboundKey(_keyMegolmOutboundMetaPrefix,
        userId: userId, deviceId: deviceId, groupId: groupId);
    final raw = await _storage.read(key: key);
    if (raw == null || raw.isEmpty) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  // ── Inbound Group Sessions
  Future<void> writeMegolmInboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
    required String pickle,
  }) async {
    final key = _megolmInboundKey(_keyMegolmInboundPrefix,
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        senderUserId: senderUserId,
        sessionId: sessionId);
    await _storage.write(key: key, value: pickle);
  }

  Future<String?> readMegolmInboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) async {
    final key = _megolmInboundKey(_keyMegolmInboundPrefix,
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        senderUserId: senderUserId,
        sessionId: sessionId);
    return _storage.read(key: key);
  }

  Future<void> deleteMegolmInboundPickle({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) async {
    final key = _megolmInboundKey(_keyMegolmInboundPrefix,
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        senderUserId: senderUserId,
        sessionId: sessionId);
    await _storage.delete(key: key);
  }

  Future<void> writeMegolmInboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
    required Uint8List pickleKey,
  }) async {
    final key = _megolmInboundKey(_keyMegolmInboundKeyPrefix,
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        senderUserId: senderUserId,
        sessionId: sessionId);
    await _storage.write(key: key, value: base64Encode(pickleKey));
  }

  Future<Uint8List?> readMegolmInboundPickleKey({
    required String userId,
    required String deviceId,
    required String groupId,
    required String senderUserId,
    required String sessionId,
  }) async {
    final key = _megolmInboundKey(_keyMegolmInboundKeyPrefix,
        userId: userId,
        deviceId: deviceId,
        groupId: groupId,
        senderUserId: senderUserId,
        sessionId: sessionId);
    final raw = await _storage.read(key: key);
    if (raw == null || raw.isEmpty) return null;
    return base64Decode(raw);
  }

  // ── Group Membership State
  Future<void> writeGroupMembership({
    required String userId,
    required String groupId,
    required Map<String, dynamic> data,
  }) async {
    final key = _groupMembershipKey(userId: userId, groupId: groupId);
    await _storage.write(key: key, value: jsonEncode(data));
  }

  Future<Map<String, dynamic>?> readGroupMembership({
    required String userId,
    required String groupId,
  }) async {
    final key = _groupMembershipKey(userId: userId, groupId: groupId);
    final raw = await _storage.read(key: key);
    if (raw == null || raw.isEmpty) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  Future<void> deleteGroupMembership({
    required String userId,
    required String groupId,
  }) async {
    final key = _groupMembershipKey(userId: userId, groupId: groupId);
    await _storage.delete(key: key);
  }

  // ── Phase 4J: Known Device Registry ─────────────────────────────────────────
  // Persists a JSON-encoded list of KnownDevice records per (ownerUserId, targetUserId).
  // Namespaced so that devices of different contacts never collide.

  static String _knownDevicesKey({
    required String ownerUserId,
    required String targetUserId,
  }) =>
      'sec_e2ee_known_devices_${ownerUserId}_$targetUserId';

  /// Write the full device list for [targetUserId] as seen by [ownerUserId].
  Future<void> writeKnownDevices({
    required String ownerUserId,
    required String targetUserId,
    required List<Map<String, dynamic>> devices,
  }) async {
    try {
      final key = _knownDevicesKey(ownerUserId: ownerUserId, targetUserId: targetUserId);
      await _storage.write(key: key, value: jsonEncode(devices));
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to write known devices: $e');
    }
  }

  /// Read the full device list for [targetUserId] as seen by [ownerUserId].
  Future<List<Map<String, dynamic>>?> readKnownDevices({
    required String ownerUserId,
    required String targetUserId,
  }) async {
    try {
      final key = _knownDevicesKey(ownerUserId: ownerUserId, targetUserId: targetUserId);
      final raw = await _storage.read(key: key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.cast<Map<String, dynamic>>();
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to read known devices: $e');
      return null;
    }
  }

  Future<void> deleteKnownDevices({
    required String ownerUserId,
    required String targetUserId,
  }) async {
    try {
      final key = _knownDevicesKey(ownerUserId: ownerUserId, targetUserId: targetUserId);
      await _storage.delete(key: key);
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to delete known devices: $e');
    }
  }

  // ── Phase 4J: Own Device Registry (sender's other devices) ──────────────────
  // Persists metadata about which of the current user's OWN devices are known
  // so we can fan-out copies of outgoing messages to them.

  static String _ownDevicesKey(String userId) => 'sec_e2ee_own_devices_$userId';

  Future<void> writeOwnDevices({
    required String userId,
    required List<Map<String, dynamic>> devices,
  }) async {
    try {
      await _storage.write(key: _ownDevicesKey(userId), value: jsonEncode(devices));
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to write own devices: $e');
    }
  }

  Future<List<Map<String, dynamic>>?> readOwnDevices({required String userId}) async {
    try {
      final raw = await _storage.read(key: _ownDevicesKey(userId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded.cast<Map<String, dynamic>>();
    } catch (e) {
      if (kDebugMode) debugPrint('[SecureVault] Failed to read own devices: $e');
      return null;
    }
  }
}
