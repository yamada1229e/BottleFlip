import 'dart:math' as math;

import '../domain/models.dart';

typedef MeasurementDecision = ({Outcome outcome, MeasurementEvidence evidence});

/// Timestamps are normalized to one monotonic clock per session by the sources.
class MeasurementFusion {
  MeasurementFusion(this.mode, this.rules) {
    if (!mode.isLive) throw ArgumentError.value(mode, 'mode');
  }

  final CaptureMode mode;
  final MeasurementRules rules;
  static const toleranceMs = 350;
  static const maxArrivalDelayMs = 2200;

  final _pending = <SourceReading>[];
  final _seenIds = <(MeasurementSource, String)>{};
  final _acceptedIntervals = <SourceReading>[];
  final _closed = <SourceReading>[];

  bool get awaitingPair => _pending.isNotEmpty;

  List<MeasurementDecision> interrupt(Iterable<SourceReading> partial) {
    final readings = [..._pending, ...partial.where((item) => item.isValid)];
    _pending.clear();
    final results = <MeasurementDecision>[];
    while (readings.isNotEmpty) {
      final reading = readings.removeAt(0);
      final other = readings.indexWhere(
        (candidate) =>
            candidate.source != reading.source && _matches(candidate, reading),
      );
      results.add((
        outcome: Outcome.review,
        evidence: MeasurementEvidence(
          rules: rules,
          readings: [reading, if (other >= 0) readings.removeAt(other)],
          reason: ReviewReason.interrupted,
        ),
      ));
    }
    return results;
  }

  List<MeasurementDecision> add(SourceReading reading, int nowMs) {
    if (!reading.isValid ||
        reading.endMs > nowMs + toleranceMs ||
        nowMs - reading.endMs > maxArrivalDelayMs ||
        !_accepts(reading.source) ||
        !_seenIds.add((reading.source, reading.id)) ||
        _acceptedIntervals.any(
          (item) => item.source == reading.source && _overlaps(item, reading),
        ) ||
        _closed.any(
          (item) => item.source != reading.source && _matches(item, reading),
        )) {
      return const [];
    }
    _acceptedIntervals.removeWhere(
      (item) => nowMs - item.endMs > 2 * maxArrivalDelayMs,
    );
    _closed.removeWhere((item) => nowMs - item.endMs > 2 * maxArrivalDelayMs);
    _acceptedIntervals.add(reading);
    if (mode != CaptureMode.hybrid) {
      return [
        _decide([reading]),
      ];
    }
    final candidates =
        _pending
            .where(
              (item) =>
                  item.source != reading.source && _matches(item, reading),
            )
            .toList()
          ..sort(
            (a, b) => (a.startMs - reading.startMs).abs().compareTo(
              (b.startMs - reading.startMs).abs(),
            ),
          );
    if (candidates.isEmpty) {
      _pending.add(reading);
      return expire(nowMs);
    }
    final match = candidates.first;
    _pending.remove(match);
    return [
      _decide([match, reading]),
      ...expire(nowMs),
    ];
  }

  List<MeasurementDecision> expire(int nowMs, {bool all = false}) {
    final expired = _pending
        .where((item) => all || nowMs - item.endMs > maxArrivalDelayMs)
        .toList();
    _pending.removeWhere(expired.contains);
    _closed.addAll(expired);
    return [
      for (final item in expired) _decide([item], missing: true),
    ];
  }

  bool _accepts(MeasurementSource source) =>
      mode == CaptureMode.hybrid ||
      mode == CaptureMode.camera && source == MeasurementSource.camera ||
      mode == CaptureMode.ble && source == MeasurementSource.ble;

  static bool _overlaps(SourceReading a, SourceReading b) =>
      a.startMs <= b.endMs &&
      b.startMs <= a.endMs &&
      (a.startMs - b.startMs).abs() <= toleranceMs;

  static bool _matches(SourceReading a, SourceReading b) =>
      (a.startMs - b.startMs).abs() <= toleranceMs &&
      (a.endMs - b.endMs).abs() <= 750;

  MeasurementDecision _decide(
    List<SourceReading> readings, {
    bool missing = false,
  }) {
    final first = readings.first;
    final other = readings.length == 2 ? readings.last : null;
    final weight = first.source == MeasurementSource.camera
        ? rules.cameraWeight
        : 1 - rules.cameraWeight;
    final confidence = other == null
        ? first.confidence
        : weight * first.confidence + (1 - weight) * other.confidence;
    final ReviewReason? reason;
    if (missing) {
      reason = ReviewReason.missingSource;
    } else if (readings.any((item) => item.outcome == Outcome.review)) {
      reason = ReviewReason.lostTracking;
    } else if (other != null && other.outcome != first.outcome) {
      reason = ReviewReason.disagreement;
    } else if (confidence < rules.minConfidence ||
        readings.any(
          (item) =>
              item.confidence < .55 ||
              item.outcome.isSuccess && (item.stableMs ?? 0) < rules.stableMs,
        )) {
      reason = ReviewReason.lowConfidence;
    } else {
      reason = null;
    }
    return (
      outcome: reason == null ? first.outcome : Outcome.review,
      evidence: MeasurementEvidence(
        rules: rules,
        readings: readings,
        reason: reason,
      ),
    );
  }
}

/// Only revised records from the current settings are eligible. One record
/// contributes once, outliers are discarded, and one update has bounded impact.
abstract final class RuleTuner {
  static const minimum = 12;

  static BottleProfile update(
    BottleProfile bottle,
    Iterable<FlipRecord> records,
    DateTime now,
  ) {
    if (!bottle.autoTune) return bottle;
    final current = bottle.rules;
    final last = bottle.changes.lastOrNull?.at;
    final samples =
        records.where((record) {
          final evidence = record.evidence;
          return record.bottleId == bottle.id &&
              evidence != null &&
              record.corrections.isNotEmpty &&
              record.outcome != Outcome.review &&
              (last == null || record.corrections.last.at.isAfter(last)) &&
              evidence.rules.toJson().entries.every(
                (item) => current.toJson()[item.key] == item.value,
              ) &&
              evidence.readings.every(
                (item) =>
                    item.isValid &&
                    item.confidence >= .45 &&
                    item.endMs - item.startMs >= 120 &&
                    item.endMs - item.startMs <= 5000,
              );
        }).toList()..sort(
          (a, b) => b.corrections.last.at.compareTo(a.corrections.last.at),
        );
    final recent = samples.take(36).toList();
    if (recent.length < minimum) return bottle;
    final falseSuccess = recent
        .where((r) => r.original.isSuccess && !r.outcome.isSuccess)
        .length;
    final missed = recent
        .where((r) => !r.original.isSuccess && r.outcome.isSuccess)
        .length;
    final direction = falseSuccess >= missed + 4
        ? 1
        : missed >= falseSuccess + 4
        ? -1
        : 0;
    if (direction == 0) return bottle;
    var cameraVotes = 0;
    var bleVotes = 0;
    for (final item in recent) {
      final evidence = item.evidence!;
      if (evidence.readings.length != 2) continue;
      final matching = evidence.readings.where(
        (reading) => reading.outcome == item.outcome,
      );
      if (matching.length != 1) continue;
      matching.single.source == MeasurementSource.camera
          ? cameraVotes++
          : bleVotes++;
    }
    final weightDirection = (cameraVotes - bleVotes).abs() >= 4
        ? (cameraVotes - bleVotes).sign
        : 0;
    final tuned = MeasurementRules(
      minConfidence: (current.minConfidence + direction * .015)
          .clamp(.60, .90)
          .toDouble(),
      stableMs: (current.stableMs + direction * 40).clamp(350, 1000),
      launchG: (current.launchG + direction * .05).clamp(1.5, 2.8).toDouble(),
      cameraWeight: (current.cameraWeight + weightDirection * .025)
          .clamp(.35, .65)
          .toDouble(),
    );
    return change(bottle, tuned, now, recent.length);
  }

  static BottleProfile change(
    BottleProfile bottle,
    MeasurementRules rules,
    DateTime now, [
    int samples = 0,
  ]) {
    final history = [
      ...bottle.changes,
      RuleChange(now, bottle.rules, rules, samples),
    ];
    return bottle.copyWith(
      rules: rules,
      changes: history.skip(math.max(0, history.length - 16)),
    );
  }
}
