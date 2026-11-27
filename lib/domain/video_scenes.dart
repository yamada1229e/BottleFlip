import 'dart:math' as math;

import 'models.dart';

typedef VideoScene = ({int startMs, int endMs, Outcome outcome});

/// Timed views of the original recording. They never copy video bytes.
List<VideoScene> videoScenes(
  Iterable<FlipRecord> records,
  DateTime created,
  int durationMs,
) =>
    [for (final record in records) ?_scene(record, created, durationMs)]
      ..sort((a, b) => a.startMs.compareTo(b.startMs));

VideoScene? _scene(FlipRecord record, DateTime created, int durationMs) {
  final readings = record.evidence?.readings;
  if (!record.outcome.isSuccess || readings == null || readings.isEmpty) {
    return null;
  }
  final offset = record.at.difference(created).inMilliseconds;
  if (offset < 0 || offset >= durationMs) return null;
  final start = readings.map((item) => item.startMs).reduce(math.min);
  final end = readings.map((item) => item.endMs).reduce(math.max);
  return (
    startMs: math.max(0, offset - 350),
    endMs: math.min(durationMs, offset + end - start + 400),
    outcome: record.outcome,
  );
}
