// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lumen_studio/app/models/encrypted_attachment.dart';
import 'package:lumen_studio/app/services/encrypted_media_service.dart';
import 'package:lumen_studio/app/services/local_message_store.dart';
import 'package:lumen_studio/app/services/olm_message_crypto_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ── In-memory SecureStorageAdapter for tests ──────────────────────────────────

class _InMemorySecureAdapter implements SecureStorageAdapter {
  final Map<String, String> _data = {};

  @override
  Future<void> write({required String key, required String value}) async {
    _data[key] = value;
  }

  @override
  Future<String?> read({required String key}) async => _data[key];

  @override
  Future<void> delete({required String key}) async {
    _data.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _data.clear();
  }
}

// ── Minimal stub OlmCiphertextEnvelope for store calls ───────────────────────

OlmCiphertextEnvelope _dummyEnvelope() {
  return const OlmCiphertextEnvelope(
    version: 1,
    algorithm: 'm.olm.v1.curve25519-aes-sha2',
    messageType: 1,
    ciphertext: 'dummy_ciphertext_base64',
    sessionId: 'dummy_session_id',
    senderUserId: 'alice',
    senderDeviceId: 'alice_device_1',
    recipientUserId: 'bob',
    recipientDeviceId: 'bob_device_1',
    senderCurve25519Key: 'dummy_curve25519_key',
  );
}

// ── Helpers ───────────────────────────────────────────────────────────────────

LocalMessageStore _makeStore() {
  SharedPreferences.setMockInitialValues({});
  return LocalMessageStore(secureStorage: _InMemorySecureAdapter());
}

void main() {
  group('EncryptedMediaService — Encryption & Decryption Roundtrip', () {
    late EncryptedMediaService service;

    setUp(() {
      service = EncryptedMediaService();
    });

    test('encrypts and decrypts arbitrary file bytes correctly', () async {
      final plaintext =
          'Secret client blueprint data: ${List.filled(100, 'X').join()}';
      final fileBytes = Uint8List.fromList(utf8.encode(plaintext));

      final pkg = await service.encryptFileBytes(
        plaintextBytes: fileBytes,
        fileName: 'blueprint.pdf',
        mimeType: 'application/pdf',
      );

      expect(pkg.ciphertextBytes, isNotEmpty);
      expect(pkg.ciphertextBytes, isNot(equals(fileBytes)));
      expect(pkg.attachment.ciphertextSha256, isNotEmpty);
      expect(pkg.attachment.aesKeyBase64, isNotEmpty);
      expect(pkg.attachment.ivBase64, isNotEmpty);
      expect(pkg.attachment.authTagBase64, isNotEmpty);
      expect(pkg.attachment.fileSize, equals(fileBytes.length));
      expect(pkg.attachment.mimeType, equals('application/pdf'));

      final decrypted = await service.decryptFileBytes(
        ciphertextBytes: pkg.ciphertextBytes,
        attachment: pkg.attachment,
      );

      expect(utf8.decode(decrypted), equals(plaintext));
    });

    test('rejects tampered ciphertext with AttachmentIntegrityException', () async {
      final fileBytes = Uint8List.fromList(utf8.encode('Top confidential file'));
      final pkg = await service.encryptFileBytes(
        plaintextBytes: fileBytes,
        fileName: 'confidential.txt',
        mimeType: 'text/plain',
      );

      final tampered = Uint8List.fromList(pkg.ciphertextBytes);
      tampered[0] ^= 0xFF;

      await expectLater(
        () => service.decryptFileBytes(
          ciphertextBytes: tampered,
          attachment: pkg.attachment,
        ),
        throwsA(isA<AttachmentIntegrityException>()),
      );
    });

    test('rejects mismatched auth tag with AttachmentDecryptionException', () async {
      final fileBytes = Uint8List.fromList(utf8.encode('Another secret'));
      final pkg = await service.encryptFileBytes(
        plaintextBytes: fileBytes,
        fileName: 'secret.txt',
        mimeType: 'text/plain',
      );

      // Keep ciphertext SHA-256 valid but corrupt the auth tag inside attachment.
      // Build a new ciphertext with the original bytes (SHA matches),
      // but swap the auth tag so GCM decryption fails.
      final badTagAttachment = pkg.attachment.copyWith(
        // Replace the last 16 bytes of authTag with zeros
        authTagBase64: base64Encode(Uint8List(16)),
      );

      // Also recompute ciphertextSha256 to match the tampered payload
      // by reusing the original ciphertextBytes unchanged —
      // SHA matches but GCM tag mismatch causes decrypt failure.
      await expectLater(
        () => service.decryptFileBytes(
          ciphertextBytes: pkg.ciphertextBytes,
          attachment: badTagAttachment,
        ),
        throwsA(isA<AttachmentDecryptionException>()),
      );
    });

    test('enforces 25 MB file size limit', () async {
      final largeBytes = Uint8List(25 * 1024 * 1024 + 1);

      await expectLater(
        () => service.encryptFileBytes(
          plaintextBytes: largeBytes,
          fileName: 'too_large.mp4',
          mimeType: 'video/mp4',
        ),
        throwsA(isA<AttachmentSizeExceededException>()),
      );
    });

    test('rejects unsupported MIME type', () async {
      final bytes = Uint8List.fromList([1, 2, 3]);

      await expectLater(
        () => service.encryptFileBytes(
          plaintextBytes: bytes,
          fileName: 'malware.exe',
          mimeType: 'application/x-msdownload',
        ),
        throwsA(isA<AttachmentMimeValidationException>()),
      );
    });

    test('rejects empty file', () async {
      await expectLater(
        () => service.encryptFileBytes(
          plaintextBytes: Uint8List(0),
          fileName: 'empty.txt',
          mimeType: 'text/plain',
        ),
        throwsA(isA<AttachmentValidationException>()),
      );
    });
  });

  group('EncryptedMediaService — Upload', () {
    test('uploads only ciphertext and receives CDN URL', () async {
      final mockClient = MockClient((request) async {
        // Verify only the binary upload endpoint is called, not any plaintext endpoint.
        expect(request.url.path, endsWith('/chat/media/upload'));
        return http.Response(
          jsonEncode({
            'success': true,
            'url': 'https://cdn.example.com/attachments/enc_blob_123.bin',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = EncryptedMediaService(httpClient: mockClient);

      final dummyCiphertext = Uint8List.fromList([10, 20, 30, 40, 50]);
      final url = await service.uploadCiphertext(
        ciphertextBytes: dummyCiphertext,
        fileName: 'enc_blob.bin',
        token: 'test_bearer_token',
      );

      expect(url, equals('https://cdn.example.com/attachments/enc_blob_123.bin'));
    });
  });

  group('LocalMessageStore — Attachment Persistence', () {
    test('persistOutgoingBeforeTransport stores message with EncryptedAttachment', () async {
      final store = _makeStore();

      final attachment = EncryptedAttachment(
        url: 'https://cdn.example.com/attachments/enc_1.bin',
        fileName: 'report.pdf',
        mimeType: 'application/pdf',
        fileSize: 1024,
        ciphertextSha256: 'sha256_dummy_1',
        aesKeyBase64: 'key_dummy',
        ivBase64: 'iv_dummy',
        authTagBase64: 'tag_dummy',
        localPath: '/local/cache/report.pdf',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_device_1',
        clientMessageId: 'msg_att_1',
        conversationId: 'conv_1',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_device_1',
        plaintext: 'Here is the report',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
        attachment: attachment,
      );

      expect(msg.attachment, isNotNull);
      expect(msg.attachment!.fileName, equals('report.pdf'));
      expect(msg.attachment!.localPath, equals('/local/cache/report.pdf'));
      expect(msg.attachment!.mimeType, equals('application/pdf'));

      final loaded = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_1',
      );
      expect(loaded.length, equals(1));
      expect(loaded.first.attachment, isNotNull);
      expect(loaded.first.attachment!.fileName, equals('report.pdf'));
    });

    test('persistIncomingAfterDecryption auto-parses structured JSON payload', () async {
      final store = _makeStore();

      final attachmentJson = {
        'url': 'https://cdn.example.com/enc_99.bin',
        'fileName': 'photo.jpg',
        'mimeType': 'image/jpeg',
        'fileSize': 2048,
        'ciphertextSha256': 'sha256_sample',
        'aesKeyBase64': 'key_sample',
        'ivBase64': 'iv_sample',
        'authTagBase64': 'tag_sample',
      };

      final structuredPayload = jsonEncode({
        'body': 'Check out this photo!',
        'attachment': attachmentJson,
      });

      final incoming = await store.persistIncomingAfterDecryption(
        currentUserId: 'alice',
        currentDeviceId: 'alice_device_1',
        clientMessageId: 'client_msg_srv_10',
        serverMessageId: 'srv_msg_10',
        conversationId: 'conv_2',
        senderUserId: 'bob',
        senderDeviceId: 'bob_device_1',
        plaintext: structuredPayload,
        olmMessageType: 1,
      );

      expect(incoming.body, equals('Check out this photo!'));
      expect(incoming.attachment, isNotNull);
      expect(incoming.attachment!.fileName, equals('photo.jpg'));
      expect(incoming.attachment!.isImage, isTrue);

      final loaded = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_2',
      );
      expect(loaded.length, equals(1));
      expect(loaded.first.attachment!.fileName, equals('photo.jpg'));
    });

    test('updateMessageAttachment updates localPath and downloadState', () async {
      final store = _makeStore();

      final attachment = EncryptedAttachment(
        url: 'https://cdn.example.com/enc_update.bin',
        fileName: 'doc.pdf',
        mimeType: 'application/pdf',
        fileSize: 4096,
        ciphertextSha256: 'sha256_orig',
        aesKeyBase64: 'key_orig',
        ivBase64: 'iv_orig',
        authTagBase64: 'tag_orig',
      );

      final msg = await store.persistOutgoingBeforeTransport(
        currentUserId: 'alice',
        currentDeviceId: 'alice_device_1',
        clientMessageId: 'msg_update_test',
        conversationId: 'conv_update',
        recipientUserId: 'bob',
        recipientDeviceId: 'bob_device_1',
        plaintext: 'Document',
        envelope: _dummyEnvelope(),
        olmMessageType: 1,
        attachment: attachment,
      );

      final updatedAttachment = attachment.copyWith(
        localPath: '/data/user/0/cache/doc.pdf',
        downloadState: AttachmentDownloadState.downloaded,
      );

      await store.updateMessageAttachment(
        currentUserId: 'alice',
        localId: msg.localId,
        attachment: updatedAttachment,
      );

      final loaded = await store.getConversationMessages(
        userId: 'alice',
        conversationId: 'conv_update',
      );
      expect(loaded.first.attachment!.localPath, equals('/data/user/0/cache/doc.pdf'));
      expect(
        loaded.first.attachment!.downloadState,
        equals(AttachmentDownloadState.downloaded),
      );
    });
  });

  group('EncryptedAttachment model', () {
    test('toJson/fromJson roundtrip preserves all fields', () {
      const att = EncryptedAttachment(
        url: 'https://cdn.example.com/x.bin',
        fileName: 'sample.jpg',
        mimeType: 'image/jpeg',
        fileSize: 512,
        ciphertextSha256: 'abc123',
        aesKeyBase64: 'keyXYZ',
        ivBase64: 'ivABC',
        authTagBase64: 'tagDEF',
        localPath: '/cache/sample.jpg',
        uploadState: AttachmentUploadState.uploaded,
        downloadState: AttachmentDownloadState.downloaded,
      );

      final json = att.toJson();
      final restored = EncryptedAttachment.fromJson(json);

      expect(restored.url, equals(att.url));
      expect(restored.fileName, equals(att.fileName));
      expect(restored.mimeType, equals(att.mimeType));
      expect(restored.fileSize, equals(att.fileSize));
      expect(restored.ciphertextSha256, equals(att.ciphertextSha256));
      expect(restored.aesKeyBase64, equals(att.aesKeyBase64));
      expect(restored.ivBase64, equals(att.ivBase64));
      expect(restored.authTagBase64, equals(att.authTagBase64));
      expect(restored.localPath, equals(att.localPath));
      expect(restored.uploadState, equals(att.uploadState));
      expect(restored.downloadState, equals(att.downloadState));
    });

    test('isImage, isVideo, isPdf helpers correct', () {
      const img = EncryptedAttachment(
        url: '', fileName: 'test.jpg', mimeType: 'image/jpeg', fileSize: 1,
        ciphertextSha256: '', aesKeyBase64: '', ivBase64: '', authTagBase64: '',
      );
      expect(img.isImage, isTrue);
      expect(img.isVideo, isFalse);
      expect(img.isPdf, isFalse);

      const pdf = EncryptedAttachment(
        url: '', fileName: 'test.pdf', mimeType: 'application/pdf', fileSize: 1,
        ciphertextSha256: '', aesKeyBase64: '', ivBase64: '', authTagBase64: '',
      );
      expect(pdf.isPdf, isTrue);
      expect(pdf.isImage, isFalse);
    });

    test('formattedSize returns correct human-readable string', () {
      const tiny = EncryptedAttachment(
        url: '', fileName: 'x', mimeType: 'text/plain', fileSize: 500,
        ciphertextSha256: '', aesKeyBase64: '', ivBase64: '', authTagBase64: '',
      );
      expect(tiny.formattedSize, equals('500 B'));

      const kilo = EncryptedAttachment(
        url: '', fileName: 'x', mimeType: 'text/plain', fileSize: 2048,
        ciphertextSha256: '', aesKeyBase64: '', ivBase64: '', authTagBase64: '',
      );
      expect(kilo.formattedSize, equals('2.0 KB'));

      const mega = EncryptedAttachment(
        url: '', fileName: 'x', mimeType: 'text/plain', fileSize: 3 * 1024 * 1024,
        ciphertextSha256: '', aesKeyBase64: '', ivBase64: '', authTagBase64: '',
      );
      expect(mega.formattedSize, equals('3.0 MB'));
    });
  });
}
