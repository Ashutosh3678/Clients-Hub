/// Upload progress state for an outbound media attachment.
enum AttachmentUploadState {
  pending,
  uploading,
  uploaded,
  failed,
}

/// Download/decryption state for an inbound media attachment.
enum AttachmentDownloadState {
  notDownloaded,
  downloading,
  downloaded,
  failed,
}

/// Phase 4K — Encrypted Media & File Attachment Metadata.
///
/// Encapsulates:
/// - Ciphertext remote storage URL
/// - File descriptors (fileName, mimeType, fileSize)
/// - Cryptographic material: 256-bit AES key, 96-bit IV, 128-bit GCM MAC tag
/// - Ciphertext SHA-256 digest for end-to-end integrity verification
/// - Local cache path and upload/download states
///
/// Security Invariants:
/// - [aesKeyBase64], [ivBase64], and [authTagBase64] are transmitted ONLY
///   inside the E2EE Olm/Megolm ciphertext envelope — NEVER to storage/CDN.
/// - The backend/storage server sees ONLY the raw ciphertext bytes.
/// - Plaintext is verified against [ciphertextSha256] and AES-GCM authentication
///   tag before being exposed to UI or written to disk.
class EncryptedAttachment {
  const EncryptedAttachment({
    required this.url,
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.ciphertextSha256,
    required this.aesKeyBase64,
    required this.ivBase64,
    required this.authTagBase64,
    this.localPath,
    this.uploadState = AttachmentUploadState.uploaded,
    this.downloadState = AttachmentDownloadState.notDownloaded,
  });

  /// Remote URL where the encrypted ciphertext bytes are hosted.
  final String url;

  /// Original human-readable file name (e.g. "wedding_ceremony.jpg").
  final String fileName;

  /// Validated MIME type (e.g. "image/jpeg", "application/pdf").
  final String mimeType;

  /// Original plaintext file size in bytes.
  final int fileSize;

  /// Hex-encoded SHA-256 digest of the ciphertext bytes.
  final String ciphertextSha256;

  /// Base64-encoded 256-bit (32-byte) AES symmetric key.
  final String aesKeyBase64;

  /// Base64-encoded 96-bit (12-byte) initialization vector / nonce.
  final String ivBase64;

  /// Base64-encoded 128-bit (16-byte) AES-GCM authentication tag.
  final String authTagBase64;

  /// Local path to the decrypted plaintext file on device storage (if downloaded).
  final String? localPath;

  /// Upload transport state.
  final AttachmentUploadState uploadState;

  /// Local download and decryption state.
  final AttachmentDownloadState downloadState;

  /// Whether the attachment is an image.
  bool get isImage =>
      mimeType.startsWith('image/') ||
      fileName.toLowerCase().endsWith('.jpg') ||
      fileName.toLowerCase().endsWith('.jpeg') ||
      fileName.toLowerCase().endsWith('.png') ||
      fileName.toLowerCase().endsWith('.webp') ||
      fileName.toLowerCase().endsWith('.gif');

  /// Whether the attachment is a video.
  bool get isVideo =>
      mimeType.startsWith('video/') ||
      fileName.toLowerCase().endsWith('.mp4') ||
      fileName.toLowerCase().endsWith('.mov') ||
      fileName.toLowerCase().endsWith('.mkv');

  /// Whether the attachment is a PDF document.
  bool get isPdf =>
      mimeType == 'application/pdf' || fileName.toLowerCase().endsWith('.pdf');

  /// Human-readable formatted file size.
  String get formattedSize {
    if (fileSize < 1024) return '$fileSize B';
    if (fileSize < 1024 * 1024) {
      return '${(fileSize / 1024).toStringAsFixed(1)} KB';
    }
    return '${(fileSize / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  EncryptedAttachment copyWith({
    String? url,
    String? fileName,
    String? mimeType,
    int? fileSize,
    String? ciphertextSha256,
    String? aesKeyBase64,
    String? ivBase64,
    String? authTagBase64,
    String? localPath,
    AttachmentUploadState? uploadState,
    AttachmentDownloadState? downloadState,
  }) {
    return EncryptedAttachment(
      url: url ?? this.url,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      fileSize: fileSize ?? this.fileSize,
      ciphertextSha256: ciphertextSha256 ?? this.ciphertextSha256,
      aesKeyBase64: aesKeyBase64 ?? this.aesKeyBase64,
      ivBase64: ivBase64 ?? this.ivBase64,
      authTagBase64: authTagBase64 ?? this.authTagBase64,
      localPath: localPath ?? this.localPath,
      uploadState: uploadState ?? this.uploadState,
      downloadState: downloadState ?? this.downloadState,
    );
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'fileName': fileName,
        'mimeType': mimeType,
        'fileSize': fileSize,
        'ciphertextSha256': ciphertextSha256,
        'aesKeyBase64': aesKeyBase64,
        'ivBase64': ivBase64,
        'authTagBase64': authTagBase64,
        if (localPath != null) 'localPath': localPath,
        'uploadState': uploadState.name,
        'downloadState': downloadState.name,
      };

  factory EncryptedAttachment.fromJson(Map<String, dynamic> json) {
    return EncryptedAttachment(
      url: json['url'] as String? ?? '',
      fileName: json['fileName'] as String? ?? 'attachment',
      mimeType: json['mimeType'] as String? ?? 'application/octet-stream',
      fileSize: json['fileSize'] as int? ?? 0,
      ciphertextSha256: json['ciphertextSha256'] as String? ?? '',
      aesKeyBase64: json['aesKeyBase64'] as String? ?? '',
      ivBase64: json['ivBase64'] as String? ?? '',
      authTagBase64: json['authTagBase64'] as String? ?? '',
      localPath: json['localPath'] as String?,
      uploadState: AttachmentUploadState.values.firstWhere(
        (e) => e.name == (json['uploadState'] as String? ?? 'uploaded'),
        orElse: () => AttachmentUploadState.uploaded,
      ),
      downloadState: AttachmentDownloadState.values.firstWhere(
        (e) => e.name == (json['downloadState'] as String? ?? 'notDownloaded'),
        orElse: () => AttachmentDownloadState.notDownloaded,
      ),
    );
  }
}
