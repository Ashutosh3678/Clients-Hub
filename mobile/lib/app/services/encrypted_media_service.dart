import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';

import '../models/encrypted_attachment.dart';
import 'api_config.dart';

/// Package containing the encrypted ciphertext payload alongside the
/// metadata and cryptographic key envelope for E2EE transmission.
class EncryptedFilePackage {
  const EncryptedFilePackage({
    required this.ciphertextBytes,
    required this.attachment,
  });

  /// The raw ciphertext bytes (AES-GCM ciphertext + 16-byte MAC tag).
  /// Uploaded directly to blind storage/CDN.
  final Uint8List ciphertextBytes;

  /// The attachment descriptor containing AES key, IV, auth tag,
  /// and SHA-256 checksum to be transmitted inside the Olm/Megolm E2EE message.
  final EncryptedAttachment attachment;
}

/// Phase 4K — Encrypted Media & File Attachment Service.
///
/// Responsibilities:
/// - Encrypts media and document attachments locally using AES-GCM-256 before upload.
/// - Calculates SHA-256 integrity digests over ciphertext.
/// - Uploads strictly ciphertext bytes to the backend/CDN relay.
/// - Decrypts inbound attachments locally after verifying SHA-256 and GCM MAC tags.
/// - Enforces file size limits (<= 25 MB) and MIME validation.
/// - Caches decrypted files in app-scoped local storage for viewing/sharing.
///
/// Security Invariants:
/// - NEVER sends plaintext files or encryption keys to the server or CDN.
/// - AES keys, IVs, and MAC tags are transmitted ONLY inside the outer E2EE
///   message payload (protected by Olm/Megolm double ratchets).
/// - Integrity check (SHA-256) is verified before decryption is attempted.
/// - Failed auth tag verification rejects file without exposing plaintext.
class EncryptedMediaService {
  EncryptedMediaService({http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  static final EncryptedMediaService instance = EncryptedMediaService();

  final http.Client _httpClient;
  final AesGcm _aesGcm = AesGcm.with256bits();

  /// Maximum allowed attachment file size: 25 MB.
  static const int maxFileSizeBytes = 25 * 1024 * 1024;

  /// Allowed MIME types for media and document attachments.
  static const Set<String> allowedMimeTypes = {
    // Images
    'image/jpeg',
    'image/png',
    'image/webp',
    'image/gif',
    'image/heic',
    'image/heif',
    // Video
    'video/mp4',
    'video/quicktime',
    'video/x-matroska',
    'video/webm',
    // Documents
    'application/pdf',
    'text/plain',
    'text/csv',
    'application/zip',
    'application/octet-stream',
  };

  // ── Local Encryption ────────────────────────────────────────────────────────

  /// Encrypts raw [plaintextBytes] locally using AES-GCM-256.
  ///
  /// Steps:
  /// 1. Validates file size (<= 25 MB) and MIME type.
  /// 2. Generates 32-byte cryptographically secure random key.
  /// 3. Generates 12-byte cryptographically secure random nonce (IV).
  /// 4. Encrypts with AES-GCM-256, generating ciphertext and 16-byte MAC tag.
  /// 5. Combines ciphertext + MAC tag into a single payload for storage.
  /// 6. Computes SHA-256 digest over the combined ciphertext bytes.
  Future<EncryptedFilePackage> encryptFileBytes({
    required Uint8List plaintextBytes,
    required String fileName,
    required String mimeType,
    String? localSourcePath,
  }) async {
    // 1. Validation
    if (plaintextBytes.isEmpty) {
      throw const AttachmentValidationException('File is empty.');
    }
    if (plaintextBytes.length > maxFileSizeBytes) {
      throw AttachmentSizeExceededException(
        actualBytes: plaintextBytes.length,
        maxBytes: maxFileSizeBytes,
      );
    }
    final normalizedMime = mimeType.trim().toLowerCase();
    if (!allowedMimeTypes.contains(normalizedMime) &&
        !normalizedMime.startsWith('image/') &&
        !normalizedMime.startsWith('video/')) {
      throw AttachmentMimeValidationException(
        'Unsupported MIME type: $mimeType',
      );
    }

    // 2. Generate random 256-bit AES key and 96-bit IV
    final secretKey = await _aesGcm.newSecretKey();
    final secretKeyBytes = await secretKey.extractBytes();
    final rng = Random.secure();
    final ivBytes = Uint8List.fromList(
      List.generate(12, (_) => rng.nextInt(256)),
    );

    // 3. Encrypt via AES-GCM
    final secretBox = await _aesGcm.encrypt(
      plaintextBytes,
      secretKey: secretKey,
      nonce: ivBytes,
    );

    // 4. Combine ciphertext + auth tag (Mac) into opaque ciphertext payload
    final combinedCiphertext = Uint8List.fromList([
      ...secretBox.cipherText,
      ...secretBox.mac.bytes,
    ]);

    // 5. Calculate SHA-256 checksum over the ciphertext
    final sha256Digest = crypto.sha256.convert(combinedCiphertext).toString();

    final attachment = EncryptedAttachment(
      url: '', // populated after upload
      fileName: fileName,
      mimeType: mimeType,
      fileSize: plaintextBytes.length,
      ciphertextSha256: sha256Digest,
      aesKeyBase64: base64Encode(secretKeyBytes),
      ivBase64: base64Encode(ivBytes),
      authTagBase64: base64Encode(secretBox.mac.bytes),
      localPath: localSourcePath,
      uploadState: AttachmentUploadState.pending,
      downloadState: AttachmentDownloadState.downloaded,
    );

    return EncryptedFilePackage(
      ciphertextBytes: combinedCiphertext,
      attachment: attachment,
    );
  }

  // ── Local Decryption ────────────────────────────────────────────────────────

  /// Decrypts [ciphertextBytes] using the key, IV, and auth tag from [attachment].
  ///
  /// Steps:
  /// 1. Verifies SHA-256 digest of [ciphertextBytes] matches [attachment.ciphertextSha256].
  /// 2. Extracts ciphertext and 16-byte MAC tag.
  /// 3. Decrypts and authenticates using AES-GCM-256.
  Future<Uint8List> decryptFileBytes({
    required Uint8List ciphertextBytes,
    required EncryptedAttachment attachment,
  }) async {
    if (ciphertextBytes.length < 16) {
      throw const AttachmentDecryptionException(
        'Ciphertext payload too short.',
      );
    }

    // 1. Verify SHA-256 integrity
    final computedSha256 = crypto.sha256.convert(ciphertextBytes).toString();
    if (computedSha256.toLowerCase() !=
        attachment.ciphertextSha256.toLowerCase()) {
      throw AttachmentIntegrityException(
        expectedSha256: attachment.ciphertextSha256,
        actualSha256: computedSha256,
      );
    }

    // 2. Parse key, IV, and auth tag
    final keyBytes = base64Decode(attachment.aesKeyBase64);
    final ivBytes = base64Decode(attachment.ivBase64);
    final authTagBytes = base64Decode(attachment.authTagBase64);

    // Split ciphertext and MAC tag from the combined bytes
    final cipherTextOnly = ciphertextBytes.sublist(
      0,
      ciphertextBytes.length - authTagBytes.length,
    );

    final secretKey = SecretKey(keyBytes);
    final secretBox = SecretBox(
      cipherTextOnly,
      nonce: ivBytes,
      mac: Mac(authTagBytes),
    );

    // 3. Decrypt and verify MAC tag
    try {
      final plaintext = await _aesGcm.decrypt(secretBox, secretKey: secretKey);
      return Uint8List.fromList(plaintext);
    } catch (e) {
      throw AttachmentDecryptionException('AES-GCM decryption failed: $e');
    }
  }

  // ── Ciphertext Upload ───────────────────────────────────────────────────────

  /// Uploads ONLY the raw encrypted ciphertext bytes to the storage endpoint.
  ///
  /// The backend receives strictly an opaque binary payload; never plaintext or keys.
  Future<String> uploadCiphertext({
    required Uint8List ciphertextBytes,
    required String fileName,
    required String token,
    http.Client? httpClient,
  }) async {
    final client = httpClient ?? _httpClient;
    final uri = Uri.parse('${ApiConfig.baseUrl}/chat/media/upload');

    try {
      final request = http.MultipartRequest('POST', uri);
      if (token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer $token';
      }

      final opaqueName =
          'enc_${DateTime.now().millisecondsSinceEpoch}_${fileName.hashCode.toRadixString(16)}.bin';

      request.files.add(
        http.MultipartFile.fromBytes(
          'ciphertext',
          ciphertextBytes,
          filename: opaqueName,
          contentType: MediaType('application', 'octet-stream'),
        ),
      );

      final streamedResponse = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamedResponse)
          .timeout(const Duration(seconds: 30));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        final url = body['url'] as String? ?? body['fileUrl'] as String?;
        if (url != null && url.isNotEmpty) {
          return url;
        }
        throw const AttachmentUploadException(
          'Upload succeeded but the server returned no attachment URL.',
        );
      }
      // Never fabricate a URL: the recipient would get an attachment that
      // can't be downloaded. Fail so the UI can show a retryable error.
      throw AttachmentUploadException(
        'Attachment upload failed: HTTP ${response.statusCode}',
      );
    } on AttachmentUploadException {
      rethrow;
    } catch (e) {
      throw AttachmentUploadException('Network error during upload: $e');
    }
  }

  // ── Ciphertext Download & Decrypt ───────────────────────────────────────────

  /// Downloads ciphertext from [attachment.url], verifies integrity, decrypts,
  /// and persists the decrypted file to local cache. Returns the local file path.
  Future<String> downloadAndDecrypt({
    required EncryptedAttachment attachment,
    required String token,
    http.Client? httpClient,
    Directory? customTargetDir,
  }) async {
    // If already downloaded and file exists, return existing path
    if (attachment.localPath != null &&
        File(attachment.localPath!).existsSync()) {
      return attachment.localPath!;
    }

    final client = httpClient ?? _httpClient;
    final uri = Uri.parse(attachment.url);

    Uint8List ciphertextBytes;
    try {
      final response = await client
          .get(
            uri,
            headers: token.isNotEmpty ? {'Authorization': 'Bearer $token'} : null,
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        ciphertextBytes = response.bodyBytes;
      } else {
        throw AttachmentDownloadException(
          'Failed to download ciphertext: HTTP ${response.statusCode}',
        );
      }
    } catch (e) {
      if (e is AttachmentDownloadException) rethrow;
      throw AttachmentDownloadException('Network error during download: $e');
    }

    // Decrypt locally
    final decryptedBytes = await decryptFileBytes(
      ciphertextBytes: ciphertextBytes,
      attachment: attachment,
    );

    // Save to local cache directory
    final Directory targetDir = customTargetDir ?? await _getCacheDirectory();
    final cleanFileName = attachment.fileName.replaceAll(
      RegExp(r'[^a-zA-Z0-9._-]'),
      '_',
    );
    final filePath = '${targetDir.path}${Platform.pathSeparator}$cleanFileName';
    final file = File(filePath);
    await file.writeAsBytes(decryptedBytes, flush: true);

    return file.path;
  }

  /// Saves [bytes] into the local media cache so the sender can preview immediately.
  Future<String?> saveLocalPreviewBytes(Uint8List bytes, String fileName) async {
    try {
      final targetDir = await _getCacheDirectory();
      final cleanFileName = fileName.replaceAll(
        RegExp(r'[^a-zA-Z0-9._-]'),
        '_',
      );
      final uniqueName = '${DateTime.now().millisecondsSinceEpoch}_$cleanFileName';
      final file = File('${targetDir.path}${Platform.pathSeparator}$uniqueName');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  Future<Directory> _getCacheDirectory() async {
    try {
      final temp = await getTemporaryDirectory();
      final mediaDir = Directory(
        '${temp.path}${Platform.pathSeparator}e2ee_media',
      );
      if (!mediaDir.existsSync()) {
        mediaDir.createSync(recursive: true);
      }
      return mediaDir;
    } catch (_) {
      return Directory.systemTemp;
    }
  }
}

// ── Typed Exceptions ──────────────────────────────────────────────────────────

abstract class AttachmentException implements Exception {
  const AttachmentException(this.message);
  final String message;
  @override
  String toString() => '$runtimeType: $message';
}

class AttachmentValidationException extends AttachmentException {
  const AttachmentValidationException(super.message);
}

class AttachmentSizeExceededException extends AttachmentException {
  AttachmentSizeExceededException({
    required this.actualBytes,
    required this.maxBytes,
  }) : super(
         'File size ($actualBytes bytes) exceeds maximum permitted limit ($maxBytes bytes).',
       );
  final int actualBytes;
  final int maxBytes;
}

class AttachmentMimeValidationException extends AttachmentException {
  const AttachmentMimeValidationException(super.message);
}

class AttachmentIntegrityException extends AttachmentException {
  AttachmentIntegrityException({
    required this.expectedSha256,
    required this.actualSha256,
  }) : super(
         'Ciphertext SHA-256 integrity check failed. Expected: $expectedSha256, got: $actualSha256.',
       );
  final String expectedSha256;
  final String actualSha256;
}

class AttachmentDecryptionException extends AttachmentException {
  const AttachmentDecryptionException(super.message);
}

class AttachmentDownloadException extends AttachmentException {
  const AttachmentDownloadException(super.message);
}

class AttachmentUploadException extends AttachmentException {
  const AttachmentUploadException(super.message);
}
