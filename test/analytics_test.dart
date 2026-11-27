import 'package:bottleflip/domain/analytics.dart';
import 'package:bottleflip/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

FlipRecord record(
  int sequence,
  Outcome outcome, {
  DateTime? at,
  String? playerId,
}) => FlipRecord(
  id: 'record-$sequence',
  at: at ?? DateTime(2026, 11, 26, 8, sequence),
  sessionId: 'session',
  playerId: playerId,
  mode: CaptureMode.manual,
  original: outcome,
);

void main() {
  test(
    'excluded records preserve both streaks and do not count as attempts',
    () {
      final records = [
        record(6, Outcome.miss),
        record(4, Outcome.cap),
        record(2, Outcome.excluded),
        record(1, Outcome.cap),
        record(5, Outcome.upright),
        record(3, Outcome.cap),
      ];
      final stats = FlipStats.from(records);
      expect(stats.attempts, 5);
      expect(stats.upright, 1);
      expect(stats.caps, 3);
      expect(stats.rate, closeTo(0.8, 0.0001));
      expect(stats.best, 4);
      expect(stats.bestCap, 3);
      expect(stats.current, 0);
      expect(stats.currentCap, 0);
    },
  );

  test('corrections preserve originals and recompute achievement dates and streaks', () {
    final first = record(1, Outcome.cap);
    final second = record(2, Outcome.miss);
    final third = record(3, Outcome.cap);
    BadgeProgress badge(List<BadgeProgress> progress, String name) =>
        progress.singleWhere((item) => item.badge.name == name);

    final before = achievements([first, second, third]);
    expect(before.take(20).map((item) => item.badge.id), [
      'FIRST FLIP',
      'BRONZE',
      'SILVER',
      'GOLD',
      'PLATINUM',
      'DIAMOND',
      'LEGEND',
      'DOUBLE',
      'TRIPLE',
      'PERFECT 5',
      'PERFECT 10',
      'PERFECT 20',
      'CAP FIRST',
      'CAP BRONZE',
      'CAP SILVER',
      'CAP GOLD',
      'CAP DOUBLE',
      'CAP TRIPLE',
      'CAP MASTER',
      'CAP GOD',
    ]);
    expect(badge(before, 'CAP DOUBLE').unlocked, isFalse);
    final corrected = second.correct(Outcome.cap, DateTime(2026, 11, 30));
    final after = achievements([first, corrected, third]);
    expect(corrected.original, Outcome.miss);
    expect(corrected.outcome, Outcome.cap);
    expect(badge(after, 'FIRST FLIP').unlockedAt, first.at);
    expect(badge(after, 'CAP DOUBLE').unlockedAt, second.at);
    expect(badge(after, 'CAP TRIPLE').unlockedAt, third.at);

    final retracted = corrected.correct(Outcome.upright, DateTime(2026, 12));
    final updated = achievements([first, retracted, third]);
    expect(badge(updated, 'CAP DOUBLE').unlocked, isFalse);
    expect(badge(updated, 'TRIPLE').unlockedAt, third.at);
    expect(retracted.corrections.map((c) => c.outcome), [
      Outcome.cap,
      Outcome.upright,
    ]);
  });

  test(
    'day, ISO week and month select local calendar dates and chart buckets',
    () {
      final now = DateTime(2026, 11, 26, 16);
      final records = [
        record(1, Outcome.cap, at: DateTime(2026, 10, 31)),
        record(2, Outcome.cap, at: DateTime(2026, 11, 22, 23, 59)),
        record(3, Outcome.miss, at: DateTime(2026, 11, 23)),
        record(4, Outcome.upright, at: DateTime(2026, 11, 26, 9).toUtc()),
        record(5, Outcome.excluded, at: DateTime(2026, 11, 26, 10)),
        record(6, Outcome.cap, at: DateTime(2026, 12)),
      ];
      expect(forPeriod(records, Period.day, now).map((r) => r.id), [
        'record-4',
        'record-5',
      ]);
      expect(forPeriod(records, Period.week, now).map((r) => r.id), [
        'record-3',
        'record-4',
        'record-5',
      ]);
      expect(forPeriod(records, Period.month, now).length, 4);
      final points = trend(
        forPeriod(records, Period.day, now),
        Period.day,
        now,
      );
      expect(points.length, 8);
      expect(points[3].at.hour, 9);
      expect(points[3].attempts, 1);
      expect(points[3].successes, 1);
    },
  );
}
