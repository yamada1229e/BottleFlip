import 'analytics.dart';
import 'models.dart';

class MatchStanding {
  const MatchStanding(
    this.member,
    this.stats,
    this.points,
    this.finishMs,
    this.rank,
  );
  final Competitor member;
  final FlipStats stats;
  final int points;
  final int? finishMs, rank;
}

List<MatchStanding> matchStandings(
  SessionLog match,
  Iterable<FlipRecord> records,
) {
  final rows = <MatchStanding>[];
  final plan = match.plan;
  final turns = <String, List<FlipRecord>>{};
  for (final record in ordered(records.where((r) => r.sessionId == match.id))) {
    if (record.competitorId case final id?) {
      turns.putIfAbsent(id, () => []).add(record);
    }
  }
  for (final member in match.competitors) {
    final history = turns[member.id] ?? const [];
    final stats = FlipStats.from(history);
    final successes = history.where((flip) => flip.outcome.isSuccess);
    final time =
        plan.rule == MatchRule.timeAttack && successes.length >= plan.successes
        ? successes.elementAt(plan.successes - 1).turnElapsedMs
        : null;
    final score = switch (plan.rule) {
      MatchRule.cap => stats.caps,
      MatchRule.streak => stats.best,
      MatchRule.points || MatchRule.custom =>
        stats.upright * plan.uprightPoints + stats.caps * plan.capPoints,
      _ => stats.successes,
    };
    rows.add(MatchStanding(member, stats, score, time, null));
  }

  int compare(MatchStanding a, MatchStanding b) {
    if (plan.rule == MatchRule.timeAttack &&
        (a.finishMs != null || b.finishMs != null)) {
      return (a.finishMs ?? 86400001).compareTo(b.finishMs ?? 86400001);
    }
    return b.points.compareTo(a.points);
  }

  rows.sort((a, b) {
    final group = (match.forfeits.contains(a.member.id) ? 1 : 0).compareTo(
      match.forfeits.contains(b.member.id) ? 1 : 0,
    );
    if (group != 0) return group;
    final value = compare(a, b);
    return value == 0 ? a.member.name.compareTo(b.member.name) : value;
  });

  final ranked = <MatchStanding>[];
  for (final (index, row) in rows.indexed) {
    final rank = match.forfeits.contains(row.member.id)
        ? null
        : index > 0 && compare(row, rows[index - 1]) == 0
        ? ranked.last.rank
        : index + 1;
    ranked.add(
      MatchStanding(row.member, row.stats, row.points, row.finishMs, rank),
    );
  }
  return ranked;
}

Competitor? winnerOf(SessionLog match, Iterable<FlipRecord> records) {
  if (!match.plan.competitive || match.end != SessionEnd.completed) return null;
  final places = matchStandings(match, records);
  final leaders = places.where((row) => row.rank == 1);
  if (leaders.length != 1 ||
      places.where((row) => row.rank != null).length < 2 ||
      leaders.single.stats.attempts == 0) {
    return null;
  }
  return leaders.single.member;
}

enum RankingMetric {
  attempts,
  upright,
  rate,
  caps,
  capRate,
  streak,
  capStreak,
  victories,
}

class RankingEntry {
  const RankingEntry(this.player, this.stats, this.value, this.rank);
  final Player player;
  final FlipStats stats;
  final num value;
  final int rank;
}

const minRankedAttempts = 10;

List<RankingEntry> rankings(
  FlipData data,
  Period period,
  RankingMetric metric,
  DateTime at,
) {
  final grouped = <String, List<FlipRecord>>{};
  for (final row in forPeriod(data.records, period, at)) {
    if (row.playerId case final id? when row.outcome.isAttempt) {
      grouped.putIfAbsent(id, () => []).add(row);
    }
  }
  final victories = <String, int>{};
  if (metric == RankingMetric.victories) {
    final start = startOf(period, at), end = endOf(period, at);
    final bySession = <String, List<FlipRecord>>{};
    for (final row in data.records) {
      bySession.putIfAbsent(row.sessionId, () => []).add(row);
    }
    for (final match in data.sessions) {
      final ended = match.ended;
      if (ended == null ||
          start != null && (ended.isBefore(start) || !ended.isBefore(end!))) {
        continue;
      }
      if (winnerOf(match, bySession[match.id] ?? const [])?.playerId
          case final id?) {
        victories.update(id, (count) => count + 1, ifAbsent: () => 1);
      }
    }
  }
  final rows = <(Player, FlipStats, num)>[];
  for (final player in data.players) {
    final stats = FlipStats.from(grouped[player.id] ?? const []);
    if ((metric == RankingMetric.rate || metric == RankingMetric.capRate) &&
        stats.attempts < minRankedAttempts) {
      continue;
    }
    if (metric != RankingMetric.victories && stats.attempts == 0) continue;
    final value = switch (metric) {
      RankingMetric.attempts => stats.attempts,
      RankingMetric.upright => stats.upright,
      RankingMetric.rate => stats.rate,
      RankingMetric.caps => stats.caps,
      RankingMetric.capRate => stats.capRate,
      RankingMetric.streak => stats.best,
      RankingMetric.capStreak => stats.bestCap,
      RankingMetric.victories => victories[player.id] ?? 0,
    };
    if (metric == RankingMetric.victories && value == 0) continue;
    rows.add((player, stats, value));
  }
  rows.sort((a, b) {
    final value = b.$3.compareTo(a.$3);
    return value == 0 ? a.$1.name.compareTo(b.$1.name) : value;
  });
  final results = <RankingEntry>[];
  for (final (index, row) in rows.indexed) {
    final (player, stats, value) = row;
    final rank = index > 0 && results.last.value == value
        ? results.last.rank
        : index + 1;
    results.add(RankingEntry(player, stats, value, rank));
  }
  return results;
}
