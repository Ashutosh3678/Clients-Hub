import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class ImageCompressionRequest {
  const ImageCompressionRequest({
    required this.bytes,
    this.maxBytes = 30 * 1024,
  });

  final Uint8List bytes;
  final int maxBytes;
}

/// Compresses [bytes] to a JPEG under [maxBytes] (default 30 KB) in a background isolate.
Future<Uint8List> compressImageToMaxBytes(
  Uint8List bytes, {
  int maxBytes = 30 * 1024,
}) async {
  if (bytes.lengthInBytes <= maxBytes) {
    return bytes;
  }
  return compute(
    _compressIsolate,
    ImageCompressionRequest(bytes: bytes, maxBytes: maxBytes),
  );
}

Uint8List _compressIsolate(ImageCompressionRequest request) {
  final decoded = img.decodeImage(request.bytes);
  if (decoded == null) {
    return request.bytes;
  }

  var working = img.bakeOrientation(decoded);

  // Composite transparent PNGs (e.g. logos) onto a white background before JPEG encoding.
  if (working.hasAlpha) {
    final bg = img.Image(width: working.width, height: working.height);
    img.fill(bg, color: img.ColorRgb8(255, 255, 255));
    working = img.compositeImage(bg, working);
  }

  // Cap initial max dimension to 960px for fast encoding and crisp chat previews.
  if (working.width > 960 || working.height > 960) {
    working = img.copyResize(
      working,
      width: working.width >= working.height ? 960 : null,
      height: working.height > working.width ? 960 : null,
      interpolation: img.Interpolation.linear,
    );
  }

  // Step 1: Try decreasing JPEG quality at current dimensions.
  for (final quality in const [75, 60, 45, 32, 22, 14]) {
    final encoded = Uint8List.fromList(img.encodeJpg(working, quality: quality));
    if (encoded.lengthInBytes <= request.maxBytes) {
      return encoded;
    }
  }

  // Step 2: Shrink dimensions iteratively until <= maxBytes.
  var current = working;
  for (int attempt = 0; attempt < 5; attempt++) {
    final nextWidth = (current.width * 0.72).round().clamp(120, current.width);
    final nextHeight = (current.height * 0.72).round().clamp(120, current.height);
    current = img.copyResize(
      current,
      width: nextWidth,
      height: nextHeight,
      interpolation: img.Interpolation.linear,
    );

    for (final quality in const [50, 35, 22, 12]) {
      final encoded = Uint8List.fromList(img.encodeJpg(current, quality: quality));
      if (encoded.lengthInBytes <= request.maxBytes) {
        return encoded;
      }
    }
  }

  return Uint8List.fromList(img.encodeJpg(current, quality: 10));
}
