import 'dart:convert';
import 'dart:math';

import 'package:bottleflip/domain/backup_limits.dart';
import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/snapshot.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:flutter_test/flutter_test.dart';

FlipRecord record(
  String id, {
  String session = 'session',
  String? engine,
  String? player,
  SensorTrace? trace,
  List<Correction> corrections = const [],
}) => FlipRecord(
  id: id,
  at: DateTime.utc(2026),
  sessionId: session,
  playerId: player,
  mode: CaptureMode.manual,
  original: Outcome.upright,
  engineVersion: engine,
  trace: trace,
  corrections: corrections,
);

void main() {
  test(
    'preserves v1 JSON with UTF-8 characters divided across chunks',
    () async {
      final expected = FlipData(
        players: [const Player('player', '練習🍶', 0, 0)],
        records: [
          record('a', session: 'brackets [ ] { } " :', player: 'player'),
        ],
        pending: [record('b', player: 'player')],
        preferences: const Preferences(language: 'en'),
      );
      final bytes = utf8.encode(expected.encode(pretty: true));
      final restored = await BackupStream.read(
        Stream.fromIterable([
          for (var i = 0; i < bytes.length; i += 3)
            bytes.sublist(i, min(i + 3, bytes.length)),
        ]),
      );
      expect(restored.encode(), expected.encode());
      final exported = await utf8.decodeStream(BackupStream.write(restored));
      expect(FlipData.decode(exported).encode(), expected.encode());
    },
  );

  test('round-trips more than 32 MiB and 20,000 records', () async {
    final text = '練' * 256;
    final before = FlipData(
      records: List.generate(
        BackupLimits.maxRecords,
        (i) => record('$i', session: text, engine: text),
      ),
      pending: [record('pending', session: text, engine: text)],
    );
    var size = 0;
    final restored = await BackupStream.read(
      BackupStream.write(before).map((chunk) {
        size += chunk.length;
        return chunk;
      }),
    );
    expect(size, greaterThan(BackupLimits.maxBytes));
    expect(
      restored.records.map((record) => record.id),
      before.records.map((record) => record.id),
    );
    expect(restored.records.last.engineVersion, text);
    expect(restored.pending.single.id, 'pending');
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('preserves long series, players and undo after reopening', () async {
    final trace = SensorTrace(
      deviceId: 'demo',
      isDemo: true,
      peakG: 2,
      airtimeMs: 450,
      rotations: 1,
      impactG: 2,
      restMs: 350,
      gravityZ: 1,
      frames: List.generate(
        BackupLimits.maxFramesPerRecord + 1,
        (i) => SensorFrame(i, 0, 0, 1, 0, 0, 0),
      ),
    );
    final corrections = List.generate(
      BackupLimits.maxCorrectionsPerRecord + 1,
      (i) => Correction(
        i.isEven ? Outcome.cap : Outcome.upright,
        DateTime.utc(2026, 1, 2),
      ),
    );
    final before = FlipData(
      players: List.generate(
        BackupLimits.maxPlayers + 1,
        (i) => Player('$i', 'Player $i', 0, 0),
      ),
      records: [
        record(
          'restored',
          player: '100',
          trace: trace,
          corrections: corrections,
        ),
      ],
    );
    final original = FlipData(records: [record('original')]);
    var snapshot = original.encode();
    LocalFlipStore connect() => LocalFlipStore(
      read: () async => SnapshotRead(snapshot, snapshot),
      persist: (next, expected) async {
        if (snapshot != expected) return false;
        snapshot = next;
        return true;
      },
    );
    final store = connect();
    await store.load();
    final restored = await BackupStream.read(BackupStream.write(before));
    expect(restored.encode(), before.encode());
    await store.save(restored, kind: SnapshotWrite.restore);
    final reopened = connect();
    expect((await reopened.load()).records.single.id, 'restored');
    expect(reopened.hasPrevious, isTrue);
    await reopened.save(
      reopened.loadPrevious(),
      kind: SnapshotWrite.undoRestore,
    );
    expect(snapshot, original.encode());
  });

  test(
    'rejects truncated, duplicate, oversize and deeply nested input',
    () async {
      final text = FlipData().encode();
      Future<FlipData> read(String source) =>
          BackupStream.read(Stream.value(utf8.encode(source)));
      await expectLater(
        read(text.substring(0, text.length - 1)),
        throwsFormatException,
      );
      await expectLater(
        read(text.replaceFirst('"version":1', '"version":1,"version":1')),
        throwsFormatException,
      );
      final deep = '${'[' * 16}["a"]${']' * 16}';
      await expectLater(
        read(text.replaceFirst('"version":1', '"other":$deep,"version":1')),
        throwsFormatException,
      );
      final oversized = 'x' * (1024 * 1024);
      await expectLater(
        read(
          text.replaceFirst('"version":1', '"other":"$oversized","version":1'),
        ),
        throwsFormatException,
      );
      await expectLater(read('$text{}'), throwsFormatException);
    },
  );
}
