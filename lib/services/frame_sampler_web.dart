import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'capture_ports.dart';

/// Reads the overview and optional detailed target in the same synchronous
/// callback, so a delayed model result cannot sample a later pose.
class VideoFrameSampler {
  final _overview = web.HTMLCanvasElement();
  final _region = web.HTMLCanvasElement();

  CameraFrame sample(web.HTMLVideoElement video, int ms, [OverlayBox? target]) {
    final w = video.videoWidth, h = video.videoHeight;
    final scale = math.min(1.0, 320 / math.max(w, h));
    final width = math.max(1, (w * scale).round());
    final height = math.max(1, (h * scale).round());
    final ctx = _context(_overview, width, height);
    ctx.drawImage(video, 0, 0, width, height);
    final overview = _pixels(ctx, width, height);
    CameraDetail? detail;
    if (target != null && scale < .80) {
      final padX = math.max(.035, target.width * .32);
      final padY = math.max(.035, target.height * .32);
      final left = math.max(0, ((target.x - padX) * w).floor());
      final top = math.max(0, ((target.y - padY) * h).floor());
      final right = math.min(w, ((target.x + target.width + padX) * w).ceil());
      final bottom = math.min(
        h,
        ((target.y + target.height + padY) * h).ceil(),
      );
      final cropW = right - left, cropH = bottom - top;
      if (cropW > 0 && cropH > 0) {
        final gain = math.min(1.0, 256 / math.max(cropW, cropH));
        if (gain > scale * 1.25) {
          final rw = math.max(1, (cropW * gain).round());
          final rh = math.max(1, (cropH * gain).round());
          final local = _context(_region, rw, rh);
          local.drawImage(video, left, top, cropW, cropH, 0, 0, rw, rh);
          detail = CameraDetail((
            x: left / w,
            y: top / h,
            width: cropW / w,
            height: cropH / h,
          ), CameraFrame(rw, rh, _pixels(local, rw, rh), ms));
        }
      }
    }
    return CameraFrame(width, height, overview, ms, detail: detail);
  }

  web.CanvasRenderingContext2D _context(
    web.HTMLCanvasElement canvas,
    int w,
    int h,
  ) {
    if (canvas.width != w) canvas.width = w;
    if (canvas.height != h) canvas.height = h;
    return canvas.getContext('2d', {'willReadFrequently': true}.jsify())
        as web.CanvasRenderingContext2D;
  }

  Uint8List _pixels(web.CanvasRenderingContext2D ctx, int w, int h) {
    final data = ctx.getImageData(0, 0, w, h).data.toDart;
    return Uint8List.view(data.buffer, data.offsetInBytes, data.lengthInBytes);
  }

  void clear() {
    _overview.width = _overview.height = _region.width = _region.height = 1;
  }
}
