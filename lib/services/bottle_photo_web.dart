import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import '../domain/photo_file.dart';

const supportsBottlePhotos = true;

Future<String?> pickBottlePhoto() async {
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png,image/webp';
  final chosen = Completer<web.File?>();
  void done(web.File? file) {
    if (!chosen.isCompleted) chosen.complete(file);
  }

  input.onchange = ((web.Event _) => done(input.files?.item(0))).toJS;
  input.oncancel = ((web.Event _) => done(null)).toJS;
  try {
    input.click();
    final file = await chosen.future.timeout(
      const Duration(minutes: 5),
      onTimeout: () => null,
    );
    if (file == null) return null;
    if (!const {'image/jpeg', 'image/png', 'image/webp'}.contains(file.type) ||
        file.size <= 0 ||
        file.size > 4 * 1024 * 1024) {
      throw const FormatException('Invalid photo type or size');
    }
    final bytes = (await file.arrayBuffer().toDart).toDart.asUint8List();
    if (!validBottlePhotoFile(file.type, bytes)) {
      throw const FormatException('Unsupported photo header or dimensions');
    }
    final url = web.URL.createObjectURL(file);
    final img = web.HTMLImageElement();
    try {
      img.src = url;
      await img.decode().toDart.timeout(const Duration(seconds: 8));
      if (img.naturalWidth < 2 ||
          img.naturalHeight < 2 ||
          img.naturalWidth > 4096 ||
          img.naturalHeight > 4096) {
        throw const FormatException('Unsupported photo dimensions');
      }
      final scale = math.min(
        1,
        256 / math.max(img.naturalWidth, img.naturalHeight),
      );
      final canvas = web.HTMLCanvasElement()
        ..width = (img.naturalWidth * scale).round()
        ..height = (img.naturalHeight * scale).round();
      final context = canvas.getContext('2d') as web.CanvasRenderingContext2D;
      context
        ..fillStyle = '#ffffff'.toJS
        ..fillRect(0, 0, canvas.width, canvas.height)
        ..drawImage(img, 0, 0, canvas.width, canvas.height);
      final encoded = canvas.toDataURL('image/jpeg', .72.toJS);
      const prefix = 'data:image/jpeg;base64,';
      if (!encoded.startsWith(prefix) || encoded.length > 60000) {
        throw const FormatException('Embedded photo exceeds the allowed size');
      }
      return encoded.substring(prefix.length);
    } finally {
      web.URL.revokeObjectURL(url);
    }
  } finally {
    input.remove();
  }
}
