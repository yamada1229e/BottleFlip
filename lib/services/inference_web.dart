import 'dart:js_interop';
import 'dart:math' as math;

import 'capture_ports.dart';
import 'vision.dart';
import 'vision_pose.dart';

@JS('bottleFlipPrepareDetector')
external JSPromise<JSBoolean> _prepare();

@JS('bottleFlipReleaseDetector')
external void _release();

@JS('bottleFlipDetectBottles')
external JSPromise<JSArray<_Box>> _detect(
  JSUint8Array pixels,
  int width,
  int height,
);

extension type _Box(JSObject _) implements JSObject {
  external int get x;
  external int get y;
  external int get width;
  external int get height;
  external double get score;
}

BottleInference createInference() => _BrowserInference();

class _BrowserInference
    implements BottleInference, PreparableInference, SessionInference {
  @override
  Future<void> prepare() async {
    final loaded = await _prepare().toDart.timeout(
      const Duration(seconds: 90),
      onTimeout: () {
        _release();
        throw const CaptureException(CaptureIssue.modelFailed);
      },
    );
    if (!loaded.toDart) throw const CaptureException(CaptureIssue.modelFailed);
  }

  @override
  Future<List<TrackedBottle>> detect(CameraFrame frame) async {
    final raw = await _detect(
      frame.rgba.toJS,
      frame.width,
      frame.height,
    ).toDart.timeout(const Duration(seconds: 4));
    final width = frame.width;
    final height = frame.height;
    final found = <TrackedBottle>[];
    for (final box in raw.toDart.take(8)) {
      final left = math.max(0, box.x), top = math.max(0, box.y);
      final right = math.min(width, box.x + box.width);
      final bottom = math.min(height, box.y + box.height);
      if (right - left < 10 || bottom - top < 10) continue;
      final pose = trackedBottlePose(frame, left, top, right, bottom);
      found.add(
        TrackedBottle(
          x: left / width,
          y: top / height,
          width: (right - left) / width,
          height: (bottom - top) / height,
          confidence: box.score,
          neckDirectionX: pose?.neckX,
          neckDirectionY: pose?.neckY,
          axisY: pose?.axisY,
        ),
      );
    }
    return found;
  }

  @override
  void releaseSession() => _release();

  @override
  Future<void> dispose() async => releaseSession();
}
