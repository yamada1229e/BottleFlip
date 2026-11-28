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

  final _trajectory = <({int ms, double y})>[];
  bool _returnedToSurface = false, _sawSide = false, _poseGap = false;
  double _angularDistance = 0;
  int _normal = 0, _cap = 0, _side = 0, _stableSamples = 0;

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
        _trajectory.add((ms: ms - (elapsed ?? 0), y: _center(previous)));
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
    if (!_returnedToSurface && _trajectory.length < 40) {
      _trajectory.add((ms: ms, y: _center(box)));
      if (onSurface && ms - _start! >= 170) _returnedToSurface = true;
    }
    final stable =
        VisionTracker._distance(box, previous) < .021 &&
        (bottom - _bottom(previous)).abs() < .026 &&
        (_center(box) - _center(previous)).abs() < .021;
    if (!onSurface || !stable || ms - _start! < 170) {
      _stableSince = null;
      _normal = _cap = _side = _stableSamples = 0;
      return null;
    }
    _stableSince ??= ms;
    _stableSamples++;
    if ((box.neckDirectionY ?? 0) <= -.80) _normal++;
    if ((box.neckDirectionY ?? 0) >= .80) _cap++;
    if ((box.axisY ?? 1) <= .43) _side++;
    final settled = ms - _stableSince!;
    if (settled < rules.stableMs) return null;

    final returned = ground - _highest >= near;
    final votes = math.max(3, (_stableSamples * .75).ceil());
    final normalPose = _normal >= votes && _cap == 0;
    final capPose = _cap >= votes && _normal == 0;
    final fallenPose = _side >= votes && _cap == 0 && _normal == 0;
    // A physical half-turn ends on the opposite end. Require a coherent arc,
    // intermediate transverse pose and a signed upright-to-cap transition.
    final halfTurn =
        capPose &&
        (anchor.neckDirectionY ?? 0) <= -.80 &&
        _sawSide &&
        (_turned.abs() - math.pi).abs() <= .35 &&
        _angularDistance - _turned.abs() < .35 &&
        _largestStep < math.pi / 2 &&
        _followsArc(anchor.height);
    final confidentRotation =
        _angles >= 4 && !_poseGap && (_turned.abs() >= 3.7 || halfTurn);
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
    if (!_returnedToSurface && y.abs() < .45) _sawSide = true;
    if (_angleAt != null && ms - _angleAt! > 380) _poseGap = true;
    final before = _angle;
    if (before != null && ms - _angleAt! <= 380) {
      var change = next - before;
      if (change > math.pi) change -= 2 * math.pi;
      if (change < -math.pi) change += 2 * math.pi;
      _turned += change;
      _angularDistance += change.abs();
      _largestStep = math.max(_largestStep, change.abs());
    }
    _angle = next;
    _angleAt = ms;
    _angles++;
  }

  bool _followsArc(double bottleHeight) {
    final points = _trajectory;
    if (!_returnedToSurface || points.length < 6 || points.length >= 40) {
      return false;
    }
    final first = points.first, last = points.last;
    final duration = last.ms - first.ms;
    if (duration < 170 || duration > 1400) return false;
    double baseline(double t) => first.y + t * (last.y - first.y);
    var sum = 0.0, weights = 0.0;
    var ascending = false, descending = false;
    for (final point in points) {
      final t = (point.ms - first.ms) / duration, shape = 4 * t * (1 - t);
      sum += shape * (baseline(t) - point.y);
      weights += shape * shape;
      if (t > .12 && t < .45) ascending = true;
      if (t > .55 && t < .88) descending = true;
    }
    if (!ascending || !descending || weights == 0) return false;
    final height = sum / weights;
    if (height < math.max(.045, bottleHeight * .35)) return false;
    for (final point in points) {
      final t = (point.ms - first.ms) / duration;
      final expected = baseline(t) - height * 4 * t * (1 - t);
      if ((point.y - expected).abs() > math.max(.014, height * .20)) {
        return false;
      }
    }
    return true;
  }

  void _clearEvidence() {
    _trajectory.clear();
    _returnedToSurface = _sawSide = _poseGap = false;
    _angularDistance = 0;
    _normal = _cap = _side = _stableSamples = 0;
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
    _clearEvidence();
    _start = _stableSince = _angleAt = null;
    _angle = null;
    _angles = _observed = 0;
    _turned = _largestStep = _scoreSum = 0;
    return result;
  }

  void reset() {
    _clearEvidence();
    _start = _anchorSince = _stableSince = _lastMs = _angleAt = null;
    _anchor = _previous = null;
    _angle = null;
    _angles = _observed = 0;
    _turned = _largestStep = _scoreSum = 0;
  }
}
