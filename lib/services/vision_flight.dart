part of 'vision.dart';

/// Side-on view of a fixed landing surface. A resting detection defines the
/// surface before measuring a release, turn and return to that surface.
class _VisualFlight {
  _VisualFlight(this.rules);
  final MeasurementRules rules;
  TrackedBottle? _anchor, _previous;
  int? _anchorSince, _start, _stableSince, _lastMs, _angleAt;
  double? _angle;
  double _turned = 0, _largestStep = 0, _highest = 1, _scoreSum = 0;
  int _observed = 0, _sequence = 0, _angles = 0;

  bool get active => _start != null;
  static double _bottom(TrackedBottle box) => box.y + box.height;
  static double _center(TrackedBottle box) => box.y + box.height / 2;

  void select(TrackedBottle box) {
    reset();
    _previous = box;
  }

  SourceReading? observe(TrackedBottle box, int ms) {
    final previous = _previous;
    final elapsed = _lastMs == null ? null : ms - _lastMs!;
    _previous = box;
    _lastMs = ms;
    final bottom = _bottom(box);
    final anchor = _anchor;
    if (anchor == null || previous == null) {
      if (previous == null ||
          VisionTracker._distance(box, previous) > .019 ||
          (_bottom(previous) - bottom).abs() > .022 ||
          box.axisY == null ||
          box.axisY! < .74) {
        _anchorSince = null;
        return null;
      }
      _anchorSince ??= ms;
      if (ms - _anchorSince! >= 400) _anchor = box;
      return null;
    }

    final ground = _bottom(anchor);
    final near = math.max(.035, anchor.height * .23);
    final raised = bottom < ground - near;
    if (_start == null) {
      if (raised && bottom < _bottom(previous) - .01) {
        _start = ms;
        _highest = bottom;
        _rememberAngle(previous, ms - (elapsed ?? 0));
      } else {
        // Adjust for small drift while the user is placing the bottle.
        if (!raised &&
            (bottom - ground).abs() < near &&
            VisionTracker._distance(box, previous) < .012 &&
            (box.axisY ?? 0) > .78) {
          _anchor = box;
        }
        return null;
      }
    }

    _highest = math.min(_highest, bottom);
    _scoreSum += box.confidence;
    _observed++;
    _rememberAngle(box, ms);
    if (ms - _start! > 3400 || (elapsed ?? 0) > 430) {
      final lost = abort(ms);
      reset();
      return lost;
    }

    final onSurface = (bottom - ground).abs() <= near;
    final stable =
        VisionTracker._distance(box, previous) < .021 &&
        (bottom - _bottom(previous)).abs() < .026 &&
        (_center(box) - _center(previous)).abs() < .021;
    if (!onSurface || !stable || ms - _start! < 170) {
      _stableSince = null;
      return null;
    }
    _stableSince ??= ms;
    final settled = ms - _stableSince!;
    if (settled < rules.stableMs) return null;

    final returned = ground - _highest >= near;
    final confidentRotation = _angles >= 4 && _turned.abs() >= 3.7;
    final normalPose = (box.neckDirectionY ?? 0) <= -.80;
    final capPose = (box.neckDirectionY ?? 0) >= .80;
    final fallenPose = (box.axisY ?? 1) <= .43;
    final Outcome outcome;
    if (!returned || _angles < 4) {
      outcome = Outcome.review;
    } else if (!confidentRotation &&
        _turned.abs() < .54 &&
        _largestStep < .44 &&
        normalPose) {
      outcome = Outcome.excluded;
    } else if (!confidentRotation) {
      outcome = Outcome.review;
    } else if (normalPose) {
      outcome = Outcome.upright;
    } else if (capPose) {
      outcome = Outcome.cap;
    } else {
      outcome = fallenPose ? Outcome.miss : Outcome.review;
    }

    final mean = _scoreSum / math.max(1, _observed);
    final score = (box.confidence * .5 + mean * .3 + .19).clamp(0.0, 1.0);
    return _finish(ms, outcome, score, settled);
  }

  void _rememberAngle(TrackedBottle box, int ms) {
    final x = box.neckDirectionX, y = box.neckDirectionY;
    if (x == null || y == null) return;
    final next = math.atan2(y, x);
    final before = _angle;
    if (before != null && ms - _angleAt! <= 380) {
      var change = next - before;
      if (change > math.pi) change -= 2 * math.pi;
      if (change < -math.pi) change += 2 * math.pi;
      _turned += change;
      _largestStep = math.max(_largestStep, change.abs());
    }
    _angle = next;
    _angleAt = ms;
    _angles++;
  }

  SourceReading? abort(int ms) =>
      active ? _finish(ms, Outcome.review, 0, 0) : null;

  SourceReading _finish(
    int ms,
    Outcome outcome,
    double confidence,
    int stable,
  ) {
    final result = SourceReading(
      id: 'vision-${_sequence++}',
      source: MeasurementSource.camera,
      startMs: _start!,
      endMs: ms,
      outcome: outcome,
      confidence: confidence,
      stableMs: stable,
    );
    _start = _stableSince = _angleAt = null;
    _angle = null;
    _angles = _observed = 0;
    _turned = _largestStep = _scoreSum = 0;
    return result;
  }

  void reset() {
    _start = _anchorSince = _stableSince = _lastMs = _angleAt = null;
    _anchor = _previous = null;
    _angle = null;
    _angles = _observed = 0;
    _turned = _largestStep = _scoreSum = 0;
  }
}
