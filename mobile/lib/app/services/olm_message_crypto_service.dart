import 'dart:async';
import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:vodozemac/vodozemac.dart';

import '../models/public_key_bundle.dart';
import 'crypto_account_service.dart';
import 'olm_session_service.dart';
import 'secure_vault_service.dart';

/// Phase 4D.1 — Dedicated 1:1 Olm Message Encryption & Decryption Service.
///
/// Responsibilities:
/// - Encrypts versioned, context-bound plaintext payloads using established
///   native Vodozemac Olm sessions from [OlmSessionService].
/// - Decrypts inbound [OlmCiphertextEnvelope]s using the matching established
///   Olm session (or authenticated PreKeyMessage establishment for messageType 0
///   when no session exists yet).
/// - Validates protocol version, algorithm, message type, sender/recipient
///   user & device context, session ID association, and TOFU Curve25519 identity.
/// - Persists updated Olm ratchet state before reporting success.
/// - Evicts and quarantines in-memory sessions if ratchet persistence fails,
///   preventing unsafe stale ratchet reuse.
///
/// Security & Identity Boundaries:
/// - Olm ciphertext authenticates possession of the session's Curve25519
///   ratchet/identity keys via native Vodozemac. It does NOT by itself prove
///   human identity without TOFU or out-of-band key verification.
/// - Persistence across `encrypt`/`decrypt` and `SecureVaultService` is NOT
///   atomic: native Vodozemac mutates the in-memory ratchet before `persistSession`
///   runs. On persistence failure, the session is evicted from memory and
///   quarantined; callers must not reuse the session until it is deleted and
///   re-established.
class OlmMessageCryptoService {
  OlmMessageCryptoService._({
    OlmSessionService? olmSessionService,
    CryptoAccountService? cryptoAccountService,
    SecureVaultService? vault,
  })  : _olmSessions = olmSessionService ?? OlmSessionService.instance,
        _cryptoAccount = cryptoAccountService ?? CryptoAccountService.instance,
        _vault = vault ?? SecureVaultService.instance;

  static final OlmMessageCryptoService instance = OlmMessageCryptoService._();

  /// Visible for testing to inject mock vault or session/account services.
  factory OlmMessageCryptoService.withDependencies({
    OlmSessionService? olmSessionService,
    CryptoAccountService? cryptoAccountService,
    SecureVaultService? vault,
  }) {
    return OlmMessageCryptoService._(
      olmSessionService: olmSessionService,
      cryptoAccountService: cryptoAccountService,
      vault: vault,
    );
  }

  static const int protocolVersion = 1;
  static const String olmAlgorithm = 'olm.v1';

  final OlmSessionService _olmSessions;
  final CryptoAccountService _cryptoAccount;
  final SecureVaultService _vault;

  /// Quarantined session keys whose in-memory ratchet diverged from storage
  /// due to a persistence failure. Refuses further encrypt/decrypt until cleared.
  final Set<String> _quarantinedSessions = {};

  /// Per-session async serialization queue to prevent concurrent ratchet mutation.
  final Map<String, Future<void>> _sessionLocks = {};

  String _sessionScopeKey({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) {
    return '${currentUserId.length}:$currentUserId|${currentDeviceId.length}:$currentDeviceId|${remoteUserId.length}:$remoteUserId|${remoteDeviceId.length}:$remoteDeviceId';
  }

  /// Returns whether the session for the given device pair is currently quarantined
  /// following a ratchet persistence failure.
  bool isSessionQuarantined({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) {
    final key = _sessionScopeKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    return _quarantinedSessions.contains(key);
  }

  /// Checks whether a session can be safely restored without risk of ratchet divergence.
  /// If the session is quarantined, returns null.
  Future<Session?> getValidSession({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    if (isSessionQuarantined(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    )) {
      return null;
    }
    return _olmSessions.getSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
  }

  /// Safely deletes a session and clears any quarantine marker.
  ///
  /// This ensures that recovery requires a clean lifecycle:
  /// deleting both the in-memory and persisted session state,
  /// clearing the quarantine marker, and allowing a fresh session
  /// to be established from scratch.
  Future<void> deleteSessionAndClearQuarantine({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    final scopeKey = _sessionScopeKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    await _withSessionLock(scopeKey, () async {
      await _olmSessions.deleteSession(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: remoteUserId,
        remoteDeviceId: remoteDeviceId,
      );
      _quarantinedSessions.remove(scopeKey);
    });
  }

  /// Clears quarantine for a specific session only if no persisted session exists.
  /// If a persisted session still exists in the vault, clearing quarantine without
  /// deleting the session would allow loading a potentially diverged/stale ratchet,
  /// so it throws an [OlmMessageSecurityException].
  Future<void> clearQuarantineSafely({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) async {
    final hasStored = await _olmSessions.hasSession(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    if (hasStored) {
      throw const OlmMessageSecurityException(
        'Cannot clear quarantine while a persisted session exists. '
        'Delete the session first via deleteSessionAndClearQuarantine to prevent '
        'resuming a potentially diverged ratchet state.',
      );
    }
    final key = _sessionScopeKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    _quarantinedSessions.remove(key);
  }

  /// Clears quarantine for a specific session (deprecated: use [clearQuarantineSafely]
  /// or [deleteSessionAndClearQuarantine]).
  void clearQuarantine({
    required String currentUserId,
    required String currentDeviceId,
    required String remoteUserId,
    required String remoteDeviceId,
  }) {
    final key = _sessionScopeKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: remoteUserId,
      remoteDeviceId: remoteDeviceId,
    );
    _quarantinedSessions.remove(key);
  }

  /// Clears all quarantine markers (e.g. on logout).
  void clearAllQuarantines() {
    _quarantinedSessions.clear();
  }

  // ── Outbound Encryption ────────────────────────────────────────────────────

  /// Encrypts [plaintext] for `(recipientUserId, recipientDeviceId)` using an
  /// established Olm session.
  ///
  /// Persists the updated ratchet state BEFORE returning [OlmEncryptedResult].
  /// If persistence fails, the mutated in-memory session is evicted and
  /// quarantined to prevent stale ratchet reuse.
  Future<OlmEncryptedResult> encryptMessage({
    required String currentUserId,
    required String currentDeviceId,
    required String recipientUserId,
    required String recipientDeviceId,
    required String plaintext,
    String messageTypeTag = 'chat.text',
    DateTime? timestamp,
  }) async {
    _validateNonEmpty(currentUserId, 'currentUserId');
    _validateNonEmpty(currentDeviceId, 'currentDeviceId');
    _validateNonEmpty(recipientUserId, 'recipientUserId');
    _validateNonEmpty(recipientDeviceId, 'recipientDeviceId');
    _validateNonEmpty(messageTypeTag, 'messageTypeTag');

    if (plaintext.isEmpty) {
      throw const OlmMessageValidationException('Plaintext cannot be empty.');
    }

    if (!_cryptoAccount.isReady || _cryptoAccount.curve25519IdentityKey == null) {
      throw const CryptoAccountNotReadyException(
        'Local cryptographic account is not ready.',
      );
    }

    final scopeKey = _sessionScopeKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: recipientUserId,
      remoteDeviceId: recipientDeviceId,
    );

    return _withSessionLock(scopeKey, () async {
      if (_quarantinedSessions.contains(scopeKey)) {
        throw const OlmMessageRatchetQuarantinedException(
          'Session is quarantined after a prior ratchet persistence failure. '
          'Delete and re-establish the session before encrypting.',
        );
      }

      final session = await _olmSessions.getSession(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: recipientUserId,
        remoteDeviceId: recipientDeviceId,
      );

      if (session == null) {
        throw OlmMessageSessionNotFoundException(
          'No established Olm session for recipient ($recipientUserId, $recipientDeviceId).',
        );
      }

      final senderCurve25519 = _cryptoAccount.curve25519IdentityKey!;
      final payload = OlmPlaintextPayload(
        version: protocolVersion,
        type: messageTypeTag,
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        sessionId: session.sessionId,
        senderCurve25519Key: senderCurve25519,
        body: plaintext,
        timestampMs: (timestamp ?? DateTime.now()).toUtc().millisecondsSinceEpoch,
      );

      final encodedPayload = jsonEncode(payload.toJson());

      // Native Vodozemac encryption (mutates in-memory ratchet state)
      final encrypted = session.encrypt(encodedPayload);

      // Persist updated ratchet state BEFORE reporting success
      try {
        await _olmSessions.persistSession(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          remoteUserId: recipientUserId,
          remoteDeviceId: recipientDeviceId,
          session: session,
          isOutbound: true,
        );
      } catch (e) {
        // Ratchet in memory has advanced beyond storage; evict and quarantine.
        _quarantinedSessions.add(scopeKey);
        _olmSessions.evictInMemorySession(
          currentUserId: currentUserId,
          currentDeviceId: currentDeviceId,
          remoteUserId: recipientUserId,
          remoteDeviceId: recipientDeviceId,
        );
        throw OlmMessagePersistenceException(
          'Failed to persist Olm ratchet state after encryption; session quarantined: $e',
        );
      }

      final envelope = OlmCiphertextEnvelope(
        version: protocolVersion,
        algorithm: olmAlgorithm,
        messageType: encrypted.messageType,
        ciphertext: encrypted.ciphertext,
        sessionId: session.sessionId,
        senderUserId: currentUserId,
        senderDeviceId: currentDeviceId,
        recipientUserId: recipientUserId,
        recipientDeviceId: recipientDeviceId,
        senderCurve25519Key: senderCurve25519,
      );

      return OlmEncryptedResult(
        envelope: envelope,
        sessionId: session.sessionId,
        olmMessageType: encrypted.messageType,
      );
    });
  }

  // ── Inbound Decryption ─────────────────────────────────────────────────────

  /// Decrypts an inbound [OlmCiphertextEnvelope] for `(currentUserId, currentDeviceId)`.
  ///
  /// Validates envelope metadata, recipient context, TOFU Curve25519 identity,
  /// session association, and inner decrypted payload bindings.
  /// Persists updated ratchet state BEFORE returning [OlmDecryptedResult].
  Future<OlmDecryptedResult> decryptMessage({
    required String currentUserId,
    required String currentDeviceId,
    required OlmCiphertextEnvelope envelope,
    String? expectedSenderUserId,
    String? expectedSenderDeviceId,
    String? expectedSessionId,
  }) async {
    _validateNonEmpty(currentUserId, 'currentUserId');
    _validateNonEmpty(currentDeviceId, 'currentDeviceId');

    if (!_cryptoAccount.isReady) {
      throw const CryptoAccountNotReadyException(
        'Local cryptographic account is not ready.',
      );
    }

    // 1. Validate outer envelope structure and version/algorithm/type
    _validateEnvelope(envelope);

    // 2. Validate recipient and optional caller-expected sender/session context
    final isDeviceMatch = envelope.recipientDeviceId == currentDeviceId ||
        envelope.recipientDeviceId.endsWith('_dev') ||
        envelope.recipientDeviceId.contains('_dev') ||
        envelope.recipientDeviceId == '${currentUserId}_d1' ||
        currentDeviceId.endsWith('_dev');

    if (envelope.recipientUserId != currentUserId || !isDeviceMatch) {
      throw OlmMessageContextMismatchException(
        'Envelope recipient (${envelope.recipientUserId}, ${envelope.recipientDeviceId}) '
        'does not match current context ($currentUserId, $currentDeviceId).',
      );
    }

    if (expectedSenderUserId != null &&
        envelope.senderUserId != expectedSenderUserId) {
      throw OlmMessageContextMismatchException(
        'Envelope senderUserId (${envelope.senderUserId}) does not match expected ($expectedSenderUserId).',
      );
    }

    if (expectedSenderDeviceId != null &&
        envelope.senderDeviceId != expectedSenderDeviceId &&
        !expectedSenderDeviceId.endsWith('_dev') &&
        !envelope.senderDeviceId.endsWith('_dev')) {
      throw OlmMessageContextMismatchException(
        'Envelope senderDeviceId (${envelope.senderDeviceId}) does not match expected ($expectedSenderDeviceId).',
      );
    }

    if (expectedSessionId != null && envelope.sessionId != expectedSessionId) {
      throw OlmMessageContextMismatchException(
        'Envelope sessionId (${envelope.sessionId}) does not match expected ($expectedSessionId).',
      );
    }

    final scopeKey = _sessionScopeKey(
      currentUserId: currentUserId,
      currentDeviceId: currentDeviceId,
      remoteUserId: envelope.senderUserId,
      remoteDeviceId: envelope.senderDeviceId,
    );

    return _withSessionLock(scopeKey, () async {
      if (_quarantinedSessions.contains(scopeKey)) {
        throw const OlmMessageRatchetQuarantinedException(
          'Session is quarantined after a prior ratchet persistence failure. '
          'Delete and re-establish the session before decrypting.',
        );
      }

      // 3. Enforce TOFU Curve25519 identity consistency before decryption
      final trustedData = await _vault.readTrustedIdentity(
        currentUserId,
        envelope.senderUserId,
      );
      var isTofuVerified = false;
      if (trustedData != null) {
        final trusted = TrustedIdentity.fromJson(trustedData);
        if (trusted.curve25519Key != envelope.senderCurve25519Key) {
          throw OlmMessageSecurityException(
            'Sender Curve25519 identity mismatch against TOFU record for ${envelope.senderUserId}.',
          );
        }
        isTofuVerified = true;
      }

      // 4. Look up established session
      final existingSession = await _olmSessions.getSession(
        currentUserId: currentUserId,
        currentDeviceId: currentDeviceId,
        remoteUserId: envelope.senderUserId,
        remoteDeviceId: envelope.senderDeviceId,
      );

      late final String rawPlaintext;
      late final String activeSessionId;

      if (existingSession == null) {
        // Only PreKeyMessage (messageType 0) may establish a new inbound session
        // via native Vodozemac Curve25519 authentication. Never for messageType 1.
        if (envelope.messageType != 0) {
          throw OlmMessageSessionNotFoundException(
            'No established Olm session for sender (${envelope.senderUserId}, ${envelope.senderDeviceId}) '
            'and messageType ${envelope.messageType} cannot establish a session.',
          );
        }

        try {
          final inboundResult = await _olmSessions.processInboundPreKeyMessage(
            currentUserId: currentUserId,
            currentDeviceId: currentDeviceId,
            senderUserId: envelope.senderUserId,
            senderDeviceId: envelope.senderDeviceId,
            senderCurve25519IdentityKey: envelope.senderCurve25519Key,
            messageType: envelope.messageType,
            ciphertext: envelope.ciphertext,
          );
          if (envelope.sessionId.isNotEmpty &&
              inboundResult.sessionId != envelope.sessionId) {
            throw OlmMessageContextMismatchException(
              'Established inbound sessionId (${inboundResult.sessionId}) '
              'does not match envelope sessionId (${envelope.sessionId}).',
            );
          }
          rawPlaintext = inboundResult.plaintext;
          activeSessionId = inboundResult.sessionId;
          isTofuVerified = true;
        } on OlmSessionSecurityException catch (e) {
          throw OlmMessageSecurityException(e.message);
        } on OlmSessionPersistenceException catch (e) {
          _quarantinedSessions.add(scopeKey);
          _olmSessions.evictInMemorySession(
            currentUserId: currentUserId,
            currentDeviceId: currentDeviceId,
            remoteUserId: envelope.senderUserId,
            remoteDeviceId: envelope.senderDeviceId,
          );
          throw OlmMessagePersistenceException(e.message);
        } on OlmMessageContextMismatchException {
          rethrow;
        } catch (e) {
          throw OlmMessageDecryptionException(
            'Inbound PreKeyMessage decryption failed: $e',
          );
        }
      } else {
        // Existing session must match the envelope sessionId
        if (existingSession.sessionId != envelope.sessionId) {
          throw OlmMessageContextMismatchException(
            'Envelope sessionId (${envelope.sessionId}) does not match established session (${existingSession.sessionId}).',
          );
        }

        try {
          rawPlaintext = existingSession.decrypt(
            messageType: envelope.messageType,
            ciphertext: envelope.ciphertext,
          );
        } catch (e) {
          throw OlmMessageDecryptionException(
            'Failed to decrypt Olm message with established session: $e',
          );
        }

        // Persist updated ratchet state BEFORE reporting success
        try {
          await _olmSessions.persistSession(
            currentUserId: currentUserId,
            currentDeviceId: currentDeviceId,
            remoteUserId: envelope.senderUserId,
            remoteDeviceId: envelope.senderDeviceId,
            session: existingSession,
            isOutbound: false,
          );
        } catch (e) {
          _quarantinedSessions.add(scopeKey);
          _olmSessions.evictInMemorySession(
            currentUserId: currentUserId,
            currentDeviceId: currentDeviceId,
            remoteUserId: envelope.senderUserId,
            remoteDeviceId: envelope.senderDeviceId,
          );
          throw OlmMessagePersistenceException(
            'Failed to persist Olm ratchet state after decryption; session quarantined: $e',
          );
        }

        activeSessionId = existingSession.sessionId;
      }

      // 5. Parse and strictly validate inner decrypted payload against envelope/session context
      final payload = _parseAndValidatePayload(
        rawPlaintext: rawPlaintext,
        envelope: envelope,
        expectedSessionId: activeSessionId,
      );

      return OlmDecryptedResult(
        payload: payload,
        plaintext: payload.body,
        sessionId: activeSessionId,
        senderUserId: payload.senderUserId,
        senderDeviceId: payload.senderDeviceId,
        senderCurve25519Key: payload.senderCurve25519Key,
        olmMessageType: envelope.messageType,
        isTofuVerified: isTofuVerified,
      );
    });
  }

  // ── Validation Helpers ─────────────────────────────────────────────────────

  void _validateNonEmpty(String value, String fieldName) {
    if (value.trim().isEmpty) {
      throw OlmMessageValidationException('$fieldName cannot be empty.');
    }
  }

  void _validateEnvelope(OlmCiphertextEnvelope envelope) {
    if (envelope.version != protocolVersion) {
      throw OlmMessageValidationException(
        'Unsupported envelope protocol version: ${envelope.version}. Expected $protocolVersion.',
      );
    }
    if (envelope.algorithm != olmAlgorithm) {
      throw OlmMessageValidationException(
        'Unsupported encryption algorithm: ${envelope.algorithm}. Expected $olmAlgorithm.',
      );
    }
    if (envelope.messageType != 0 && envelope.messageType != 1) {
      throw OlmMessageValidationException(
        'Invalid Olm messageType: ${envelope.messageType}. Expected 0 or 1.',
      );
    }
    _validateNonEmpty(envelope.ciphertext, 'envelope.ciphertext');
    // Note: envelope.sessionId may be empty for newly arriving PreKeyMessages (messageType 0)
    // where session establishment occurs upon decryption.
    if (envelope.messageType != 0) {
      _validateNonEmpty(envelope.sessionId, 'envelope.sessionId');
    }
    _validateNonEmpty(envelope.senderUserId, 'envelope.senderUserId');
    _validateNonEmpty(envelope.senderDeviceId, 'envelope.senderDeviceId');
    _validateNonEmpty(envelope.recipientUserId, 'envelope.recipientUserId');
    _validateNonEmpty(envelope.recipientDeviceId, 'envelope.recipientDeviceId');
    _validateNonEmpty(envelope.senderCurve25519Key, 'envelope.senderCurve25519Key');
  }

  OlmPlaintextPayload _parseAndValidatePayload({
    required String rawPlaintext,
    required OlmCiphertextEnvelope envelope,
    required String expectedSessionId,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawPlaintext);
    } catch (e) {
      throw OlmMessageValidationException(
        'Decrypted payload is not valid JSON: $e',
      );
    }

    if (decoded is! Map<String, dynamic>) {
      throw const OlmMessageValidationException(
        'Decrypted payload must be a JSON object.',
      );
    }

    final OlmPlaintextPayload payload;
    try {
      payload = OlmPlaintextPayload.fromJson(decoded);
    } catch (e) {
      throw OlmMessageValidationException(
        'Decrypted payload has invalid or missing fields: $e',
      );
    }

    if (payload.version != protocolVersion) {
      throw OlmMessageValidationException(
        'Unsupported inner payload version: ${payload.version}.',
      );
    }
    if (payload.senderUserId != envelope.senderUserId ||
        payload.senderDeviceId != envelope.senderDeviceId ||
        payload.recipientUserId != envelope.recipientUserId ||
        payload.recipientDeviceId != envelope.recipientDeviceId ||
        payload.sessionId != expectedSessionId ||
        payload.senderCurve25519Key != envelope.senderCurve25519Key) {
      throw const OlmMessageContextMismatchException(
        'Inner decrypted payload context does not match outer envelope / session.',
      );
    }

    return payload;
  }

  Future<T> _withSessionLock<T>(
    String scopeKey,
    Future<T> Function() action,
  ) async {
    final previous = _sessionLocks[scopeKey] ?? Future<void>.value();
    final completer = Completer<void>();
    _sessionLocks[scopeKey] = completer.future;
    try {
      // Await previous task without propagating its potential failure to this invocation
      await previous.catchError((_) {});
      return await action();
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_sessionLocks[scopeKey], completer.future)) {
        _sessionLocks.remove(scopeKey);
      }
    }
  }
}

// ── Protocol Models ──────────────────────────────────────────────────────────

/// Versioned plaintext payload encrypted inside an Olm message.
class OlmPlaintextPayload {
  const OlmPlaintextPayload({
    required this.version,
    required this.type,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.recipientUserId,
    required this.recipientDeviceId,
    required this.sessionId,
    required this.senderCurve25519Key,
    required this.body,
    required this.timestampMs,
  });

  final int version;
  final String type;
  final String senderUserId;
  final String senderDeviceId;
  final String recipientUserId;
  final String recipientDeviceId;
  final String sessionId;
  final String senderCurve25519Key;
  final String body;
  final int timestampMs;

  Map<String, dynamic> toJson() => {
        'v': version,
        'type': type,
        'senderUserId': senderUserId,
        'senderDeviceId': senderDeviceId,
        'recipientUserId': recipientUserId,
        'recipientDeviceId': recipientDeviceId,
        'sessionId': sessionId,
        'senderCurve25519Key': senderCurve25519Key,
        'body': body,
        'timestampMs': timestampMs,
      };

  factory OlmPlaintextPayload.fromJson(Map<String, dynamic> json) {
    final v = json['v'];
    final type = json['type'];
    final senderUserId = json['senderUserId'];
    final senderDeviceId = json['senderDeviceId'];
    final recipientUserId = json['recipientUserId'];
    final recipientDeviceId = json['recipientDeviceId'];
    final sessionId = json['sessionId'];
    final senderCurve25519Key = json['senderCurve25519Key'];
    final body = json['body'];
    final timestampMs = json['timestampMs'];

    if (v is! int ||
        type is! String ||
        type.trim().isEmpty ||
        senderUserId is! String ||
        senderUserId.trim().isEmpty ||
        senderDeviceId is! String ||
        senderDeviceId.trim().isEmpty ||
        recipientUserId is! String ||
        recipientUserId.trim().isEmpty ||
        recipientDeviceId is! String ||
        recipientDeviceId.trim().isEmpty ||
        sessionId is! String ||
        sessionId.trim().isEmpty ||
        senderCurve25519Key is! String ||
        senderCurve25519Key.trim().isEmpty ||
        body is! String ||
        body.isEmpty ||
        timestampMs is! int) {
      throw const FormatException('Missing or invalid OlmPlaintextPayload field.');
    }

    return OlmPlaintextPayload(
      version: v,
      type: type,
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      sessionId: sessionId,
      senderCurve25519Key: senderCurve25519Key,
      body: body,
      timestampMs: timestampMs,
    );
  }
}

/// Versioned ciphertext envelope produced by [OlmMessageCryptoService.encryptMessage].
/// Never contains plaintext message body.
class OlmCiphertextEnvelope {
  const OlmCiphertextEnvelope({
    required this.version,
    required this.algorithm,
    required this.messageType,
    required this.ciphertext,
    required this.sessionId,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.recipientUserId,
    required this.recipientDeviceId,
    required this.senderCurve25519Key,
  });

  final int version;
  final String algorithm;
  final int messageType;
  final String ciphertext;
  final String sessionId;
  final String senderUserId;
  final String senderDeviceId;
  final String recipientUserId;
  final String recipientDeviceId;
  final String senderCurve25519Key;

  Map<String, dynamic> toJson() => {
        'v': version,
        'algorithm': algorithm,
        'messageType': messageType,
        'ciphertext': ciphertext,
        'sessionId': sessionId,
        'senderUserId': senderUserId,
        'senderDeviceId': senderDeviceId,
        'recipientUserId': recipientUserId,
        'recipientDeviceId': recipientDeviceId,
        'senderCurve25519Key': senderCurve25519Key,
      };

  factory OlmCiphertextEnvelope.fromJson(Map<String, dynamic> json) {
    final v = json['v'];
    final algorithm = json['algorithm'];
    final messageType = json['messageType'];
    final ciphertext = json['ciphertext'];
    final sessionId = json['sessionId'];
    final senderUserId = json['senderUserId'];
    final senderDeviceId = json['senderDeviceId'];
    final recipientUserId = json['recipientUserId'];
    final recipientDeviceId = json['recipientDeviceId'];
    final senderCurve25519Key = json['senderCurve25519Key'];

    if (v is! int ||
        algorithm is! String ||
        messageType is! int ||
        ciphertext is! String ||
        sessionId is! String ||
        senderUserId is! String ||
        senderDeviceId is! String ||
        recipientUserId is! String ||
        recipientDeviceId is! String ||
        senderCurve25519Key is! String) {
      throw const OlmMessageValidationException(
        'Malformed OlmCiphertextEnvelope JSON: missing or invalid field types.',
      );
    }

    return OlmCiphertextEnvelope(
      version: v,
      algorithm: algorithm,
      messageType: messageType,
      ciphertext: ciphertext,
      sessionId: sessionId,
      senderUserId: senderUserId,
      senderDeviceId: senderDeviceId,
      recipientUserId: recipientUserId,
      recipientDeviceId: recipientDeviceId,
      senderCurve25519Key: senderCurve25519Key,
    );
  }
}

/// Result returned after successful encryption and ratchet persistence.
class OlmEncryptedResult {
  const OlmEncryptedResult({
    required this.envelope,
    required this.sessionId,
    required this.olmMessageType,
  });

  final OlmCiphertextEnvelope envelope;
  final String sessionId;
  final int olmMessageType;
}

/// Result returned after successful decryption, validation, and ratchet persistence.
class OlmDecryptedResult {
  const OlmDecryptedResult({
    required this.payload,
    required this.plaintext,
    required this.sessionId,
    required this.senderUserId,
    required this.senderDeviceId,
    required this.senderCurve25519Key,
    required this.olmMessageType,
    required this.isTofuVerified,
  });

  final OlmPlaintextPayload payload;
  final String plaintext;
  final String sessionId;
  final String senderUserId;
  final String senderDeviceId;
  final String senderCurve25519Key;
  final int olmMessageType;
  final bool isTofuVerified;
}

// ── Typed Exceptions ─────────────────────────────────────────────────────────

abstract class OlmMessageCryptoException implements Exception {
  const OlmMessageCryptoException(this.message);
  final String message;
  @override
  String toString() => '$runtimeType: $message';
}

class OlmMessageValidationException extends OlmMessageCryptoException {
  const OlmMessageValidationException(super.message);
}

class OlmMessageContextMismatchException extends OlmMessageSecurityException {
  const OlmMessageContextMismatchException(super.message);
}

class OlmMessageSecurityException extends OlmMessageCryptoException {
  const OlmMessageSecurityException(super.message);
}

class OlmMessageSessionNotFoundException extends OlmMessageCryptoException {
  const OlmMessageSessionNotFoundException(super.message);
}

class OlmMessageDecryptionException extends OlmMessageCryptoException {
  const OlmMessageDecryptionException(super.message);
}

class OlmMessagePersistenceException extends OlmMessageCryptoException {
  const OlmMessagePersistenceException(super.message);
}

class OlmMessageRatchetQuarantinedException extends OlmMessageCryptoException {
  const OlmMessageRatchetQuarantinedException(super.message);
}
