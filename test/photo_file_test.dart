import 'dart:io';
import 'dart:typed_data';

import 'package:bottleflip/domain/photo_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'accepts the original JPEG and rejects mismatched types before decoding',
    () {
      final bytes = File('test/support/pet-photo-one.jpg').readAsBytesSync();
      expect(validBottlePhotoFile('image/jpeg', bytes), isTrue);
      expect(validBottlePhotoFile('image/png', bytes), isFalse);
    },
  );
  test('bounds compressed PNG dimensions before decode', () {
    final bytes = Uint8List(45);
    final data = ByteData.sublistView(bytes)
      ..setUint32(0, 0x89504e47)
      ..setUint32(4, 0x0d0a1a0a)
      ..setUint32(8, 13)
      ..setUint32(12, 0x49484452)
      ..setUint32(16, 4097)
      ..setUint32(20, 16)
      ..setUint32(37, 0x49444154);
    expect(validBottlePhotoFile('image/png', bytes), isFalse);
    data.setUint32(16, 4096);
    expect(validBottlePhotoFile('image/png', bytes), isTrue);
    data.setUint32(37, 0x6163544c);
    expect(validBottlePhotoFile('image/png', bytes), isFalse);
  });
}
