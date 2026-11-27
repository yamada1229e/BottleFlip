import 'dart:convert';
import 'dart:math';

import 'package:bottleflip/domain/backup_limits.dart';
import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/sensor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('valid v1 backups include corrections and measured demo data', () {
    final sensor = DemoSensor(random: Random(41));
    addTearDown(sensor.dispose);
    final record = demoRecord(sensor);
    final corrected = record.correct(
      record.original == Outcome.miss ? Outcome.cap : Outcome.miss,
      record.at,
    );
    final backup = FlipData(pending: [corrected]).encode(pretty: true);
    final imported = FlipData.decode(backup).pending.single;
    expect(imported.toJson(), corrected.toJson());
  });

  test('preflight checks UTF-8 byte count and nesting outside strings', () {
    expect(
      () => BackupLimits.checkBytes(BackupLimits.maxBytes),
      returnsNormally,
    );
    expect(
      () => BackupLimits.checkBytes(BackupLimits.maxBytes + 1),
      throwsA(isA<BackupLimitException>()),
    );
    final tooDeep = '[' * (BackupLimits.maxDepth + 1);
    expect(
      () => FlipData.decode(tooDeep),
      throwsA(isA<BackupLimitException>()),
    );
      final bracketsInString = jsonEncode({'label': '"\\$tooDeep🍶'});
    expect(
      () => BackupLimits.inspect(bracketsInString, importing: true),
      returnsNormally,
    );
    final overLimit = '🍶' * (BackupLimits.maxBytes ~/ 4 + 1);
    expect(
      () => BackupLimits.inspect(overLimit, importing: true),
      throwsA(isA<BackupLimitException>()),
    );
  });

  test('duplicate rows still consume the combined import limits', () {
    final source = jsonDecode(FlipData().encode()) as Json;
    final record = FlipRecord(
      id: 'old',
      at: DateTime.utc(2026),
      sessionId: 'legacy',
      playerId: null,
      mode: CaptureMode.manual,
      original: Outcome.upright,
    ).toJson();
    source['records'] = List.filled(BackupLimits.maxRecords, record);
    source['pending'] = [record];
    expect(
      () => FlipData.decode(jsonEncode(source)),
      throwsA(isA<BackupLimitException>()),
    );
  });

  test(
    'validates frame limits, order, physical ranges, and demo decisions',
    () {
      final sensor = DemoSensor(random: Random(41));
      addTearDown(sensor.dispose);
      final record = demoRecord(sensor);
      final source = jsonDecode(FlipData(records: [record]).encode()) as Json;
      final entry = (source['records'] as List).single as Json;
      final data = entry['trace'] as Json;
      final frames = data['frames'] as List;

      data['frames'] = List.filled(
        BackupLimits.maxFramesPerRecord + 1,
        frames.first,
      );
      expect(
        () => FlipData.decode(jsonEncode(source)),
        throwsA(isA<BackupLimitException>()),
      );
      data['frames'] = [...frames.reversed];
      expect(() => FlipData.decode(jsonEncode(source)), throwsFormatException);
      data['frames'] = frames;
      data['impactG'] = (data['peakG'] as num) + 1;
      expect(() => FlipData.decode(jsonEncode(source)), throwsFormatException);
      data['impactG'] = record.trace!.impactG;
      entry['original'] =
          (record.original == Outcome.cap ? Outcome.miss : Outcome.cap).name;
      expect(() => FlipData.decode(jsonEncode(source)), throwsFormatException);
      // A v0.1.0 local snapshot is readable even if it crossed the new
      // import trust boundary before the validation rules were introduced.
      expect(FlipData.decodeStored(jsonEncode(source)).records, hasLength(1));
      entry['original'] = record.original.name;
      entry['at'] = '2026-02-30T00:00:00Z';
      expect(() => FlipData.decode(jsonEncode(source)), throwsFormatException);
    },
  );
}

FlipRecord demoRecord(DemoSensor sensor) {
  final capture = sensor.simulate(
    'test',
    DateTime.utc(2026, 1, 1),
    offline: true,
  );
  return FlipRecord(
    id: capture.id,
    at: capture.at,
    sessionId: 'session',
    playerId: null,
    mode: CaptureMode.offline,
    original: const DemoJudgment().judge(capture.trace),
    engineVersion: const DemoJudgment().version,
    trace: capture.trace,
  );
}
