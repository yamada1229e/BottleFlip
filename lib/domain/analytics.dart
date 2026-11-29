import 'dart:math' as math;

import 'competition.dart' show winnerOf;
import 'models.dart';

part 'achievement_catalog.dart';

enum Period { day, week, month, year, all }

DateTime dayOf(DateTime at) {
  final local = at.toLocal();
  return DateTime(local.year, local.month, local.day);
}

DateTime offsetDay(DateTime at, int days) =>
    DateTime(at.year, at.month, at.day + days);

DateTime? startOf(Period period, DateTime now) {
  final today = dayOf(now);
  return switch (period) {
    Period.day => today,
    Period.week => offsetDay(today, 1 - today.weekday),
    Period.month => DateTime(today.year, today.month),
    Period.year => DateTime(today.year),
    Period.all => null,
  };
}

DateTime? endOf(Period period, DateTime now) {
  final start = startOf(period, now);
  return switch (period) {
    Period.day => offsetDay(start!, 1),
    Period.week => offsetDay(start!, 7),
    Period.month => DateTime(start!.year, start.month + 1),
    Period.year => DateTime(start!.year + 1),
    Period.all => null,
  };
}

List<FlipRecord> ordered(Iterable<FlipRecord> records) =>
    records.toList()..sort((a, b) {
      final time = a.at.compareTo(b.at);
      return time == 0 ? a.id.compareTo(b.id) : time;
    });

Iterable<FlipRecord> forPeriod(
  Iterable<FlipRecord> records,
  Period period,
  DateTime now,
) {
  final start = startOf(period, now);
  final end = endOf(period, now);
  return start == null
      ? records
      : records.where((r) => !r.at.isBefore(start) && r.at.isBefore(end!));
}

class FlipStats {
  int attempts = 0;
  int upright = 0;
  int caps = 0;
  int current = 0;
  int currentCap = 0;
  int best = 0;
  int bestCap = 0;

  int get successes => upright + caps;
  double get rate => attempts == 0 ? 0 : successes / attempts;
  double get uprightRate => attempts == 0 ? 0 : upright / attempts;
  double get capRate => attempts == 0 ? 0 : caps / attempts;
  int get misses => attempts - successes;

  void add(Outcome outcome) {
    if (!outcome.isAttempt) return;
    attempts++;
    if (outcome == Outcome.upright) upright++;
    if (outcome == Outcome.cap) caps++;
    current = outcome.isSuccess ? current + 1 : 0;
    currentCap = outcome == Outcome.cap ? currentCap + 1 : 0;
    best = math.max(current, best);
    bestCap = math.max(currentCap, bestCap);
  }

  factory FlipStats.from(Iterable<FlipRecord> records) {
    final stats = FlipStats();
    for (final record in ordered(records)) {
      stats.add(record.outcome);
    }
    return stats;
  }

  FlipStats();

  FlipStats copy() => FlipStats()
    ..attempts = attempts
    ..upright = upright
    ..caps = caps
    ..current = current
    ..currentCap = currentCap
    ..best = best
    ..bestCap = bestCap;
}

enum AchievementMetric {
  successes,
  streak,
  caps,
  capStreak,
  upright,
  attempts,
  practiceDays,
  practiceChain,
  completedSessions,
  matchesPlayed,
  matchWins,
  distinctBottles,
  waterVolumes,
  videos,
  clips;

  int value(FlipStats stats, [Map<AchievementMetric, int> extra = const {}]) =>
      switch (this) {
        successes => stats.successes,
        streak => stats.best,
        caps => stats.caps,
        capStreak => stats.bestCap,
        upright => stats.upright,
        attempts => stats.attempts,
        _ => extra[this] ?? 0,
      };
}

class BadgeDefinition {
  const BadgeDefinition(
    this.name,
    this.metric,
    this.goal,
    this.metal, {
    this.secret = false,
  });

  final String name;
  final AchievementMetric metric;
  final int goal;
  final int metal;
  final bool secret;
  String get id => name;
  BadgeCategory get category => secret
      ? BadgeCategory.secret
      : switch (metric) {
          AchievementMetric.successes ||
          AchievementMetric.upright => BadgeCategory.landing,
          AchievementMetric.caps ||
          AchievementMetric.capStreak => BadgeCategory.cap,
          AchievementMetric.streak => BadgeCategory.streak,
          AchievementMetric.matchesPlayed ||
          AchievementMetric.matchWins => BadgeCategory.versus,
          AchievementMetric.distinctBottles ||
          AchievementMetric.waterVolumes => BadgeCategory.bottle,
          AchievementMetric.videos ||
          AchievementMetric.clips => BadgeCategory.video,
          _ => BadgeCategory.practice,
        };
}

const badgeDefinitions = [
  BadgeDefinition('FIRST FLIP', AchievementMetric.successes, 1, 0),
  BadgeDefinition('BRONZE', AchievementMetric.successes, 10, 0),
  BadgeDefinition('SILVER', AchievementMetric.successes, 50, 1),
  BadgeDefinition('GOLD', AchievementMetric.successes, 100, 2),
  BadgeDefinition('PLATINUM', AchievementMetric.successes, 500, 3),
  BadgeDefinition('DIAMOND', AchievementMetric.successes, 1000, 4),
  BadgeDefinition('LEGEND', AchievementMetric.successes, 10000, 5),
  BadgeDefinition('DOUBLE', AchievementMetric.streak, 2, 0),
  BadgeDefinition('TRIPLE', AchievementMetric.streak, 3, 1),
  BadgeDefinition('PERFECT 5', AchievementMetric.streak, 5, 2),
  BadgeDefinition('PERFECT 10', AchievementMetric.streak, 10, 3),
  BadgeDefinition('PERFECT 20', AchievementMetric.streak, 20, 5),
  BadgeDefinition('CAP FIRST', AchievementMetric.caps, 1, 3),
  BadgeDefinition('CAP BRONZE', AchievementMetric.caps, 10, 0),
  BadgeDefinition('CAP SILVER', AchievementMetric.caps, 50, 1),
  BadgeDefinition('CAP GOLD', AchievementMetric.caps, 100, 2),
  BadgeDefinition('CAP DOUBLE', AchievementMetric.capStreak, 2, 3),
  BadgeDefinition('CAP TRIPLE', AchievementMetric.capStreak, 3, 3),
  BadgeDefinition('CAP MASTER', AchievementMetric.capStreak, 5, 4),
  BadgeDefinition('CAP GOD', AchievementMetric.capStreak, 10, 5),
  ..._newBadges,
];

class BadgeProgress {
  const BadgeProgress(this.badge, this.value, this.unlockedAt);

  final BadgeDefinition badge;
  final int value;
  final DateTime? unlockedAt;
  bool get unlocked => unlockedAt != null;
}

List<BadgeProgress> achievements(
  Iterable<FlipRecord> records, {
  Iterable<SessionLog> sessions = const [],
  Iterable<VideoCredit> videos = const [],
  Iterable<FlipRecord>? matchRecords,
  String? player,
  bool unassigned = false,
}) {
  final activity = _AchievementActivity();
  final remaining = badgeDefinitions.toSet();
  final dates = <BadgeDefinition, DateTime>{};
  final rows = ordered(records);
  final events = <(DateTime, void Function())>[];
  final bySession = <String, List<FlipRecord>>{};
  if (sessions.any((item) => item.plan.competitive && item.ended != null)) {
    for (final item in matchRecords ?? rows) {
      if (item.competitorId != null) {
        bySession.putIfAbsent(item.sessionId, () => []).add(item);
      }
    }
  }
  for (final item in sessions) {
    final ended = item.ended;
    if (ended == null || item.end != SessionEnd.completed) continue;
    if (item.plan.competitive) {
      final includes = item.competitors.any(
        (member) =>
            !item.forfeits.contains(member.id) &&
            (unassigned
                ? member.playerId == null
                : player == null || member.playerId == player),
      );
      if (!includes) continue;
      final winner = winnerOf(item, bySession[item.id] ?? const []);
      events.add((
        ended,
        () {
          activity.count(AchievementMetric.matchesPlayed);
          if (winner != null &&
              (unassigned
                  ? winner.playerId == null
                  : player == null || winner.playerId == player)) {
            activity.count(AchievementMetric.matchWins);
          }
        },
      ));
    } else if (unassigned
        ? item.playerId == null
        : player == null || item.playerId == player) {
      events.add((
        ended,
        () => activity.count(AchievementMetric.completedSessions),
      ));
    }
  }
  for (final item in videos) {
    if (unassigned
        ? item.playerId == null
        : player == null || item.playerId == player) {
      events.add((
        item.at,
        () => activity.count(
          item.clip ? AchievementMetric.clips : AchievementMetric.videos,
        ),
      ));
    }
  }
  events.sort((a, b) => a.$1.compareTo(b.$1));
  void check(DateTime at) {
    remaining.removeWhere((badge) {
      if (badge.metric.value(activity.stats, activity.extra) < badge.goal) {
        return false;
      }
      dates[badge] = at;
      return true;
    });
  }

  var cursor = 0;
  for (final row in rows) {
    while (cursor < events.length && !events[cursor].$1.isAfter(row.at)) {
      final (at, update) = events[cursor++];
      update();
      check(at);
    }
    activity.record(row);
    check(row.at);
    if (remaining.isEmpty) break;
  }
  while (cursor < events.length && remaining.isNotEmpty) {
    final (at, update) = events[cursor++];
    update();
    check(at);
  }
  return [
    for (final badge in badgeDefinitions)
      BadgeProgress(
        badge,
        math.min(
          badge.goal,
          badge.metric.value(activity.stats, activity.extra),
        ),
        dates[badge],
      ),
  ];
}

class TrendPoint {
  const TrendPoint(this.at, this.attempts, this.successes);

  final DateTime at;
  final int attempts, successes;
}

List<TrendPoint> trend(
  Iterable<FlipRecord> records,
  Period period,
  DateTime now,
) {
  final byTime = ordered(
    forPeriod(records, period, now).where((record) => record.outcome.isAttempt),
  );
  final start = startOf(period, now);
  final end = endOf(period, now);
  final buckets = <DateTime, List<int>>{};

  DateTime bucket(DateTime at) {
    final local = at.toLocal();
    return switch (period) {
      Period.day => DateTime(
        local.year,
        local.month,
        local.day,
        local.hour ~/ 3 * 3,
      ),
      Period.week || Period.month => dayOf(local),
      Period.year || Period.all => DateTime(local.year, local.month),
    };
  }

  if (period == Period.day) {
    for (var hour = 0; hour < 24; hour += 3) {
      buckets[DateTime(start!.year, start.month, start.day, hour)] = [0, 0];
    }
  } else if (period == Period.year) {
    for (var month = 1; month <= 12; month++) {
      buckets[DateTime(start!.year, month)] = [0, 0];
    }
  } else if (start != null) {
    for (var date = start; date.isBefore(end!); date = offsetDay(date, 1)) {
      buckets[date] = [0, 0];
    }
  } else if (byTime.isNotEmpty) {
    final first = bucket(byTime.first.at);
    final last = bucket(byTime.last.at);
    final span = (last.year - first.year) * 12 + last.month - first.month;
    if (span <= 120) {
      for (var month = 0; month <= span; month++) {
        buckets[DateTime(first.year, first.month + month)] = [0, 0];
      }
    }
  }
  for (final record in byTime) {
    final values = buckets.putIfAbsent(bucket(record.at), () => [0, 0]);
    values[0]++;
    if (record.outcome.isSuccess) values[1]++;
  }
  return [
    for (final item in buckets.entries)
      TrendPoint(item.key, item.value[0], item.value[1]),
  ];
}
