import 'analytics.dart';
import 'models.dart';

typedef ComparedPeriod = ({
  DateTime? start,
  DateTime? end,
  FlipStats current,
  FlipStats? previous,
});

ComparedPeriod comparePeriods(
  Iterable<FlipRecord> records,
  Period period,
  DateTime now,
) {
  final start = startOf(period, now);
  final end = endOf(period, now);
  final current = FlipStats.from(forPeriod(records, period, now));
  if (start == null) {
    return (start: null, end: null, current: current, previous: null);
  }
  final before = offsetDay(start, -1);
  return (
    start: start,
    end: end,
    current: current,
    previous: FlipStats.from(forPeriod(records, period, before)),
  );
}

enum AnalysisDimension { bottles, water, time, mode, session }

enum PracticeInsight {
  insufficient,
  steadierCap,
  regularLanding,
  practiceVolume,
  maintain,
}

Map<String, FlipStats> breakdown(
  Iterable<FlipRecord> rows,
  String Function(FlipRecord) dimension,
) {
  final groups = <String, FlipStats>{};
  for (final row in ordered(rows)) {
    if (row.outcome.isAttempt) {
      groups.putIfAbsent(dimension(row), FlipStats.new).add(row.outcome);
    }
  }
  return Map.fromEntries(
    groups.entries.toList()
      ..sort((a, b) => b.value.attempts.compareTo(a.value.attempts)),
  );
}

PracticeInsight practiceInsight(ComparedPeriod data) {
  final stats = data.current, previous = data.previous;
  if (stats.attempts < 20) return PracticeInsight.insufficient;
  if (stats.rate < .30) return PracticeInsight.regularLanding;
  if (stats.rate >= .50 && stats.capRate < .10) {
    return PracticeInsight.steadierCap;
  }
  if (previous != null &&
      previous.attempts >= 20 &&
      stats.attempts * 2 < previous.attempts) {
    return PracticeInsight.practiceVolume;
  }
  return PracticeInsight.maintain;
}

int practiceStreak(Iterable<FlipRecord> rows, DateTime now) {
  final days = rows
      .where((row) => row.outcome.isAttempt)
      .map((row) => dayOf(row.at))
      .toSet();
  var date = dayOf(now);
  if (!days.contains(date)) date = offsetDay(date, -1);
  var length = 0;
  while (days.contains(date)) {
    length++;
    date = offsetDay(date, -1);
  }
  return length;
}
