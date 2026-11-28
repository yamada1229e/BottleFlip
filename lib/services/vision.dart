import 'dart:math' as math;

import '../domain/models.dart';
import 'capture_ports.dart';

part 'vision_flight.dart';

class TrackedBottle {
  const TrackedBottle({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.confidence,
    this.neckDirectionX,
    this.neckDirectionY,
    this.axisY,
    this.inFlight,
  });
  final double x, y, width, height, confidence;
  final double? neckDirectionX, neckDirectionY, axisY;
  final bool? inFlight;

  bool get valid =>
      [
        x,
        y,
        width,
        height,
        confidence,
      ].every((v) => v.isFinite && v >= 0 && v <= 1) &&
      width > 0 &&
      height > 0 &&
      x + width <= 1 &&
      y + height <= 1 &&
      [
        neckDirectionX,
        neckDirectionY,
        axisY,
      ].every((v) => v == null || v.isFinite && v.abs() <= 1);
}

/// Implementations process pixels on the device. A bounding box detector
/// alone cannot supply cap direction or contact evidence.
abstract interface class BottleInference {
  Future<List<TrackedBottle>> detect(CameraFrame frame);
  Future<void> dispose();
}

abstract interface class PreparableInference {
  Future<void> prepare();
}

/// Releases a reusable browser execution context when capture finishes.
abstract interface class SessionInference {
  void releaseSession();
}

class VisionTracker {
  VisionTracker(this.rules) : _visual = _VisualFlight(rules);
  final MeasurementRules rules;
  final _VisualFlight _visual;
  TrackedBottle? target;
  int? _start, _settled, _last;
  double? _lastOrientation;
  double _angleChange = 0;
  int _sequence = 0;

  bool get inProgress => _start != null || _visual.active;

  void select(TrackedBottle next) {
    if (!next.valid) throw ArgumentError('Invalid target');
    if (inProgress) return;
    target = next;
    _clear();
    _visual.select(next);
  }

  SourceReading? interrupt(int ms) {
    final reading = _start == null
        ? _visual.abort(ms)
        : _result(ms, Outcome.review, 0);
    target = null;
    _visual.reset();
    _clear();
    return reading;
  }

  SourceReading? update(Iterable<TrackedBottle> candidates, int ms) {
    if (_last != null && ms <= _last!) return null;
    final previous = target;
    final matches = candidates.where((candidate) => candidate.valid).toList()
      ..sort(
        (a, b) => _distance(a, previous).compareTo(_distance(b, previous)),
      );
    final next = matches.firstOrNull;
    final alternative = matches.skip(1).firstOrNull;
    if (next == null ||
        previous != null &&
            (_distance(next, previous) > .30 ||
                alternative != null &&
                    _distance(alternative, previous) -
                            _distance(next, previous) <
                        .026)) {
      if (_last == null || ms - _last! < 450) return null;
      return interrupt(ms);
    }
    _last = ms;
    target = next;
    if (next.inFlight == null && _start == null) {
      return _visual.observe(next, ms);
    }
    final angle = next.neckDirectionY;
    if (next.inFlight == true) {
      _start ??= ms;
      _settled = null;
      if (angle != null && _lastOrientation != null) {
        _angleChange += (angle - _lastOrientation!).abs();
      }
      _lastOrientation = angle;
      if (ms - _start! > 4500) {
        return _result(ms, Outcome.review, next.confidence);
      }
      return null;
    }
    if (_start == null) return null;
    if (next.inFlight == null || angle == null) {
      if (ms - _start! > 4500) {
        return _result(ms, Outcome.review, next.confidence);
      }
      return null;
    }
    if (previous != null && _distance(next, previous) > .025) _settled = null;
    _settled ??= ms;
    final stable = ms - _settled!;
    if (stable < rules.stableMs) return null;
    return _result(
      ms,
      _angleChange < .85
          ? Outcome.review
          : angle <= -.82
          ? Outcome.upright
          : angle >= .82
          ? Outcome.cap
          : Outcome.miss,
      next.confidence,
      stable,
    );
  }

  static double _distance(TrackedBottle a, TrackedBottle? b) {
    if (b == null) return 1 - a.confidence;
    final dx = a.x + a.width / 2 - b.x - b.width / 2;
    final dy = a.y + a.height / 2 - b.y - b.height / 2;
    return math.sqrt(dx * dx + dy * dy);
  }

  SourceReading _result(
    int ms,
    Outcome outcome,
    double confidence, [
    int? stable,
  ]) {
    _sequence++;
    final result = SourceReading(
      id: 'camera-$_sequence',
      source: MeasurementSource.camera,
      startMs: _start!,
      endMs: ms,
      outcome: outcome,
      confidence: confidence,
      stableMs: stable,
    );
    _clear();
    return result;
  }

  void _clear() {
    _start = _settled = _last = null;
    _lastOrientation = null;
    _angleChange = 0;
  }
}
