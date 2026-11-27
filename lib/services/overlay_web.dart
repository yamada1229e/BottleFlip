import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;

import 'package:web/web.dart' as web;

import 'capture_ports.dart';

class OverlayStream {
  OverlayStream(this.video, double fps, this.snapshot) {
    if (!video.hasProperty('requestVideoFrameCallback'.toJS).toDart ||
        !canvas.hasProperty('captureStream'.toJS).toDart) {
      throw const CaptureException(CaptureIssue.unavailable);
    }
    canvas
      ..width = video.videoWidth
      ..height = video.videoHeight;
    if (canvas.width <= 0 ||
        canvas.height <= 0 ||
        canvas.width * canvas.height > 3840 * 2160 ||
        !fps.isFinite ||
        fps <= 0) {
      throw const CaptureException(CaptureIssue.constraints);
    }
    _drawing = canvas.getContext('2d') as web.CanvasRenderingContext2D;
    _draw();
    stream = canvas.captureStream(fps);
    _callback = (() {
      _frame = null;
      if (_closed) return;
      _draw();
      _frame = video.requestVideoFrameCallback(_callback);
    }).toJS;
    _frame = video.requestVideoFrameCallback(_callback);
  }

  final web.HTMLVideoElement video;
  final RecordingOverlay Function() snapshot;
  final canvas = web.HTMLCanvasElement();
  late final web.MediaStream stream;
  late final web.CanvasRenderingContext2D _drawing;
  late final JSFunction _callback;
  int? _frame;
  bool _closed = false;

  void _draw() {
    final width = canvas.width, height = canvas.height;
    _drawing.drawImage(video, 0, 0, width, height);
    final data = snapshot();
    final size = math.max(15.0, height * .035);
    for (final box in data.boxes.take(8)) {
      _drawing
        ..strokeStyle = '#a4ff00'.toJS
        ..lineWidth = math.max(2, height / 250)
        ..strokeRect(
          box.x * width,
          box.y * height,
          box.width * width,
          box.height * height,
        );
    }
    if (data.stats case final text?) {
      _drawing.font = '700 ${size}px sans-serif';
      final content = _drawing.measureText(text).width;
      _drawing
        ..fillStyle = 'rgba(0,0,0,.82)'.toJS
        ..fillRect(size * .6, size * .6, content + size, size * 1.6)
        ..fillStyle = '#a4ff00'.toJS
        ..fillText(text, size * 1.1, size * 1.75);
    }
  }

  void close() {
    _closed = true;
    if (_frame case final id?) video.cancelVideoFrameCallback(id);
    for (final track in stream.getTracks().toDart) {
      track.stop();
    }
    canvas
      ..width = 0
      ..height = 0;
  }
}
