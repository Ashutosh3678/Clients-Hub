import 'package:flutter_test/flutter_test.dart';
import 'package:lumen_studio/app/providers/chat_provider.dart';
import 'package:lumen_studio/app/services/api_service.dart';
import 'package:lumen_studio/app/services/crypto_account_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Regression tests for "message typed, nothing sent, nothing shown".
void main() {
  group('sending never fails silently', () {
    late ChatProvider provider;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      provider = ChatProvider(store: LocalMessageStore(prefs: prefs));
    });

    test('signed out: sendMessage throws instead of returning quietly', () async {
      await expectLater(
        provider.sendMessage(
          conversationId: '64b000000000000000000001',
          plaintext: 'hello',
          recipientUserId: '64b000000000000000000002',
          recipientDeviceId: 'dev_x_1234abcd',
          clientMessageId: 'msg_1234567890',
        ),
        throwsA(isA<SecureChatUnavailableException>()),
      );
    });

    test('no secure-chat error before setup has run', () {
      expect(provider.secureChatError, isNull);
    });
  });

  group('key-claim failures are explained to the user', () {
    String describe(Object e, {String? setupError}) =>
        ChatProvider.describeKeyClaimError(e, setupError: setupError);

    test('recipient never published keys (404 BUNDLE_NOT_FOUND / NO_ACTIVE_DEVICE)', () {
      final msg = describe(
        const ApiException('Recipient device has no published key bundle.', statusCode: 404),
      );
      expect(msg, contains("hasn't set up secure chat yet"));
    });

    test('recipient keys exhausted (409)', () {
      expect(
        describe(const ApiException('exhausted', statusCode: 409)),
        contains('need refreshing'),
      );
    });

    test('this phone cannot run the encryption engine', () {
      const setup =
          "Secure chat can't start on this phone: the encryption engine failed to load.";
      expect(
        describe(const CryptoAccountNotReadyException('no account'), setupError: setup),
        setup,
      );
      expect(
        describe(const CryptoAccountNotReadyException('no account')),
        contains('on this phone'),
      );
    });

    test('network trouble', () {
      expect(
        describe(const ApiException('offline', statusCode: 0)),
        contains("Couldn't reach the server"),
      );
      expect(describe(Exception('socket closed')), contains("Couldn't start a secure chat session"));
    });

    test('the exception carries a user-facing message', () {
      const e = SecureChatUnavailableException('Try again');
      expect(e.message, 'Try again');
      expect(e.toString(), 'Try again');
    });
  });
}
