import 'dart:math';

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/services/sensor.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStore implements FlipStore {
  FlipData data = FlipData();
  FlipData? previous;
  bool failNext = false;

  @override
  Future<FlipData> load() async => data;

  @override
  bool get hasPrevious => previous != null;

  @override
  FlipData loadPrevious() => previous!;

  @override
  Future<void> save(
    FlipData value, {
    SnapshotWrite kind = SnapshotWrite.save,
  }) async {
    if (failNext) {
      failNext = false;
      throw StateError('Write failed');
    }
    final next = FlipData.decode(value.encode());
    switch (kind) {
      case SnapshotWrite.save:
        break;
      case SnapshotWrite.restore:
        previous = data;
      case SnapshotWrite.undoRestore || SnapshotWrite.erase:
        previous = null;
    }
    data = next;
  }
}

SensorTrace trace({
  double peak = 8,
  double rotations = 1,
  double impact = 7,
  int rest = 700,
  double gravity = 0.98,
  bool demo = true,
}) => SensorTrace(
  deviceId: 'demo',
  isDemo: demo,
  peakG: peak,
  airtimeMs: 520,
  rotations: rotations,
  impactG: impact,
  restMs: rest,
  gravityZ: gravity,
  frames: const [],
);

void main() {
  test('synthetic engine separates all four outcomes', () {
    const engine = DemoJudgment();
    expect(engine.judge(trace()), Outcome.upright);
    expect(engine.judge(trace(gravity: -0.97)), Outcome.cap);
    expect(engine.judge(trace(gravity: 0.25)), Outcome.miss);
    expect(engine.judge(trace(rest: 120)), Outcome.miss);
    expect(engine.judge(trace(impact: 1.8)), Outcome.miss);
    expect(engine.judge(trace(rotations: 0.5)), Outcome.excluded);
    expect(() => engine.judge(trace(demo: false)), throwsArgumentError);
  });

  late MemoryStore store;
  late FlipController controller;

  setUp(() {
    store = MemoryStore();
    controller = FlipController(
      store: store,
      data: store.data,
      sensor: DemoSensor(random: Random(3)),
      engine: const DemoJudgment(),
    );
  });

  tearDown(() => controller.dispose());

  test(
    'persists a demo queue, syncs once, and retains traces after correction',
    () async {
      await controller.savePlayer(null, 'Aki', 2, 4);
      final player = controller.players.single;
      await controller.start(CaptureMode.offline, null);
      await controller.simulate();
      final session = (await controller.finish())!;
      expect(store.data.records, isEmpty);
      expect(store.data.pending.length, 1);
      await controller.assignSession(session.id, player.id);
      expect(store.data.pending.single.playerId, player.id);
      final queued = store.data.pending.single;
      final queuedResult = queued.original == Outcome.cap
          ? Outcome.upright
          : Outcome.cap;
      await controller.edit(queued.id, queuedResult, player.id);
      expect(store.data.pending.single.outcome, queuedResult);

      await controller.connect();
      await controller.sync();
      expect(store.data.pending, isEmpty);
      final original = store.data.records.single;
      expect(original.mode, CaptureMode.offline);
      expect(original.trace!.isDemo, isTrue);
      expect(original.trace!.frames.length, 18);
      expect(original.engineVersion, 'demo-1');
      expect(original.outcome, queuedResult);
      final result = queuedResult == Outcome.cap ? Outcome.miss : Outcome.cap;
      await controller.edit(original.id, result, player.id);
      final corrected = store.data.records.single;
      expect(corrected.original, original.original);
      expect(corrected.outcome, result);
      expect(corrected.corrections.map((item) => item.outcome), [
        queuedResult,
        result,
      ]);
      expect(corrected.trace!.toJson(), original.trace!.toJson());
      await controller.deletePlayer(player.id);
      expect(store.data.records.single.playerId, isNull);
    },
  );

  test(
    'automatic demo capture is persisted with its original judgment',
    () async {
      await controller.start(CaptureMode.automatic, null);
      expect(controller.status.connected, isTrue);
      expect(controller.preferences.demoEnabled, isTrue);
      await controller.simulate();
      final capture = store.data.records.single;
      expect(capture.mode, CaptureMode.automatic);
      expect(capture.original, const DemoJudgment().judge(capture.trace!));
      expect(capture.corrections, isEmpty);
      expect(store.data.pending, isEmpty);
    },
  );

  test(
    'failed saves keep state consistent and the next write can succeed',
    () async {
      await controller.start(CaptureMode.automatic, null);
      store.failNext = true;
      await expectLater(controller.simulate(), throwsStateError);
      expect(controller.data.records, isEmpty);

      final captures = <FlipRecord>[];
      await Future.wait([
        controller.simulate(onCaptured: captures.add),
        controller.simulate(onCaptured: captures.add),
        controller.setPreferences((p) => p.copyWith(language: 'en')),
        controller.setPreferences((p) => p.copyWith(dark: false)),
      ]);
      expect(store.data.records.map((r) => r.id), captures.map((r) => r.id));
      expect(store.data.preferences.language, 'en');
      expect(store.data.preferences.dark, isFalse);
    },
  );

  test('backup imports reject unknown versions and deduplicate IDs', () async {
    await controller.start(CaptureMode.automatic, null);
    await controller.simulate();
    final record = store.data.records.single;
    final duplicate = store.data.copyWith(
      records: [record, record],
      pending: [record],
    );
    final imported = FlipData.decode(duplicate.encode(pretty: true));
    expect(imported.records.single.id, record.id);
    expect(imported.pending, isEmpty);
    expect(
      () => FlipData.decode(
        duplicate.encode().replaceFirst('"version":1', '"version":2'),
      ),
      throwsFormatException,
    );
  });

  test(
    'erasing data resets players, offline records and preferences',
    () async {
      await controller.savePlayer(null, 'Aki', 0, 0);
      await controller.setPreferences(
        (p) => p.copyWith(language: 'en', dark: false),
      );
      await controller.start(CaptureMode.offline, controller.players.single.id);
      await controller.simulate();
      expect(store.data.pending.length, 1);
      await controller.erase();
      expect(store.data.players, isEmpty);
      expect(store.data.records, isEmpty);
      expect(store.data.pending, isEmpty);
      expect(store.data.preferences.toJson(), const Preferences().toJson());
      expect(controller.session, isNull);
    },
  );

  test('empty and per-flip automatic syncs do not queue notices', () async {
    final notices = <Notice?>[];
    final listener = controller.events.listen(
      (event) => notices.add(event.notice),
    );
    addTearDown(listener.cancel);

    await controller.start(CaptureMode.offline, null);
    await controller.simulate();
    await controller.connect();
    expect(await controller.sync(), 0);
    expect(await controller.sync(), 0);

    await controller.simulate();
    await controller.simulate();
    expect(store.data.records, hasLength(3));
    expect(store.data.pending, isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(notices.where((notice) => notice == Notice.synced), hasLength(1));
  });

  test('legacy manual records can be restored and new manual sessions are rejected', () async {
    final old = FlipRecord(
      id: 'old',
      at: DateTime(2026),
      sessionId: 'legacy',
      playerId: null,
      mode: CaptureMode.manual,
      original: Outcome.upright,
    );
    final backup = FlipData.decode(FlipData(records: [old]).encode());
    await controller.restore(backup);
    expect(controller.record(old.id)?.original, Outcome.upright);
    await expectLater(
      controller.start(CaptureMode.manual, null),
      throwsArgumentError,
    );
  });

  test(
    'a failed undo keeps current data and a successful undo ends the session',
    () async {
      await controller.savePlayer(null, 'Before', 0, 0);
      await controller.restore(FlipData());
      expect(controller.canUndoRestore, isTrue);
      await controller.start(CaptureMode.offline, null);
      store.failNext = true;
      await expectLater(controller.undoRestore(), throwsStateError);
      expect(controller.session, isNotNull);
      expect(controller.players, isEmpty);
      expect(controller.canUndoRestore, isTrue);
      await controller.undoRestore();
      expect(controller.session, isNull);
      expect(controller.players.single.name, 'Before');
      expect(controller.canUndoRestore, isFalse);
    },
  );
}
