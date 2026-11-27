part of 'analytics.dart';

enum BadgeCategory {
  landing,
  cap,
  streak,
  practice,
  versus,
  bottle,
  video,
  secret,
}

const _newBadges = [
  BadgeDefinition('CLEAN LANDING', AchievementMetric.upright, 1, 0),
  BadgeDefinition('STEADY HAND', AchievementMetric.upright, 25, 1),
  BadgeDefinition('TABLE ACE', AchievementMetric.upright, 250, 2),
  BadgeDefinition('FORM 750', AchievementMetric.upright, 750, 3),
  BadgeDefinition('UPRIGHT 2500', AchievementMetric.upright, 2500, 4),
  BadgeDefinition('PRO FORM', AchievementMetric.upright, 5000, 5),
  BadgeDefinition(
    'TEN GRAND',
    AchievementMetric.upright,
    10000,
    5,
    secret: true,
  ),
  BadgeDefinition('CAP PLATINUM', AchievementMetric.caps, 250, 3),
  BadgeDefinition('CAP DIAMOND', AchievementMetric.caps, 500, 4),
  BadgeDefinition('CAP LEGEND', AchievementMetric.caps, 1000, 5, secret: true),
  BadgeDefinition('PERFECT 30', AchievementMetric.streak, 30, 4),
  BadgeDefinition('PERFECT 50', AchievementMetric.streak, 50, 5, secret: true),
  BadgeDefinition('CAP STREAK 15', AchievementMetric.capStreak, 15, 5),
  BadgeDefinition('FIRST HUNDRED', AchievementMetric.attempts, 100, 1),
  BadgeDefinition('THOUSAND FLIPS', AchievementMetric.attempts, 1000, 3),
  BadgeDefinition('THREE DAYS', AchievementMetric.practiceDays, 3, 0),
  BadgeDefinition('TEN DAYS', AchievementMetric.practiceDays, 10, 2),
  BadgeDefinition('WEEK IN MOTION', AchievementMetric.practiceChain, 7, 4),
  BadgeDefinition('TRAINING SET', AchievementMetric.completedSessions, 10, 3),
  BadgeDefinition('FIRST MATCH', AchievementMetric.matchesPlayed, 1, 0),
  BadgeDefinition('LOCAL LEAGUE', AchievementMetric.matchesPlayed, 10, 2),
  BadgeDefinition('FIRST WIN', AchievementMetric.matchWins, 1, 2),
  BadgeDefinition('HOME CHAMPION', AchievementMetric.matchWins, 10, 5),
  BadgeDefinition('BOTTLE ID', AchievementMetric.distinctBottles, 1, 0),
  BadgeDefinition('BOTTLE COLLECTOR', AchievementMetric.distinctBottles, 5, 3),
  BadgeDefinition('WATER LAB', AchievementMetric.waterVolumes, 3, 3),
  BadgeDefinition('ROLL CAMERA', AchievementMetric.videos, 1, 0),
  BadgeDefinition('VIDEO DIARY', AchievementMetric.videos, 5, 2),
  BadgeDefinition('FIRST CUT', AchievementMetric.clips, 1, 3),
  BadgeDefinition('CUTTING ROOM', AchievementMetric.clips, 5, 5, secret: true),
];

List<BadgeProgress> profileAchievements(
  FlipData data, {
  String? player,
  bool unassigned = false,
}) {
  final rows = switch ((player, unassigned)) {
    (_, true) => data.records.where((item) => item.playerId == null),
    (final id?, false) => data.records.where((item) => item.playerId == id),
    _ => data.records,
  };
  return achievements(
    rows,
    sessions: data.sessions,
    videos: data.journal.videos,
    player: player,
    unassigned: unassigned,
    matchRecords: data.records,
  );
}

BadgeProgress? nextBadge(Iterable<BadgeProgress> badges) {
  final pending =
      badges.where((item) => !item.unlocked && !item.badge.secret).toList()
        ..sort((a, b) {
          final progress = (b.value / b.badge.goal).compareTo(
            a.value / a.badge.goal,
          );
          return progress == 0
              ? a.badge.goal.compareTo(b.badge.goal)
              : progress;
        });
  return pending.firstOrNull;
}

class _AchievementActivity {
  final stats = FlipStats();
  final extra = <AchievementMetric, int>{};
  final _days = <DateTime>{};
  final _bottles = <String>{};
  final _volumes = <int>{};
  DateTime? _lastDay;
  int _consecutive = 0;
  void count(AchievementMetric metric) =>
      extra.update(metric, (value) => value + 1, ifAbsent: () => 1);

  void record(FlipRecord row) {
    stats.add(row.outcome);
    if (!row.outcome.isAttempt) return;
    final day = dayOf(row.at);
    if (_days.add(day)) {
      _consecutive = _lastDay == offsetDay(day, -1) ? _consecutive + 1 : 1;
      _lastDay = day;
      extra[AchievementMetric.practiceDays] = _days.length;
      extra[AchievementMetric.practiceChain] = math.max(
        _consecutive,
        extra[AchievementMetric.practiceChain] ?? 0,
      );
    }
    if (row.bottleId case final id?) {
      if (_bottles.add(id)) {
        extra[AchievementMetric.distinctBottles] = _bottles.length;
      }
    }
    if (row.waterMl case final amount?) {
      if (_volumes.add(amount)) {
        extra[AchievementMetric.waterVolumes] = _volumes.length;
      }
    }
  }
}
