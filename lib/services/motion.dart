import 'dart:math' as math;

import '../domain/models.dart';
import 'capture_ports.dart';

class SensorTimeline {
  int? _remoteOrigin, _localOrigin, _last;
  int? normalize(int timestampMs, int arrivalMs) {
    if (timestampMs < 0 || _last != null && timestampMs <= _last!) return null;
    _remoteOrigin ??= timestampMs;
    _localOrigin ??= arrivalMs;
    final mapped = _localOrigin! + timestampMs - _remoteOrigin!;
    if ((mapped - arrivalMs).abs() > 1200) return null;
    _last = timestampMs;
    return mapped;
  }
}

double _gravity(MotionSample sample) => math.sqrt(
  sample.ax * sample.ax + sample.ay * sample.ay + sample.az * sample.az,
);

class MotionCalibration {
  MotionCalibration.from(Iterable<MotionSample> samples) {
    final recent = samples.where((sample) => sample.valid).toList();
    if (recent.length < 24) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    final mean =
        recent.fold(0.0, (sum, item) => sum + _gravity(item)) / recent.length;
    if (mean < .85 ||
        mean > 1.15 ||
        recent.any(
          (item) => (_gravity(item) - mean).abs() > .12 || item.az < .75,
        )) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    gx = recent.fold(0.0, (sum, item) => sum + (item.gx ?? 0)) / recent.length;
    gy = recent.fold(0.0, (sum, item) => sum + (item.gy ?? 0)) / recent.length;
    gz = recent.fold(0.0, (sum, item) => sum + (item.gz ?? 0)) / recent.length;
  }

  late final double gx, gy, gz;

  MotionSample apply(MotionSample sample) => MotionSample(
    sample.timestampMs,
    sample.ax,
    sample.ay,
    sample.az,
    gx: sample.gx == null ? null : sample.gx! - gx,
    gy: sample.gy == null ? null : sample.gy! - gy,
    gz: sample.gz == null ? null : sample.gz! - gz,
  );
}

class MotionFlipDetector {
  MotionFlipDetector(this.rules);
  final MeasurementRules rules;
  int? _start, _impact, _stable, _previous;
  double _rotation = 0;
  bool _airborne = false, _continuousGyro = true;
  int _sequence = 0;

  bool get inProgress => _start != null;
  SourceReading? interrupt(int ms) =>
      inProgress ? _finish(ms, Outcome.review, 0, 0) : null;

  SourceReading? add(MotionSample sample, int ms) {
    if (!sample.valid || _previous != null && ms <= _previous!) return null;
    final dt = _previous == null ? 0 : ms - _previous!;
    _previous = ms;
    final g = _gravity(sample);
    if (_start == null) {
      if (g >= rules.launchG) _start = ms;
      return null;
    }
    if (dt > 160 || ms - _start! > 4200) {
      return _finish(ms, Outcome.review, 0, 0);
    }
    _airborne |= g <= .72;
    if (_impact == null) {
      _continuousGyro &= sample.gx != null && dt <= 80;
      if (sample.gx != null) {
        _rotation +=
            math.sqrt(
              sample.gx! * sample.gx! +
                  sample.gy! * sample.gy! +
                  sample.gz! * sample.gz!,
            ) *
            dt /
            1000;
      }
    }
    if (_impact == null && _airborne && g >= 2.2 && ms - _start! >= 100) {
      _impact = ms;
    }
    if (_impact == null) return null;
    if ((g - 1).abs() > .13 ||
        (sample.gx ?? 0).abs() > 35 ||
        (sample.gy ?? 0).abs() > 35 ||
        (sample.gz ?? 0).abs() > 35) {
      _stable = null;
      return null;
    }
    _stable ??= ms;
    final stable = ms - _stable!;
    if (stable < rules.stableMs) return null;
    final orientation = sample.az / g;
    if (_continuousGyro &&
        sample.gx != null &&
        _rotation < 45 &&
        orientation >= .86) {
      return _finish(ms, Outcome.excluded, .84, stable);
    }
    if (!_continuousGyro || sample.gx == null || _rotation < 150) {
      return _finish(ms, Outcome.review, .50, stable);
    }
    final outcome = orientation >= .86
        ? Outcome.upright
        : orientation <= -.86
        ? Outcome.cap
        : Outcome.miss;
    return _finish(ms, outcome, .84, stable);
  }

  SourceReading _finish(
    int ms,
    Outcome outcome,
    double confidence,
    int stable,
  ) {
    _sequence++;
    final reading = SourceReading(
      id: 'ble-$_sequence',
      source: MeasurementSource.ble,
      startMs: _start!,
      endMs: ms,
      outcome: outcome,
      confidence: confidence,
      stableMs: stable,
    );
    _start = _impact = _stable = null;
    _airborne = false;
    _continuousGyro = true;
    _rotation = 0;
    return reading;
  }
}
