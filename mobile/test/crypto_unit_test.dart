      // ignore_for_file: avoid_print, depend_on_referenced_packages

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:vodozemac/vodozemac.dart';

Uint8List _generateRandom32Bytes() {
  final random = Random.secure();
  return Uint8List.fromList(List<int>.generate(32, (_) => random.nextInt(256)));
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    try {
      await vod.init();
    } catch (e) {
      fail('Vodozemac native library failed to load during init(): $e');
    }

    if (!isInitialized()) {
      fail(
        'CRITICAL: Vodozemac native engine is NOT initialized! '
        'Actual cryptographic operations require native binaries (.dll / .so). '
        'Conditional skips have been strictly removed per Phase 1.1 requirements.',
      );
    }
  });

  group('Phase 1.1: Strict Native Cryptographic Runtime Verification', () {
    test('1. Check Vodozemac initialization status API', () {
      expect(isInitialized(), isTrue, reason: 'Vodozemac native engine must be initialized');
    });

    test('2. Verify Curve25519 and Ed25519 public key conversion APIs', () {
      final rawBytes = _generateRandom32Bytes();
      final unpaddedB64 = base64Encode(rawBytes).replaceAll('=', '');

      final curveKey = Curve25519PublicKey.fromBytes(rawBytes);
      expect(curveKey.toBase64(), equals(unpaddedB64));
      expect(curveKey.toBytes(), equals(rawBytes));

      // Use a real generated Ed25519 public key to verify bytes/base64 roundtrip
      final sampleAccount = Account();
      final sampleEd = sampleAccount.ed25519Key;
      final edBytes = sampleEd.toBytes();
      final edB64 = sampleEd.toBase64();

      final edKey = Ed25519PublicKey.fromBytes(edBytes);
      expect(edKey.toBase64(), equals(edB64));
      expect(edKey.toBytes(), equals(edBytes));

      final edFromB64 = Ed25519PublicKey.fromBase64(edB64);
      expect(edFromB64.toBase64(), equals(edB64));
      expect(edFromB64.toBytes(), equals(edBytes));

      final fromB64 = Curve25519PublicKey.fromBase64(curveKey.toBase64());
      expect(fromB64.toBase64(), equals(curveKey.toBase64()));
      expect(fromB64.toBytes(), equals(rawBytes));
    });

    test('3. Account creation, identity keys, one-time keys, and fallback keys', () {
      final account = Account();
      expect(account, isNotNull);

      // Verify Ed25519 signing key and Curve25519 key agreement separation
      final idKeys = account.identityKeys;
      expect(idKeys.ed25519.toBase64(), isNotEmpty);
      expect(idKeys.curve25519.toBase64(), isNotEmpty);
      expect(idKeys.ed25519.toBase64(), isNot(equals(idKeys.curve25519.toBase64())));

      // Generate 25 One-Time Prekeys
      account.generateOneTimeKeys(25);
      final otks = account.oneTimeKeys;
      expect(otks.length, greaterThanOrEqualTo(25));
      for (final entry in otks.entries) {
        expect(entry.key, isNotEmpty);
        expect(entry.value.toBase64(), isNotEmpty);
      }

      // Generate Fallback Key
      account.generateFallbackKey();
      final fbKey = account.fallbackKey;
      expect(fbKey.length, equals(1));
    });

    test('4. Encrypted account pickle creation and restoration verification', () {
      final account = Account();
      account.generateOneTimeKeys(10);
      final originalEd25519 = account.ed25519Key.toBase64();
      final originalCurve25519 = account.curve25519Key.toBase64();

      // Pickle with 32-byte AES key
      final pickleKey = _generateRandom32Bytes();
      final encryptedPickle = account.toPickleEncrypted(pickleKey);
      expect(encryptedPickle, isNotEmpty);

      // Restore account from pickle
      final restoredAccount = Account.fromPickleEncrypted(
        pickle: encryptedPickle,
        pickleKey: pickleKey,
      );

      // Restored account identity keys must remain invariant
      expect(restoredAccount.ed25519Key.toBase64(), equals(originalEd25519));
      expect(restoredAccount.curve25519Key.toBase64(), equals(originalCurve25519));

      // Attempt restore with wrong key -> must throw
      final wrongKey = _generateRandom32Bytes();
      expect(
        () => Account.fromPickleEncrypted(
          pickle: encryptedPickle,
          pickleKey: wrongKey,
        ),
        throwsA(anything),
      );
    });

    test('5. 1:1 Olm Session establishment, multi-message exchange, and pickle persistence', () {
      // 1. Initialize two independent accounts
      final aliceAccount = Account();
      final bobAccount = Account();
      bobAccount.generateOneTimeKeys(5);

      final bobOtk = bobAccount.oneTimeKeys.values.first;

      // 2. Alice creates outbound session using Bob's keys
      final aliceSession = aliceAccount.createOutboundSession(
        identityKey: bobAccount.curve25519Key,
        oneTimeKey: bobOtk,
      );
      expect(aliceSession.sessionId, isNotEmpty);

      // 3. Alice encrypts initial inquiry message (PreKeyMessage type 0)
      const inquiryPlaintext = 'Hello Bob! Need a photographer for Dec 15 in Chennai.';
      final message1 = aliceSession.encrypt(inquiryPlaintext);
      expect(message1.messageType, equals(0)); // PreKeyMessage
      expect(message1.ciphertext, isNotEmpty);

      // 4. Bob creates inbound session from Alice's prekey message
      final bobInbound = bobAccount.createInboundSession(
        theirIdentityKey: aliceAccount.curve25519Key,
        preKeyMessageBase64: message1.ciphertext,
      );
      expect(bobInbound.plaintext, equals(inquiryPlaintext));
      final bobSession = bobInbound.session;
      expect(bobSession.sessionId, equals(aliceSession.sessionId));

      // 5. Bob replies to Alice (Regular OlmMessage type 1)
      const replyPlaintext = 'Hi Alice! Dec 15 is available. Let me send pricing.';
      final message2 = bobSession.encrypt(replyPlaintext);
      expect(message2.messageType, equals(1)); // Normal OlmMessage
      expect(message2.ciphertext, isNotEmpty);

      // 6. Alice decrypts Bob's response
      final decryptedReply = aliceSession.decrypt(
        messageType: message2.messageType,
        ciphertext: message2.ciphertext,
      );
      expect(decryptedReply, equals(replyPlaintext));

      // 7. Test Session and Account Persistence (Pickle -> Restore -> Continue Exchange)
      final sessionPickleKey = _generateRandom32Bytes();
      final aliceSessionPickle = aliceSession.toPickleEncrypted(sessionPickleKey);
      final bobSessionPickle = bobSession.toPickleEncrypted(sessionPickleKey);

      final restoredAliceSession = Session.fromPickleEncrypted(
        pickle: aliceSessionPickle,
        pickleKey: sessionPickleKey,
      );
      final restoredBobSession = Session.fromPickleEncrypted(
        pickle: bobSessionPickle,
        pickleKey: sessionPickleKey,
      );

      // 8. Continue message exchange using restored session state
      const followUpPlaintext = 'Great! Can we schedule a pre-event call tomorrow?';
      final message3 = restoredAliceSession.encrypt(followUpPlaintext);
      expect(message3.messageType, equals(1));

      final decryptedFollowUp = restoredBobSession.decrypt(
        messageType: message3.messageType,
        ciphertext: message3.ciphertext,
      );
      expect(decryptedFollowUp, equals(followUpPlaintext));
    });

    test('6. Group Megolm Session creation, export, and encryption/decryption round-trip', () {
      final outboundGroup = GroupSession();
      expect(outboundGroup.sessionId, isNotEmpty);
      expect(outboundGroup.messageIndex, equals(0));

      final sessionKey = outboundGroup.sessionKey;
      expect(sessionKey, isNotEmpty);

      final inboundGroup = InboundGroupSession(sessionKey);
      expect(inboundGroup.sessionId, equals(outboundGroup.sessionId));

      const groupMessage = 'Shoot coordinates: {"lat": 13.0827, "lng": 80.2707}';
      final groupCiphertext = outboundGroup.encrypt(groupMessage);
      expect(groupCiphertext, isNotEmpty);
      expect(outboundGroup.messageIndex, equals(1));

      final decrypted = inboundGroup.decrypt(groupCiphertext);
      expect(decrypted.plaintext, equals(groupMessage));
      expect(decrypted.messageIndex, equals(0));
    });
  });
}
