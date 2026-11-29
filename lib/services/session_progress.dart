import '../domain/analytics.dart';
import '../domain/models.dart';

/// Local session clock. While suspended, neither practice nor match time runs.
class SessionProgress {
  SessionProgress(this.plan, this.competitors)
    : _scores = [for (final _ in competitors) FlipStats()],
      stats = FlipStats();

  final SessionPlan plan;
  final List<Competitor> competitors;
  SessionProgress._(SessionProgress source)
    : plan = source.plan,
      competitors = source.competitors,
      _scores = source._scores.map((score) => score.copy()).toList(),
      stats = source.stats.copy(),
      _runningSince = source._runningSince,
      _bankMs = source._bankMs,
      _turnAt = source._turnAt,
      _turn = source._turn,
      _armedAt = source._armedAt,
      completed = source.completed {
    forfeits.addAll(source.forfeits);
  }

  SessionProgress copy() => SessionProgress._(this);

  final List<FlipStats> _scores;
  final Set<String> forfeits = {};
  final FlipStats stats;
  int? _runningSince;
  int _bankMs = 0, _turnAt = 0, _turn = 0, _armedAt = 0;
  bool completed = false;

  Competitor? get current =>
      competitors.isEmpty || completed ? null : competitors[_turn];
  int elapsed(int ms) =>
      _bankMs +
      (_runningSince == null ? 0 : (ms - _runningSince!).clamp(0, 86400000));
  int turnElapsed(int ms) => (elapsed(ms) - _turnAt).clamp(0, 86400000);
  bool acceptsAt(int ms) =>
      !completed &&
      _runningSince != null &&
      ms >= _runningSince! &&
      elapsed(ms) >= _armedAt;

  void resume(int ms, {bool settling = false}) {
    if (_runningSince != null || completed) return;
    if (settling) _armedAt = _bankMs + 750;
    _runningSince = ms;
  }

  void pause(int ms) {
    _bankMs = elapsed(ms);
    _runningSince = null;
  }

  void accept(Outcome outcome, int ms) {
    if (!outcome.isAttempt || !acceptsAt(ms)) return;
    stats.add(outcome);
    if (!plan.competitive) {
      completed = switch (plan.kind) {
        SessionKind.attempts => stats.attempts >= plan.attempts,
        SessionKind.successes => stats.successes >= plan.successes,
        SessionKind.streak => stats.current >= plan.streak,
        SessionKind.custom =>
          stats.attempts >= plan.attempts ||
              stats.successes >= plan.successes ||
              stats.current >= plan.streak,
        _ => false,
      };
      return;
    }
    final score = _scores[_turn]..add(outcome);
    if (plan.timed) {
      if (plan.rule == MatchRule.timeAttack &&
          score.successes >= plan.successes) {
        _advance(ms);
      }
    } else if (_customGoalReached()) {
      completed = true;
    } else {
      _advance(ms);
    }
  }

  bool _customGoalReached() {
    if (plan.rule != MatchRule.custom) return false;
    final eligible = [
      for (final (index, member) in competitors.indexed)
        if (!forfeits.contains(member.id)) _scores[index],
    ];
    return eligible.length >= 2 &&
        eligible.every((row) => row.attempts == eligible.first.attempts) &&
        eligible.any(
          (row) =>
              row.upright * plan.uprightPoints + row.caps * plan.capPoints >=
              plan.pointGoal,
        );
  }

  bool get _usesClock =>
      plan.timed ||
      plan.kind == SessionKind.time ||
      plan.kind == SessionKind.custom;

  bool timeExpired(int ms) =>
      _usesClock &&
      !completed &&
      _runningSince != null &&
      (plan.timed ? turnElapsed(ms) : elapsed(ms)) >= plan.seconds * 1000;

  void timeUp(int ms) {
    if (!timeExpired(ms)) return;
    if (plan.timed) {
      _advance(ms);
    } else {
      completed = true;
    }
  }

  void forfeit(int ms) {
    final member = current;
    if (member == null) return;
    forfeits.add(member.id);
    if (competitors.length - forfeits.length < 2) {
      completed = true;
    } else {
      _advance(ms);
    }
  }

  void _advance(int ms) {
    final elapsedMs = elapsed(ms);
    if (plan.timed) {
      final next = competitors.indexWhere(
        (member) => !forfeits.contains(member.id),
        _turn + 1,
      );
      if (next < 0) {
        completed = true;
        return;
      }
      _turn = next;
    } else {
      var next = _turn;
      for (var step = 0; step < competitors.length; step++) {
        next = (next + 1) % competitors.length;
        if (!forfeits.contains(competitors[next].id) &&
            _scores[next].attempts < plan.attempts) {
          _turn = next;
          _armedAt = elapsedMs + 750;
          return;
        }
      }
      completed = true;
      return;
    }
    _armedAt = elapsedMs + 750;
    _turnAt = _armedAt;
  }
}
