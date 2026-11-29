import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStore implements FlipStore {
  FlipData data = FlipData();
  FlipData? previous;
  bool failNext = false;
  bool committedConflictNext = false;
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
    String? redactPlayerId,
  }) async {
    if (failNext) {
      failNext = false;
      throw StateError('Write failed');
    }
    final next = FlipData.decodeStored(value.encode());
    switch (kind) {
      case SnapshotWrite.save:
        break;
      case SnapshotWrite.restore:
        previous = data;
      case SnapshotWrite.undoRestore || SnapshotWrite.erase:
        previous = null;
    }
    if (redactPlayerId != null) {
      previous = previous?.withoutPlayer(redactPlayerId);
    }
    data = next;
    if (committedConflictNext) {
      committedConflictNext = false;
      throw SnapshotConflict(next);
    }
  }
}

FlipRecord legacyRecord() => FlipRecord(
  id: 'old',
  at: DateTime.utc(2026),
  sessionId: 'legacy',
  playerId: 'player',
  mode: CaptureMode.offline,
  original: Outcome.miss,
  engineVersion: 'demo-1',
  trace: SensorTrace(
    deviceId: 'DEMO-BF-01',
    isDemo: true,
    peakG: 7,
    airtimeMs: 600,
    rotations: 1,
    impactG: 7,
    restMs: 180,
    gravityZ: .17,
    frames: const [],
  ),
);

void main() {
  test('deleting a player anonymizes history and the undo copy', () async {
    final player = const Player('person', 'Synthetic Person', 0, 0);
    final opponent = const Player('other', 'Opponent', 1, 0);
    final start = DateTime.utc(2026);
    final old = FlipData(
      players: [player, opponent],
      sessions: [
        SessionLog(
          id: 'match',
          started: start,
          ended: start.add(const Duration(seconds: 5)),
          end: SessionEnd.completed,
          preference: CapturePreference.camera,
          plan: const SessionPlan(kind: SessionKind.versus),
          competitors: [
            Competitor('a', player.name, 0, playerId: player.id),
            Competitor('b', opponent.name, 1, playerId: opponent.id),
          ],
        ),
      ],
      records: [
        FlipRecord(
          id: 'flip',
          at: start,
          sessionId: 'match',
          playerId: player.id,
          competitorId: 'a',
          mode: CaptureMode.camera,
          original: Outcome.cap,
        ),
      ],
      journal: ActivityJournal(
        videos: [VideoCredit('video', start, player.id, false)],
      ),
    );
    final store = MemoryStore()..data = old;
    final controller = FlipController(store: store, data: old);
    addTearDown(controller.dispose);
    await controller.restore(
      old.copyWith(preferences: const Preferences(language: 'en')),
    );
    await controller.deletePlayer(player.id);
    void checkData(FlipData data) {
      final stored = data.sessions.single.competitors;
      expect(stored.first.anonymous, isTrue);
      expect(stored.first.id, 'a');
      expect(stored.last.name, opponent.name);
      expect(data.records.single.competitorId, 'a');
      expect(data.records.single.outcome, Outcome.cap);
      expect(data.records.single.playerId, isNull);
      expect(data.journal.videos.single.playerId, isNull);
      expect(data.encode(), isNot(contains(player.name)));
    }

    checkData(controller.data);
    await controller.undoRestore();
    checkData(controller.data);
  });

  late MemoryStore store;
  late FlipController controller;

  setUp(() {
    store = MemoryStore()
      ..data = FlipData(
        players: [const Player('player', 'Aki', 0, 0)],
        pending: [legacyRecord()],
      );
    controller = FlipController(store: store, data: store.data);
  });

  tearDown(() => controller.dispose());

  test(
    'publishes legacy pending records once and keeps original evidence on edit',
    () async {
      await controller.publishLegacyPending();
      await controller.publishLegacyPending();
      final saved = store.data.records.single;
      expect(store.data.pending, isEmpty);
      expect(saved.id, 'old');
      expect(saved.original, Outcome.miss);
      await controller.edit(saved.id, Outcome.cap, 'player');
      expect(store.data.records.single.outcome, Outcome.cap);
      expect(store.data.records.single.original, Outcome.miss);
      expect(store.data.records.single.trace!.toJson(), saved.trace!.toJson());
      await controller.deletePlayer('player');
      expect(store.data.records.single.playerId, isNull);
    },
  );

  test(
    'keeps data after a write failure and serializes later settings writes',
    () async {
      store.failNext = true;
      await expectLater(controller.publishLegacyPending(), throwsStateError);
      expect(controller.data.pending, hasLength(1));
      expect(controller.data.records, isEmpty);
      await Future.wait([
        controller.publishLegacyPending(),
        controller.setPreferences((p) => p.copyWith(language: 'en')),
        controller.setPreferences((p) => p.copyWith(dark: false)),
      ]);
      expect(controller.data.records, hasLength(1));
      expect(controller.preferences.language, 'en');
      expect(controller.preferences.dark, isFalse);
    },
  );

  test(
    'restore failure retains full data and undo preserves the old queue',
    () async {
      await controller.restore(FlipData());
      expect(controller.canUndoRestore, isTrue);
      store.failNext = true;
      await expectLater(controller.undoRestore(), throwsStateError);
      expect(controller.data.pending, isEmpty);
      expect(controller.canUndoRestore, isTrue);
      await controller.undoRestore();
      expect(controller.data.pending.single.id, 'old');
      expect(controller.canUndoRestore, isFalse);
      await controller.erase();
      expect(controller.data.pending, isEmpty);
      expect(controller.data.players, isEmpty);
      expect(controller.canUndoRestore, isFalse);
    },
  );

  test('legacy modes cannot start a new session', () async {
    for (final mode in [
      CaptureMode.manual,
      CaptureMode.automatic,
      CaptureMode.offline,
    ]) {
      await expectLater(controller.start(mode, null), throwsArgumentError);
    }
    expect(controller.hasCameraModel, isFalse);
    expect(controller.unavailable(CaptureMode.camera), isNotNull);
    expect(controller.session, isNull);
  });

  test(
    'catalog operations validate JAN and retain the name on historical records',
    () async {
      await controller.saveBottle(
        name: 'Water',
        barcode: '4901234567894',
        capacityMl: 500,
      );
      final bottle = controller.bottles.single;
      await expectLater(
        controller.saveBottle(name: 'Second', barcode: bottle.barcode),
        throwsArgumentError,
      );
      await expectLater(
        controller.saveBottle(name: 'Bad', barcode: '4901234567895'),
        throwsFormatException,
      );
      final record = FlipRecord(
        id: 'bottle',
        at: DateTime.utc(2026),
        sessionId: 'id',
        playerId: null,
        mode: CaptureMode.camera,
        original: Outcome.review,
        bottleId: bottle.id,
        bottleName: bottle.name,
      );
      await controller.restore(controller.data.copyWith(records: [record]));
      await controller.deleteBottle(bottle.id);
      expect(controller.bottles, isEmpty);
      expect(controller.data.records.single.bottleName, 'Water');
    },
  );
}
