import 'dart:math' as math;
import 'dart:typed_data';

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/vision.dart';
import 'package:bottleflip/services/vision_pose.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  CameraFrame silhouette({required bool inverted, bool symmetric = false}) {
    const w = 90, h = 120;
    final pixels = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final row = inverted ? h - 1 - y : y;
        final half = row < 32 && !symmetric ? 5 : 15;
        final foreground = row >= 12 && row < 108 && (x - 45).abs() <= half;
        final value = foreground
            ? 126
            : y < 65
            ? 20
            : 238;
        final offset = (y * w + x) * 4;
        pixels.fillRange(offset, offset + 3, value);
        pixels[offset + 3] = 255;
      }
    }
    return CameraFrame(w, h, pixels, 10);
  }

  test(
    'scanline background separates both ends and abstains for equal ends',
    () {
      for (final inverted in [true, false]) {
        final pose = bottlePose(
          silhouette(inverted: inverted),
          29,
          12,
          62,
          108,
        );
        expect(pose?.neckY, inverted ? greaterThan(.8) : lessThan(-.8));
      }
      final equal = bottlePose(
        silhouette(inverted: false, symmetric: true),
        29,
        12,
        62,
        108,
      );
      expect(equal?.neckY, isNull);
    },
  );

  test('only same-time detail with a complete border can establish pose', () {
    final foreground = silhouette(inverted: true);
    CameraFrame overview(int ms) => CameraFrame(
      90,
      120,
      Uint8List(90 * 120 * 4),
      ms,
      detail: CameraDetail((
        x: 0.0,
        y: 0.0,
        width: 1.0,
        height: 1.0,
      ), foreground),
    );
    expect(
      trackedBottlePose(overview(10), 29, 12, 62, 108)?.neckY,
      greaterThan(.8),
    );
    expect(trackedBottlePose(overview(11), 29, 12, 62, 108), isNull);
    expect(trackedBottlePose(overview(10), 0, 0, 62, 108), isNull);
  });

  Outcome? halfTurn({bool regularArc = true, bool conflicting = false}) {
    final tracker = VisionTracker(MeasurementRules.defaults);
    TrackedBottle at(double y, double angle) => TrackedBottle(
      x: .45,
      y: y,
      width: .10,
      height: .20,
      confidence: .94,
      neckDirectionX: math.cos(angle),
      neckDirectionY: math.sin(angle),
      axisY: math.sin(angle).abs(),
    );
    for (var ms = 0; ms <= 500; ms += 50) {
      tracker.update([at(.56, -math.pi / 2)], ms);
    }
    for (var i = 1; i <= 12; i++) {
      final t = i / 12;
      final lift = regularArc
          ? .24 * 4 * t * (1 - t)
          : i < 12
          ? .18
          : 0.0;
      tracker.update([at(.56 - lift, math.pi * t - math.pi / 2)], 500 + 50 * i);
    }
    for (var ms = 1150; ms < 2400; ms += 50) {
      final angle = conflicting && ms == 1300 ? -math.pi / 2 : math.pi / 2;
      final reading = tracker.update([at(.56, angle)], ms);
      if (reading != null) return reading.outcome;
    }
    return null;
  }

  test('half-turn cap landing needs a signed, transverse, ballistic flight and stable end', () {
    expect(halfTurn(), Outcome.cap);
    expect(halfTurn(regularArc: false), Outcome.review);
    expect(halfTurn(conflicting: true), Outcome.review);
  });
}
