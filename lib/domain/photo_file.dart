import 'dart:typed_data';

import 'models.dart' show boundedJpeg;

/// Inspect image dimensions before giving the compressed data to a decoder.
bool validBottlePhotoFile(String mime, Uint8List bytes) {
  if (bytes.length < 12 || bytes.length > 4 * 1024 * 1024) return false;
  final data = ByteData.sublistView(bytes);
  bool fits(int w, int h) => w >= 2 && h >= 2 && w <= 4096 && h <= 4096;
  if (mime == 'image/jpeg') return boundedJpeg(bytes, 4096);
  if (mime == 'image/png') {
    if (bytes.length < 33 ||
        data.getUint32(0) != 0x89504e47 ||
        data.getUint32(4) != 0x0d0a1a0a ||
        data.getUint32(8) != 13 ||
        data.getUint32(12) != 0x49484452 ||
        !fits(data.getUint32(16), data.getUint32(20))) {
      return false;
    }
    for (int p = 8; p + 12 <= bytes.length;) {
      final size = data.getUint32(p), tag = data.getUint32(p + 4);
      if (size > bytes.length - p - 12 || tag == 0x6163544c) return false;
      if (tag == 0x49444154) return true;
      p += 12 + size;
    }
    return false;
  }
  if (mime != 'image/webp' ||
      data.getUint32(0) != 0x52494646 ||
      data.getUint32(8) != 0x57454250 ||
      data.getUint32(4, Endian.little) != bytes.length - 8) {
    return false;
  }
  int u24(int p) => bytes[p] | bytes[p + 1] << 8 | bytes[p + 2] << 16;
  var found = false;
  for (int p = 12; p + 8 <= bytes.length;) {
    final tag = data.getUint32(p), size = data.getUint32(p + 4, Endian.little);
    final start = p + 8;
    if (size > bytes.length - start || tag == 0x414e494d || tag == 0x414e4d46) {
      return false;
    }
    if (tag == 0x56503858) {
      if (size != 10 ||
          bytes[start] & 2 != 0 ||
          !fits(u24(start + 4) + 1, u24(start + 7) + 1)) {
        return false;
      }
    } else if (tag == 0x56503820) {
      if (found ||
          size < 10 ||
          u24(start + 3) != 0x2a019d ||
          !fits(
            data.getUint16(start + 6, Endian.little) & 0x3fff,
            data.getUint16(start + 8, Endian.little) & 0x3fff,
          )) {
        return false;
      }
      found = true;
    } else if (tag == 0x5650384c) {
      if (found || size < 5 || bytes[start] != 0x2f) return false;
      final packed = data.getUint32(start + 1, Endian.little);
      if (!fits(1 + (packed & 0x3fff), 1 + ((packed >> 14) & 0x3fff))) {
        return false;
      }
      found = true;
    }
    p = start + size + (size & 1);
  }
  return found;
}
