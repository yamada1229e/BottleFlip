import 'dart:io';

import 'package:bottleflip/domain/backup_limits.dart';
import 'package:bottleflip/domain/models.dart';

Future<void> main() async {
  final baseline = ProcessInfo.currentRss;
  final field = '練' * 256;
  final fixture = FlipData(
    records: List.generate(
      BackupLimits.maxRecords + 1,
      (index) => FlipRecord(
        id: 'sample-$index',
        at: DateTime.utc(2026),
        sessionId: field,
        playerId: null,
        mode: CaptureMode.automatic,
        original: Outcome.upright,
        engineVersion: field,
      ),
    ),
  );
  final watch = Stopwatch()..start();
  var bytes = 0;
  final restored = await BackupStream.read(
    BackupStream.write(fixture).map((chunk) {
      bytes += chunk.length;
      return chunk;
    }),
  );
  if (restored.records.length != fixture.records.length ||
      bytes <= BackupLimits.maxBytes ||
      restored.records.last.id != fixture.records.last.id) {
    throw StateError('Large backup round trip failed');
  }
  int mib(int value) => (value / (1024 * 1024)).round();
  stdout.writeln(
    'rows=${restored.records.length} bytes=$bytes elapsedMs=${watch.elapsedMilliseconds} '
    'DartVM_startMiB=${mib(baseline)} peakMiB=${mib(ProcessInfo.maxRss)} '
    'endMiB=${mib(ProcessInfo.currentRss)}',
  );
}
