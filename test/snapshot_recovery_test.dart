import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/snapshot.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:flutter_test/flutter_test.dart';

class _Disk {
  Object? raw;
  bool marker = false;
  bool failWrite = false;

  LocalFlipStore connect() => LocalFlipStore(
    read: () async => SnapshotRead(
      raw is String ? raw as String : null,
      raw,
      previouslyStored: marker,
    ),
    persist: (next, expected) async {
      if (failWrite) throw StateError('Disk write failed');
      if (raw != expected) return false;
      raw = next;
      marker = true;
      return true;
    },
  );
}

FlipData player(String name) => FlipData(players: [Player('one', name, 0, 0)]);

void main() {
  test('legacy snapshots, restore, edits and undo survive reopening', () async {
    final disk = _Disk()..raw = player('緒方🍶').encode(pretty: true);
    final store = disk.connect();
    expect((await store.load()).players.single.name, '緒方🍶');
    expect(store.hasPrevious, isFalse);
    await store.save(player('Imported'), kind: SnapshotWrite.restore);
    await store.save(player('Edited'));

    final reopened = disk.connect();
    expect((await reopened.load()).players.single.name, 'Edited');
    expect(reopened.hasPrevious, isTrue);
    await reopened.save(
      reopened.loadPrevious(),
      kind: SnapshotWrite.undoRestore,
    );
    expect((await disk.connect().load()).players.single.name, '緒方🍶');
    expect(reopened.hasPrevious, isFalse);
  });

  test(
    'failed restores preserve both generations and erase clears both',
    () async {
      final disk = _Disk()..raw = player('First').encode();
      final store = disk.connect();
      await store.load();
      await store.save(player('Second'), kind: SnapshotWrite.restore);
      disk.failWrite = true;
      await expectLater(
        store.save(player('Third'), kind: SnapshotWrite.restore),
        throwsStateError,
      );
      expect((await store.load()).players.single.name, 'Second');
      expect(store.loadPrevious().players.single.name, 'First');

      disk.failWrite = false;
      await store.save(FlipData(), kind: SnapshotWrite.erase);
      expect((await store.load()).players, isEmpty);
      expect(store.hasPrevious, isFalse);
    },
  );

  test(
    'corrupt platform values are replaceable only with the observed revision',
    () async {
      final disk = _Disk()..raw = Object();
      final store = disk.connect();
      await expectLater(store.load(), throwsA(isA<LocalSnapshotUnavailable>()));
      await expectLater(
        store.save(player('Unsafe')),
        throwsA(isA<LocalSnapshotUnavailable>()),
      );
      disk.raw = player('Another tab').encode();
      await expectLater(
        store.save(player('Recovery'), kind: SnapshotWrite.restore),
        throwsA(isA<SnapshotConflict>()),
      );
      await store.save(player('Recovery'), kind: SnapshotWrite.restore);
      expect(store.loadPrevious().players.single.name, 'Another tab');

      disk.raw = Object();
      await expectLater(store.load(), throwsA(isA<LocalSnapshotUnavailable>()));
      await store.save(player('Recovery'), kind: SnapshotWrite.restore);
      expect((await store.load()).players.single.name, 'Recovery');
    },
  );

  test('evicted data is not silently replaced with an empty session', () async {
    final disk = _Disk();
    final store = disk.connect();
    await store.load();
    await store.save(player('Stored'));
    disk.raw = null;
    await expectLater(
      store.save(player('New')),
      throwsA(
        isA<LocalSnapshotUnavailable>().having(
          (e) => e.missing,
          'missing',
          true,
        ),
      ),
    );
    expect(disk.raw, isNull);
    final reopened = disk.connect();
    await expectLater(
      reopened.load(),
      throwsA(isA<LocalSnapshotUnavailable>()),
    );
    await reopened.save(player('Recovery'), kind: SnapshotWrite.restore);
    expect((await reopened.load()).players.single.name, 'Recovery');
  });
}
