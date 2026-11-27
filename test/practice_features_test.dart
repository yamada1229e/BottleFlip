import 'package:bottleflip/domain/analytics.dart';
import 'package:bottleflip/domain/competition.dart';
import 'package:bottleflip/domain/goals.dart';
import 'package:bottleflip/domain/insights.dart';
import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/services/session_progress.dart';
import 'package:flutter_test/flutter_test.dart';

import 'controller_test.dart' show MemoryStore;

final _origin = DateTime(2026, 11, 23, 15);
const _pro = Competitor('a', 'Alice', 0, playerId: 'alice');
const _guest = Competitor('b', 'Guest', 1);
const _other = Competitor('c', 'Bob', 2, playerId: 'bob');
const _players = [Player('alice', 'Alice', 0, 0), Player('bob', 'Bob', 0, 2)];

FlipRecord _record(
  int sequence,
  Outcome outcome, {
  Competitor? member,
  String? player,
  String session = 'session',
  DateTime? at,
  int? turnMs,
  CaptureMode mode = CaptureMode.camera,
}) => FlipRecord(
  id: 'row-$sequence',
  at: (at ?? _origin).add(Duration(seconds: sequence)),
  sessionId: session,
  playerId: member == null ? player : member.playerId,
  competitorId: member?.id,
  turnElapsedMs: turnMs,
  bottleId: 'water',
  bottleName: 'Water',
  waterMl: 125,
  mode: mode,
  original: outcome,
);

SessionLog _match(
  MatchRule rule, {
  Iterable<String> forfeits = const [],
  List<Competitor> members = const [_pro, _guest],
}) => SessionLog(
  id: 'session',
  started: _origin,
  plan: SessionPlan(
    kind: SessionKind.versus,
    rule: rule,
    attempts: 4,
    successes: 1,
    uprightPoints: 1,
    capPoints: 3,
  ),
  preference: CapturePreference.automatic,
  competitors: members,
  ended: _origin.add(const Duration(minutes: 4)),
  end: SessionEnd.completed,
  forfeits: forfeits,
  changes: [CaptureChange(_origin, CaptureMode.camera)],
);

void main() {
  test('custom matches end at a point goal only after an equal round', () {
    final match = SessionProgress(
      const SessionPlan(
        kind: SessionKind.versus,
        rule: MatchRule.custom,
        pointGoal: 3,
      ),
      [_pro, _guest],
    )..resume(0);
    match.accept(Outcome.cap, 1000);
    expect(match.completed, isFalse);
    match.accept(Outcome.miss, 1800);
    expect(match.completed, isTrue);
  });

  test('proposes a goal only from sufficient completed periods', () {
    final records = [
      for (var i = 0; i < 35; i++)
        _record(
          i,
          Outcome.upright,
          at: offsetDay(dayOf(_origin), -(1 + i ~/ 5)),
        ),
    ];
    expect(suggestedGoal(records, GoalPeriod.daily, _origin)?.attempts, 6);
    expect(suggestedGoal(records, GoalPeriod.weekly, _origin), isNull);
  });
  test('session plans cover free, fixed attempts/time/success/streak, versus and custom', () {
    for (final kind in SessionKind.values) {
      final plan = SessionPlan(
        kind: kind,
        attempts: 2,
        successes: 1,
        seconds: 5,
        streak: 2,
      );
      final progress = SessionProgress(
        plan,
        kind == SessionKind.versus ? [_pro, _guest] : [],
      )..resume(0);
      progress.accept(Outcome.review, 200);
      expect(progress.stats.attempts, 0);
      progress.accept(Outcome.upright, 1000);
      if (kind == SessionKind.versus) {
        expect(progress.current, _guest);
        expect(progress.acceptsAt(1500), isFalse);
        progress.accept(Outcome.cap, 1500);
        expect(progress.stats.attempts, 1);
        progress.accept(Outcome.cap, 1800);
        expect(progress.current, _pro);
        continue;
      }
      if (kind == SessionKind.time) {
        progress.pause(1500);
        expect(progress.timeExpired(9999), isFalse);
        progress.resume(11000);
        expect(progress.elapsed(11100), 1600);
        progress.timeUp(14500);
      } else {
        progress.accept(Outcome.upright, 2000);
      }
      expect(progress.completed, kind != SessionKind.free, reason: kind.name);
    }
  });

  test('all seven match score rules use review, ties, corrections and forfeits properly', () {
    final rows = [
      _record(1, Outcome.upright, member: _pro, turnMs: 2600),
      _record(2, Outcome.cap, member: _guest, turnMs: 1700),
      _record(3, Outcome.review, member: _guest, turnMs: 3000),
      _record(4, Outcome.upright, member: _pro, turnMs: 3100),
    ];
    for (final rule in MatchRule.values) {
      final result = matchStandings(_match(rule), rows);
      expect(
        result
            .where((item) => item.member.id == _guest.id)
            .single
            .stats
            .attempts,
        1,
      );
      final winner = winnerOf(_match(rule), rows);
      expect(winner?.id, switch (rule) {
        MatchRule.timeAttack ||
        MatchRule.cap ||
        MatchRule.points ||
        MatchRule.custom => _guest.id,
        _ => _pro.id,
      }, reason: rule.name);
    }
    final match = _match(MatchRule.cap);
    expect(
      winnerOf(match, [rows.first.correct(Outcome.cap, _origin), rows[1]]),
      isNull,
    );
    expect(
      winnerOf(_match(MatchRule.points, forfeits: [_pro.id]), rows),
      isNull,
    );
    expect(
      matchStandings(
        _match(MatchRule.points, forfeits: [_guest.id]),
        rows,
      ).last.rank,
      isNull,
    );
  });

  test('rankings filter minimum attempts and guests and assign equal ranks at local date boundaries', () {
    final first = DateTime(2026, 1, 1);
    final records = [
      for (var i = 0; i < 9; i++)
        _record(i, Outcome.cap, member: _pro, at: first),
      for (var i = 10; i < 20; i++)
        _record(i, Outcome.upright, member: _other, at: first),
      _record(22, Outcome.cap, member: _guest, at: first),
      _record(0, Outcome.cap, member: _pro, at: DateTime(2025, 12, 31)),
    ];
    final data = FlipData(records: records, players: _players);
    final stats = rankings(data, Period.year, RankingMetric.rate, _origin);
    expect(stats.single.player.id, 'bob');
    final equal = rankings(
      data.copyWith(
        records: [
          ...records,
          _record(23, Outcome.upright, member: _pro, at: first),
        ],
      ),
      Period.year,
      RankingMetric.attempts,
      _origin,
    );
    expect(equal.map((row) => row.rank), [1, 1]);
  });

  test(
    '50 unique achievements retain original names and recalculate after edits',
    () {
      expect(badgeDefinitions.length, 50);
      expect(badgeDefinitions.map((badge) => badge.id).toSet().length, 50);
      expect(badgeDefinitions.where((badge) => badge.secret).length, 4);
      expect(badgeDefinitions.first.name, 'FIRST FLIP');
      expect(badgeDefinitions[19].name, 'CAP GOD');
      final clips = ActivityJournal(
        videos: [VideoCredit('clip', _origin, 'alice', true)],
      );
      final rows = [
        _record(1, Outcome.upright, member: _pro),
        _record(2, Outcome.miss, member: _guest),
      ];
      final data = FlipData(
        players: _players,
        records: rows,
        sessions: [_match(MatchRule.attempts)],
        journal: clips,
      );
      Map<String, BadgeProgress> earned(FlipData source) => {
        for (final badge in profileAchievements(source, player: 'alice'))
          badge.badge.id: badge,
      };
      expect(earned(data)['FIRST WIN']!.unlocked, isTrue);
      expect(earned(data)['FIRST CUT']!.unlocked, isTrue);
      expect(
        earned(
          data.copyWith(
            records: [rows.first.correct(Outcome.excluded, _origin), rows.last],
          ),
        )['FIRST WIN']!.unlocked,
        isFalse,
      );
      expect(
        earned(
          data.copyWith(journal: const ActivityJournal()),
        )['FIRST CUT']!.unlocked,
        isFalse,
      );
    },
  );

  test('goal revisions, weekday specificity, historical hits and sparse suggestions', () {
    final monday = dayOf(_origin);
    final targets = const GoalTargets(1, 1, 0);
    final rules = [
      GoalRule(
        'daily',
        null,
        GoalPeriod.daily,
        0,
        monday,
        const GoalTargets(2, 0, 0),
      ),
      GoalRule(
        'monday',
        null,
        GoalPeriod.daily,
        DateTime.monday,
        monday,
        targets,
      ),
    ];
    final data = FlipData(
      records: [_record(0, Outcome.upright)],
      journal: ActivityJournal(goals: rules),
    );
    expect(
      goalStatus(data, null, GoalPeriod.daily, _origin).rule?.id,
      'monday',
    );
    final hit = newGoalHits(data, _origin).single;
    expect(hit.targets.upright, 1);
    final revision = nextGoalEffective(
      rules,
      null,
      GoalPeriod.daily,
      DateTime.monday,
      _origin,
    );
    expect(revision, offsetDay(monday, 7));
    final saved = data.copyWith(
      journal: data.journal.copyWith(hits: [hit]),
      records: [],
    );
    expect(goalStreak(saved.journal.hits, null, _origin), 1);
    expect(newGoalHits(saved, _origin), isEmpty);
    expect(suggestedGoal(data.records, GoalPeriod.daily, _origin), isNull);
  });

  test('calendar repeats monthly on the last valid day and consumes reminders once', () {
    final item = ScheduledPractice(
      id: 'training',
      title: 'Practice',
      at: DateTime(2026, 1, 31, 8),
      repeat: ScheduleRepeat.monthly,
      remindMinutes: 15,
    );
    final expected = DateTime(2026, 2, 28, 8);
    expect(practiceOn(item, DateTime(2026, 2, 28)), expected);
    expect(dueReminder(item, DateTime(2026, 2, 28, 7, 46)), expected);
    expect(
      dueReminder(item.mark(expected), DateTime(2026, 2, 28, 7, 50)),
      isNull,
    );
    final nearMidnight = ScheduledPractice(
      id: 'night',
      title: 'Night',
      at: DateTime(2026, 11, 24, 0, 10),
      remindMinutes: 15,
    );
    expect(
      dueReminder(nearMidnight, DateTime(2026, 11, 23, 23, 59)),
      nearMidnight.at,
    );
  });

  test('statistics groups using the recorded mode and do not give advice on tiny samples', () {
    final rows = [
      _record(0, Outcome.upright),
      _record(1, Outcome.miss, mode: CaptureMode.hybrid),
    ];
    expect(
      breakdown(rows, (row) => row.mode.name).keys,
      unorderedEquals(['camera', 'hybrid']),
    );
    expect(
      practiceInsight(comparePeriods(rows, Period.week, _origin)),
      PracticeInsight.insufficient,
    );
  });

  test('v3 streaming backup and restore undo preserve sessions and the journal without altering guests', () async {
    final rows = [_record(1, Outcome.cap, member: _guest)];
    final journal = ActivityJournal(
      layouts: [
        HomeLayout(
          'alice',
          order: HomeCard.values.reversed,
          hidden: [HomeCard.bottles],
        ),
      ],
      goals: [
        GoalRule(
          'goal',
          'alice',
          GoalPeriod.weekly,
          0,
          dayOf(_origin),
          const GoalTargets(5, 2, 0),
        ),
      ],
      schedules: [
        ScheduledPractice(
          id: 'schedule',
          title: '練習',
          at: _origin,
          playerId: 'alice',
        ),
      ],
      videos: [VideoCredit('clip', _origin, 'alice', true)],
    );
    final data = FlipData(
      players: _players,
      records: rows,
      sessions: [_match(MatchRule.cap)],
      journal: journal,
      preferences: const Preferences(
        capturePreference: CapturePreference.camera,
      ),
    );
    final input = await BackupStream.read(BackupStream.write(data));
    expect(input.archiveVersion, 3);
    expect(input.encode(), data.encode());
    final store = MemoryStore()..data = input;
    final controller = FlipController(store: store, data: input);
    addTearDown(controller.dispose);
    await controller.assignSession('session', 'alice');
    expect(controller.data.records.single.playerId, isNull);
    await controller.edit(rows.first.id, Outcome.upright, 'alice');
    expect(controller.data.records.single.playerId, isNull);
    expect(controller.data.records.single.original, Outcome.cap);
    await controller.restore(FlipData());
    await controller.undoRestore();
    expect(
      controller.data.journal.layouts.single.order.first,
      HomeCard.analysis,
    );
    expect(controller.data.sessions.single.competitors.last.playerId, isNull);
  });
}
