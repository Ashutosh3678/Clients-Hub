import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
// ignore: depend_on_referenced_packages
import 'package:vodozemac/vodozemac.dart';

import '../models/crypto_account_state.dart';
import 'secure_vault_service.dart';

/// Phase 4A — Client-side E2EE cryptographic account lifecycle service.
///
/// Responsibilities:
/// - Initialise the native Vodozemac engine exactly once.
/// - Create, persist (encrypted pickle), restore, and clear the local
///   Olm [Account] for a given (userId, deviceId) pair.
/// - Expose public identity keys and OTK/fallback key generation helpers.
/// - Notify UI of lifecycle state changes via [ChangeNotifier].
///
/// Security invariants:
/// - Account ownership key = userId + deviceId. User B cannot access user A's
///   identity even when running on the same device.
/// - Pickle encryption key is 32 bytes of `Random.secure()` data, stored in
///   hardware-backed [FlutterSecureStorage]. It is never hardcoded.
/// - Pickle and pickle key are never logged or exposed in debug prints.
/// - Logout clears the in-memory account reference but does NOT destroy the
///   persisted pickle — that requires an explicit [deleteAccount] call.
/// - [createAccount] refuses to overwrite an existing account for the same
///   userId+deviceId pair. Callers must explicitly delete first.
class CryptoAccountService extends ChangeNotifier {
  CryptoAccountService._({SecureVaultService? vault})
      : _vault = vault ?? SecureVaultService.instance;

  static final CryptoAccountService instance = CryptoAccountService._();

  /// Visible for testing — allows injecting a mock vault.
  factory CryptoAccountService.withVault(SecureVaultService vault) {
    return CryptoAccountService._(vault: vault);
  }

  final SecureVaultService _vault;

  // ── State ──────────────────────────────────────────────────────────────────

  CryptoAccountState _state = const CryptoAccountState(
    status: CryptoAccountStatus.uninitialized,
  );

  CryptoAccountState get state => _state;

  /// Whether the native Vodozemac engine has been successfully initialised.
  bool _engineInitialized = false;

  /// The in-memory Olm account. Wiped on [clearInMemoryState].
  Account? _account;

  /// Guard against concurrent operations mutating account state.
  bool _isOperationInProgress = false;

  // ── Engine Initialisation ──────────────────────────────────────────────────

  /// Initialise the native Vodozemac engine.
  ///
  /// Must be called before any account operations.
  /// Safe to call multiple times — idempotent once successful.
  /// Throws [CryptoEngineException] if the native engine cannot be loaded.
  Future<void> initialize() async {
    if (_engineInitialized || isInitialized()) {
      _engineInitialized = true;
      if (_state.status == CryptoAccountStatus.uninitialized ||
          _state.status == CryptoAccountStatus.initializing) {
        _setState(const CryptoAccountState(status: CryptoAccountStatus.noAccount));
      }
      return;
    }
    _setState(const CryptoAccountState(status: CryptoAccountStatus.initializing));
    try {
      await vod.init();
      if (!isInitialized()) {
        throw CryptoEngineException(
          'Native Vodozemac engine reported not-initialized after vod.init().',
        );
      }
      _engineInitialized = true;
      debugPrint('[CryptoAccountService] Native engine initialized.');
      _setState(const CryptoAccountState(status: CryptoAccountStatus.noAccount));
    } catch (e) {
      if (isInitialized()) {
        _engineInitialized = true;
        _setState(const CryptoAccountState(status: CryptoAccountStatus.noAccount));
        return;
      }
      _setState(CryptoAccountState(
        status: CryptoAccountStatus.error,
        errorMessage: 'Engine initialization failed: $e',
      ));
      rethrow;
    }
  }

  // ── Account Lifecycle ──────────────────────────────────────────────────────

  /// Load an existing account from encrypted storage, or create a new one if
  /// no account exists for the given [userId] + [deviceId] pair.
  ///
  /// - If a pickle already exists: restores it.
  /// - If no pickle exists: creates a fresh account.
  /// - Never silently overwrites an existing account.
  ///
  /// Throws [CryptoEngineException] if the engine is not initialized.
  /// Throws [CryptoRestoreException] on bad/corrupted pickle.
  Future<void> loadOrCreateAccount({
    required String userId,
    required String deviceId,
  }) async {
    _requireEngine();
    await _guard(() async {
      _setState(CryptoAccountState(status: CryptoAccountStatus.restoring));

      final existingPickle = await _vault.readCryptoPickle(userId, deviceId);
      if (existingPickle != null) {
        // Restore existing account
        await _restoreFromStorage(userId: userId, deviceId: deviceId);
      } else {
        // Create new account
        await _createAndPersist(userId: userId, deviceId: deviceId);
      }
    });
  }

  /// Explicitly create a new cryptographic account for [userId]+[deviceId].
  ///
  /// Throws [CryptoAccountExistsException] if an account already exists.
  /// Call [deleteAccount] first if replacement is intended.
  Future<void> createAccount({
    required String userId,
    required String deviceId,
  }) async {
    _requireEngine();
    await _guard(() async {
      final existing = await _vault.readCryptoPickle(userId, deviceId);
      if (existing != null) {
        throw CryptoAccountExistsException(
          'A cryptographic account already exists for userId=$userId, '
          'deviceId=$deviceId. Delete it explicitly before creating a new one.',
        );
      }
      _setState(CryptoAccountState(status: CryptoAccountStatus.initializing));
      await _createAndPersist(userId: userId, deviceId: deviceId);
    });
  }

  /// Explicitly restore an account from encrypted storage.
  ///
  /// Throws [CryptoRestoreException] if no pickle is found, or if restoration
  /// fails (bad key, corruption).
  Future<void> restoreAccount({
    required String userId,
    required String deviceId,
  }) async {
    _requireEngine();
    await _guard(() async {
      _setState(CryptoAccountState(status: CryptoAccountStatus.restoring));
      final existing = await _vault.readCryptoPickle(userId, deviceId);
      if (existing == null) {
        _setState(CryptoAccountState(
          status: CryptoAccountStatus.restoreFailed,
          errorMessage: 'No persisted account found for userId=$userId, deviceId=$deviceId.',
        ));
        throw CryptoRestoreException('No persisted account found.');
      }
      await _restoreFromStorage(userId: userId, deviceId: deviceId);
    });
  }

  // ── Key Operations ─────────────────────────────────────────────────────────

  /// Generates the canonical bundle binding payload string to be signed.
  ///
  /// Uses unambiguous length-prefixed encoding with domain separation to
  /// strictly prevent delimiter collision and cross-domain signature reuse.
  static String canonicalBundlePayload({
    required String userId,
    required String deviceId,
    required String curve25519IdentityKey,
    required String ed25519IdentityKey,
  }) {
    return 'ClientsHub-IdentityBundle-v1|uid:${userId.length}:$userId|did:${deviceId.length}:$deviceId|ik_curve:${curve25519IdentityKey.length}:$curve25519IdentityKey|ik_ed:${ed25519IdentityKey.length}:$ed25519IdentityKey';
  }

  /// Generates the canonical OTK binding payload string to be signed.
  ///
  /// Binds the specific OTK ID and Curve25519 public key to the authenticated
  /// user and device context.
  static String canonicalOtkPayload({
    required String userId,
    required String deviceId,
    required String keyId,
    required String publicKey,
  }) {
    return 'ClientsHub-OTK-v1|uid:${userId.length}:$userId|did:${deviceId.length}:$deviceId|kid:${keyId.length}:$keyId|pub:${publicKey.length}:$publicKey';
  }

  /// Generates the canonical Fallback key binding payload string to be signed.
  ///
  /// Domain-separated from one-time prekeys so a fallback key signature cannot
  /// be substituted for an OTK or vice versa.
  static String canonicalFallbackPayload({
    required String userId,
    required String deviceId,
    required String keyId,
    required String publicKey,
  }) {
    return 'ClientsHub-FallbackKey-v1|uid:${userId.length}:$userId|did:${deviceId.length}:$deviceId|kid:${keyId.length}:$keyId|pub:${publicKey.length}:$publicKey';
  }

  /// Sign [message] using the active account's Ed25519 signing key.
  /// Returns the base64-encoded signature.
  String sign(String message) {
    _requireReadyAccount();
    return _account!.sign(message).toBase64();
  }

  /// Sign the account's identity key bundle, binding userId and deviceId.
  String signIdentityBundle({
    required String userId,
    required String deviceId,
  }) {
    _requireReadyAccount();
    final payload = canonicalBundlePayload(
      userId: userId,
      deviceId: deviceId,
      curve25519IdentityKey: curve25519IdentityKey!,
      ed25519IdentityKey: ed25519IdentityKey!,
    );
    return sign(payload);
  }

  /// Sign an individual one-time prekey (OTK), binding userId, deviceId, keyId, and publicKey.
  String signOtk({
    required String userId,
    required String deviceId,
    required String keyId,
    required String publicKey,
  }) {
    _requireReadyAccount();
    final payload = canonicalOtkPayload(
      userId: userId,
      deviceId: deviceId,
      keyId: keyId,
      publicKey: publicKey,
    );
    return sign(payload);
  }

  /// Sign a fallback key, binding userId, deviceId, keyId, and publicKey.
  String signFallbackKey({
    required String userId,
    required String deviceId,
    required String keyId,
    required String publicKey,
  }) {
    _requireReadyAccount();
    final payload = canonicalFallbackPayload(
      userId: userId,
      deviceId: deviceId,
      keyId: keyId,
      publicKey: publicKey,
    );
    return sign(payload);
  }

  /// Cryptographically verifies an Ed25519 signature against [message].
  /// Throws [CryptoSignatureVerificationException] if verification fails.
  static void verifySignature({
    required String ed25519PublicKey,
    required String message,
    required String signature,
  }) {
    try {
      final pubKey = Ed25519PublicKey.fromBase64(ed25519PublicKey);
      final sig = Ed25519Signature.fromBase64(signature);
      pubKey.verify(message: message, signature: sig);
    } catch (e) {
      throw CryptoSignatureVerificationException(
        'Cryptographic signature verification failed: $e',
      );
    }
  }

  /// Verifies an identity key bundle signature against its canonical payload.
  static void verifyBundleSignature({
    required String userId,
    required String deviceId,
    required String curve25519IdentityKey,
    required String ed25519IdentityKey,
    required String bundleSignature,
  }) {
    final payload = canonicalBundlePayload(
      userId: userId,
      deviceId: deviceId,
      curve25519IdentityKey: curve25519IdentityKey,
      ed25519IdentityKey: ed25519IdentityKey,
    );
    verifySignature(
      ed25519PublicKey: ed25519IdentityKey,
      message: payload,
      signature: bundleSignature,
    );
  }

  /// Verifies a One-Time Prekey (OTK) signature against its canonical payload.
  static void verifyOtkSignature({
    required String userId,
    required String deviceId,
    required String ed25519IdentityKey,
    required String keyId,
    required String publicKey,
    required String signature,
  }) {
    final payload = canonicalOtkPayload(
      userId: userId,
      deviceId: deviceId,
      keyId: keyId,
      publicKey: publicKey,
    );
    verifySignature(
      ed25519PublicKey: ed25519IdentityKey,
      message: payload,
      signature: signature,
    );
  }

  /// Verifies a Fallback key signature against its canonical payload.
  static void verifyFallbackSignature({
    required String userId,
    required String deviceId,
    required String ed25519IdentityKey,
    required String keyId,
    required String publicKey,
    required String signature,
  }) {
    final payload = canonicalFallbackPayload(
      userId: userId,
      deviceId: deviceId,
      keyId: keyId,
      publicKey: publicKey,
    );
    verifySignature(
      ed25519PublicKey: ed25519IdentityKey,
      message: payload,
      signature: signature,
    );
  }

  /// Generate [count] one-time Curve25519 prekeys, sign each one, and return
  /// a list of signed OTKs: `[{ 'keyId': ..., 'publicKey': ..., 'signature': ... }]`.
  ///
  /// Automatically re-pickles the account to persist the new ephemeral keys.
  Future<List<Map<String, String>>> generateAndStoreSignedOneTimeKeys({
    required int count,
    required String userId,
    required String deviceId,
  }) async {
    _requireReadyAccount();
    _account!.generateOneTimeKeys(count);
    final otks = _account!.oneTimeKeys;
    final signedList = <Map<String, String>>[];
    for (final entry in otks.entries) {
      final keyId = entry.key;
      final pubKey = entry.value.toBase64();
      final sig = signOtk(
        userId: userId,
        deviceId: deviceId,
        keyId: keyId,
        publicKey: pubKey,
      );
      signedList.add({
        'keyId': keyId,
        'publicKey': pubKey,
        'signature': sig,
      });
    }
    await _repickle(userId: userId, deviceId: deviceId);
    return signedList;
  }

  /// Generate a fallback Curve25519 prekey, sign it, and return
  /// `{ 'keyId': ..., 'publicKey': ..., 'signature': ... }`.
  ///
  /// Automatically re-pickles the account.
  Future<Map<String, String>> generateAndStoreSignedFallbackKey({
    required String userId,
    required String deviceId,
  }) async {
    _requireReadyAccount();
    _account!.generateFallbackKey();
    final fb = _account!.fallbackKey;
    final entry = fb.entries.first;
    final keyId = entry.key;
    final pubKey = entry.value.toBase64();
    final sig = signFallbackKey(
      userId: userId,
      deviceId: deviceId,
      keyId: keyId,
      publicKey: pubKey,
    );
    await _repickle(userId: userId, deviceId: deviceId);
    return {
      'keyId': keyId,
      'publicKey': pubKey,
      'signature': sig,
    };
  }

  /// Generate [count] one-time Curve25519 prekeys and return them as a map of
  /// key-id → base64-encoded public key.
  ///
  /// Automatically re-pickles the account to persist the new keys.
  Future<Map<String, String>> generateAndStoreOneTimeKeys({
    required int count,
    required String userId,
    required String deviceId,
  }) async {
    _requireReadyAccount();
    _account!.generateOneTimeKeys(count);
    final otks = _account!.oneTimeKeys.map(
      (id, key) => MapEntry(id, key.toBase64()),
    );
    await _repickle(userId: userId, deviceId: deviceId);
    return otks;
  }

  /// Generate a fallback Curve25519 prekey and return it as
  /// `{keyId: base64PublicKey}`.
  ///
  /// Automatically re-pickles the account.
  Future<Map<String, String>> generateAndStoreFallbackKey({
    required String userId,
    required String deviceId,
  }) async {
    _requireReadyAccount();
    _account!.generateFallbackKey();
    final fb = _account!.fallbackKey.map(
      (id, key) => MapEntry(id, key.toBase64()),
    );
    await _repickle(userId: userId, deviceId: deviceId);
    return fb;
  }

  // ── Public Key Getters ─────────────────────────────────────────────────────

  /// Curve25519 public identity key (base64, unpadded).
  /// Returns null if no account is loaded.
  String? get curve25519IdentityKey => _account?.curve25519Key.toBase64();

  /// Ed25519 public identity key (base64, unpadded).
  /// Returns null if no account is loaded.
  String? get ed25519IdentityKey => _account?.ed25519Key.toBase64();

  /// Current one-time keys as map of key-id → base64 public key.
  Map<String, String> get oneTimeKeys =>
      _account?.oneTimeKeys.map((id, k) => MapEntry(id, k.toBase64())) ?? {};

  /// Current fallback key as map of key-id → base64 public key.
  Map<String, String> get fallbackKey =>
      _account?.fallbackKey.map((id, k) => MapEntry(id, k.toBase64())) ?? {};

  /// Whether an account is currently loaded and ready for cryptographic operations.
  bool get isReady => _account != null && _state.status == CryptoAccountStatus.accountReady;

  /// Underlying native [Account] instance.
  /// Visible for internal crypto services and testing.
  @visibleForTesting
  Account? get rawAccount => _account;

  /// Creates a genuine outbound Olm session with a remote device.
  ///
  /// Uses [theirCurve25519IdentityKey] and [theirOneTimeKey] (Curve25519 OTK or Fallback key).
  /// Throws [CryptoAccountNotReadyException] if no account is loaded.
  Session createOutboundSession({
    required String theirCurve25519IdentityKey,
    required String theirOneTimeKey,
  }) {
    _requireReadyAccount();
    final recipientIdentity = Curve25519PublicKey.fromBase64(theirCurve25519IdentityKey);
    final recipientOtk = Curve25519PublicKey.fromBase64(theirOneTimeKey);
    return _account!.createOutboundSession(
      identityKey: recipientIdentity,
      oneTimeKey: recipientOtk,
    );
  }

  /// Processes an inbound Olm PreKeyMessage to establish a genuine inbound Olm session.
  ///
  /// Decrypts the initial message content and consumes the associated local OTK.
  /// Automatically re-pickles the account in [SecureVaultService] to persist the consumed OTK.
  ///
  /// Returns a record `(session: Session, plaintext: String)`.
  Future<({Session session, String plaintext})> createInboundSession({
    required String theirCurve25519IdentityKey,
    required String preKeyMessageBase64,
    required String userId,
    required String deviceId,
  }) async {
    _requireReadyAccount();
    final senderIdentity = Curve25519PublicKey.fromBase64(theirCurve25519IdentityKey);
    final result = _account!.createInboundSession(
      theirIdentityKey: senderIdentity,
      preKeyMessageBase64: preKeyMessageBase64,
    );
    // Crucial: persist account immediately because an OTK was consumed
    await _repickle(userId: userId, deviceId: deviceId);
    return (session: result.session, plaintext: result.plaintext);
  }

  // ── Session Management ─────────────────────────────────────────────────────

  /// Wipes the in-memory [Account] reference.
  ///
  /// Used on logout. Does NOT delete the persisted pickle — the account can
  /// be restored by calling [restoreAccount] or [loadOrCreateAccount] again.
  void clearInMemoryState() {
    _account = null;
    _setState(const CryptoAccountState(status: CryptoAccountStatus.noAccount));
    debugPrint('[CryptoAccountService] In-memory state cleared (account intact in vault).');
  }

  /// Permanently delete the cryptographic account for [userId]+[deviceId].
  ///
  /// This irreversibly removes the pickle and pickle key from secure storage.
  /// Requires [confirmed] = true to prevent accidental deletion.
  Future<void> deleteAccount({
    required String userId,
    required String deviceId,
    required bool confirmed,
  }) async {
    if (!confirmed) {
      throw ArgumentError('deleteAccount requires confirmed=true.');
    }
    _account = null;
    await _vault.deleteCryptoPickle(userId, deviceId);
    await _vault.deleteCryptoPickleKey(userId, deviceId);
    _setState(const CryptoAccountState(status: CryptoAccountStatus.noAccount));
    debugPrint('[CryptoAccountService] Account deleted for userId=$userId, deviceId=$deviceId.');
  }

  // ── Internal Helpers ───────────────────────────────────────────────────────

  Future<void> _createAndPersist({
    required String userId,
    required String deviceId,
  }) async {
    final account = Account();
    final pickleKey = _generatePickleKey();
    final pickle = account.toPickleEncrypted(pickleKey);
    // Persist pickle key first so if pickle write fails we don't lose the key
    await _vault.writeCryptoPickleKey(userId, deviceId, pickleKey);
    await _vault.writeCryptoPickle(userId, deviceId, pickle);
    _account = account;
    _setState(CryptoAccountState(
      status: CryptoAccountStatus.accountReady,
      curve25519IdentityKey: account.curve25519Key.toBase64(),
      ed25519IdentityKey: account.ed25519Key.toBase64(),
    ));
    debugPrint('[CryptoAccountService] New account created for userId=$userId, deviceId=$deviceId.');
  }

  Future<void> _restoreFromStorage({
    required String userId,
    required String deviceId,
  }) async {
    final pickle = await _vault.readCryptoPickle(userId, deviceId);
    final pickleKey = await _vault.readCryptoPickleKey(userId, deviceId);

    if (pickle == null || pickleKey == null) {
      _setState(CryptoAccountState(
        status: CryptoAccountStatus.restoreFailed,
        errorMessage: 'Pickle or pickle key missing from storage.',
      ));
      throw CryptoRestoreException(
        'Pickle or pickle key missing for userId=$userId, deviceId=$deviceId.',
      );
    }

    try {
      final account = Account.fromPickleEncrypted(
        pickle: pickle,
        pickleKey: pickleKey,
      );
      _account = account;
      _setState(CryptoAccountState(
        status: CryptoAccountStatus.accountReady,
        curve25519IdentityKey: account.curve25519Key.toBase64(),
        ed25519IdentityKey: account.ed25519Key.toBase64(),
      ));
      debugPrint('[CryptoAccountService] Account restored for userId=$userId, deviceId=$deviceId.');
    } catch (e) {
      _account = null;
      _setState(CryptoAccountState(
        status: CryptoAccountStatus.restoreFailed,
        errorMessage: 'Failed to decrypt account pickle.',
      ));
      throw CryptoRestoreException('Failed to decrypt account pickle: $e');
    }
  }

  /// Re-serialise the in-memory account back to the vault.
  Future<void> _repickle({
    required String userId,
    required String deviceId,
  }) async {
    if (_account == null) return;
    final pickleKey = await _vault.readCryptoPickleKey(userId, deviceId);
    if (pickleKey == null) {
      throw CryptoRestoreException('Pickle key missing during re-pickle.');
    }
    final pickle = _account!.toPickleEncrypted(pickleKey);
    await _vault.writeCryptoPickle(userId, deviceId, pickle);
  }

  /// Generate a cryptographically random 32-byte pickle encryption key.
  Uint8List _generatePickleKey() {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => rng.nextInt(256)));
  }

  void _setState(CryptoAccountState newState) {
    _state = newState;
    notifyListeners();
  }

  void _requireEngine() {
    if (!_engineInitialized) {
      throw CryptoEngineException(
        'CryptoAccountService.initialize() must be called before account operations.',
      );
    }
  }

  void _requireReadyAccount() {
    _requireEngine();
    if (_account == null) {
      throw CryptoAccountNotReadyException(
        'No account is currently loaded. Call loadOrCreateAccount() first.',
      );
    }
  }

  /// Serialises concurrent operations so account state is never corrupted.
  Future<void> _guard(Future<void> Function() fn) async {
    if (_isOperationInProgress) {
      throw CryptoOperationInProgressException(
        'Another crypto account operation is already in progress.',
      );
    }
    _isOperationInProgress = true;
    try {
      await fn();
    } finally {
      _isOperationInProgress = false;
    }
  }
}

// ── Exceptions ─────────────────────────────────────────────────────────────

/// Thrown when the native Vodozemac engine cannot be loaded or initialised.
class CryptoEngineException implements Exception {
  const CryptoEngineException(this.message);
  final String message;
  @override
  String toString() => 'CryptoEngineException: $message';
}

/// Thrown when account restoration fails (missing or corrupted pickle).
class CryptoRestoreException implements Exception {
  const CryptoRestoreException(this.message);
  final String message;
  @override
  String toString() => 'CryptoRestoreException: $message';
}

/// Thrown when attempting to create an account that already exists.
class CryptoAccountExistsException implements Exception {
  const CryptoAccountExistsException(this.message);
  final String message;
  @override
  String toString() => 'CryptoAccountExistsException: $message';
}

/// Thrown when an account operation is attempted with no account loaded.
class CryptoAccountNotReadyException implements Exception {
  const CryptoAccountNotReadyException(this.message);
  final String message;
  @override
  String toString() => 'CryptoAccountNotReadyException: $message';
}

/// Thrown when a second operation is requested while one is in flight.
class CryptoOperationInProgressException implements Exception {
  const CryptoOperationInProgressException(this.message);
  final String message;
  @override
  String toString() => 'CryptoOperationInProgressException: $message';
}

/// Thrown when Ed25519 signature verification fails.
class CryptoSignatureVerificationException implements Exception {
  const CryptoSignatureVerificationException(this.message);
  final String message;
  @override
  String toString() => 'CryptoSignatureVerificationException: $message';
}
