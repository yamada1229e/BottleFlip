import 'dart:math' as math;

import 'analytics.dart';
import 'models.dart';

Period goalPeriod(GoalPeriod period) => switch (period) {
  GoalPeriod.daily => Period.day,
  GoalPeriod.weekly => Period.week,
  GoalPeriod.monthly => Period.month,
  GoalPeriod.yearly => Period.year,
};

GoalRule? goalRuleAt(
  Iterable<GoalRule> rules,
  String? player,
  GoalPeriod period,
  DateTime at,
) {
  final start = startOf(goalPeriod(period), at)!;
  final valid =
      rules
          .where(
            (item) =>
                item.playerId == player &&
                item.period == period &&
                !item.effective.isAfter(start) &&
                (item.weekday == 0 || item.weekday == start.weekday),
          )
          .toList()
        ..sort((a, b) {
          final specificity = (a.weekday != 0 ? 1 : 0).compareTo(
            b.weekday != 0 ? 1 : 0,
          );
          if (specificity != 0) return specificity;
          final time = a.effective.compareTo(b.effective);
          return time == 0 ? a.id.compareTo(b.id) : time;
        });
  return valid.lastOrNull;
}

DateTime nextGoalEffective(
  Iterable<GoalRule> rules,
  String? player,
  GoalPeriod period,
  int weekday,
  DateTime at,
) {
  final scope = goalPeriod(period);
  var date =
      rules.any(
        (item) =>
            item.playerId == player &&
            item.period == period &&
            item.weekday == weekday &&
            !item.effective.isAfter(startOf(scope, at)!),
      )
      ? endOf(scope, at)!
      : startOf(scope, at)!;
  if (weekday > 0) date = offsetDay(date, (weekday - date.weekday + 7) % 7);
  return date;
}

({GoalRule? rule, FlipStats stats, GoalHit? hit}) goalStatus(
  FlipData data,
  String? player,
  GoalPeriod period,
  DateTime at,
) {
  final scope = goalPeriod(period);
  final start = startOf(scope, at)!;
  final records = data.records.where(
    (record) => player == null || record.playerId == player,
  );
  return (
    rule: goalRuleAt(data.journal.goals, player, period, at),
    stats: FlipStats.from(forPeriod(records, scope, at)),
    hit: data.journal.hits
        .where(
          (hit) =>
              hit.playerId == player &&
              hit.period == period &&
              hit.start.isAtSameMomentAs(start),
        )
        .firstOrNull,
  );
}

Iterable<GoalHit> newGoalHits(FlipData data, DateTime at) sync* {
  final profiles = data.journal.goals
      .map((item) => (item.playerId, item.period))
      .toSet();
  for (final (player, period) in profiles) {
    final state = goalStatus(data, player, period, at);
    final target = state.rule?.targets;
    if (target == null || state.hit != null) continue;
    final s = state.stats;
    if (s.attempts >= target.attempts &&
        s.upright >= target.upright &&
        s.caps >= target.caps) {
      yield GoalHit(
        player,
        period,
        startOf(goalPeriod(period), at)!,
        at,
        target,
      );
    }
  }
}

int goalStreak(Iterable<GoalHit> hits, String? player, DateTime at) {
  final dates = hits
      .where((hit) => hit.playerId == player && hit.period == GoalPeriod.daily)
      .map((hit) => dayOf(hit.start))
      .toSet();
  var cursor = dayOf(at);
  if (!dates.contains(cursor)) cursor = offsetDay(cursor, -1);
  var count = 0;
  while (dates.contains(cursor)) {
    count++;
    cursor = offsetDay(cursor, -1);
  }
  return count;
}

GoalTargets? suggestedGoal(
  Iterable<FlipRecord> rows,
  GoalPeriod period,
  DateTime at,
) {
  final scope = goalPeriod(period);
  final until = startOf(scope, at)!;
  final cutoff = switch (period) {
    GoalPeriod.daily => offsetDay(until, -28),
    GoalPeriod.weekly => offsetDay(until, -7 * 12),
    GoalPeriod.monthly => DateTime(until.year, until.month - 12),
    GoalPeriod.yearly => DateTime(until.year - 4),
  };
  final (minimumPeriods, minimumAttempts) = switch (period) {
    GoalPeriod.daily => (7, 35),
    GoalPeriod.weekly => (4, 80),
    GoalPeriod.monthly => (3, 120),
    GoalPeriod.yearly => (2, 200),
  };
  final periods = <DateTime, FlipStats>{};
  for (final row in rows) {
    if (row.outcome.isAttempt &&
        !row.at.isBefore(cutoff) &&
        row.at.isBefore(until)) {
      periods
          .putIfAbsent(startOf(scope, row.at)!, FlipStats.new)
          .add(row.outcome);
    }
  }
  if (periods.length < minimumPeriods ||
      periods.values.fold(0, (sum, item) => sum + item.attempts) <
          minimumAttempts) {
    return null;
  }

  int median(int Function(FlipStats) value) {
    final values = periods.values.map(value).toList()..sort();
    final middle = values[values.length ~/ 2];
    return middle == 0
        ? 0
        : math.min(1000000, middle + math.max(1, (middle * .1).floor()));
  }

  return GoalTargets(
    median((s) => s.attempts),
    median((s) => s.upright),
    median((s) => s.caps),
  );
}

DateTime? practiceOn(ScheduledPractice item, DateTime day) {
  final origin = item.at.toLocal();
  final today = dayOf(day);
  if (today.isBefore(dayOf(origin))) return null;
  final matches = switch (item.repeat) {
    ScheduleRepeat.once => today == dayOf(origin),
    ScheduleRepeat.daily => true,
    ScheduleRepeat.weekly => today.weekday == origin.weekday,
    ScheduleRepeat.monthly =>
      today.day ==
          math.min(origin.day, DateTime(today.year, today.month + 1, 0).day),
  };
  return matches
      ? DateTime(today.year, today.month, today.day, origin.hour, origin.minute)
      : null;
}

DateTime? upcomingPractice(ScheduledPractice item, DateTime from) {
  if (!item.at.isBefore(from)) return item.at.toLocal();
  for (var i = 0; i <= 32; i++) {
    final at = practiceOn(item, offsetDay(dayOf(from), i));
    if (at != null && !at.isBefore(from)) return at;
  }
  return null;
}

DateTime? dueReminder(ScheduledPractice item, DateTime now) {
  final lead = item.remindMinutes;
  if (lead == null) return null;
  for (final day in [
    offsetDay(dayOf(now), -1),
    dayOf(now),
    offsetDay(dayOf(now), 1),
  ]) {
    final at = practiceOn(item, day);
    if (at == null || item.remindedAt?.isAtSameMomentAs(at) == true) continue;
    final notifying = at.subtract(Duration(minutes: lead));
    if (!now.isBefore(notifying) &&
        now.isBefore(at.add(const Duration(minutes: 5)))) {
      return at;
    }
  }
  return null;
}
