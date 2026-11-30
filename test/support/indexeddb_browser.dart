import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/platform_web.dart' show openLocalDatabase;
import 'package:bottleflip/services/snapshot.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/video_web.dart';
import 'package:web/web.dart' as web;

Future<web.IDBDatabase> openLegacy([String? snapshot, int version = 1]) {
  final request = web.window.indexedDB.open('bottleflip', version);
  final done = Completer<web.IDBDatabase>();
  var created = false;
  request.onupgradeneeded = ((web.Event _) {
    if (snapshot == null) {
      request.transaction?.abort();
      return;
    }
    created = true;
    final db = request.result as web.IDBDatabase;
    db.createObjectStore('snapshots').put(snapshot.toJS, 'data'.toJS);
    if (version >= 3) {
      final store = db.createObjectStore('recordings');
      store.put('existing'.toJS, 'legacy-file'.toJS);
      final entry = VideoEntry(
        id: 'saved-video',
        created: DateTime.utc(2026),
        durationMs: 1000,
        mime: 'video/webm',
        size: 3,
      );
      final blob = web.Blob(<JSAny>['abc'.toJS].toJS);
      if (version == 6) {
        const parts = 'interrupted-old-schema';
        db
            .createObjectStore('recordingParts')
            .put(blob, [parts.toJS, 0.toJS].toJS);
        store.put(
          {
            'info': jsonEncode(entry.toJson()),
            'partsId': parts,
            'partCount': 1,
          }.jsify(),
          entry.id.toJS,
        );
      } else {
        store.put(
          {'info': jsonEncode(entry.toJson()), 'blob': blob}.jsify(),
          entry.id.toJS,
        );
      }
    }
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final database = request.result as web.IDBDatabase;
    if (snapshot != null && !created) {
      database.close();
      done.completeError(StateError('Test requires a fresh browser origin'));
    } else {
      done.complete(database);
    }
  }).toJS;
  request.onerror = ((web.Event _) {
    done.completeError(StateError(request.error!.name));
  }).toJS;
  return done.future.timeout(const Duration(seconds: 10));
}

void check(bool passed, String message) {
  if (!passed) throw StateError(message);
}

Future<void> _checkOldVideoStore() async {
  final db = await openLocalDatabase();
  final transaction = db.transaction('recordings'.toJS, 'readwrite');
  final store = transaction.objectStore('recordings');
  final query = store.get('legacy-file'.toJS);
  final done = Completer<void>();
  query.onsuccess = ((web.Event _) {
    if (!query.result.isA<JSString>() ||
        (query.result as JSString).toDart != 'existing') {
      transaction.abort();
    } else {
      store.delete('legacy-file'.toJS);
    }
  }).toJS;
  transaction.onabort = ((web.Event _) {
    done.completeError(
      StateError('Previously saved video was lost during migration'),
    );
  }).toJS;
  transaction.oncomplete = ((web.Event _) => done.complete()).toJS;
  await done.future.timeout(const Duration(seconds: 5));
}

Future<void> verifyIndexedDbUpgrade([int previousVersion = 1]) async {
  final previous = FlipData(players: [const Player('previous', '以前', 0, 0)])
      .encode();
  final active = FlipData(players: [const Player('current', '復元済み', 0, 0)])
      .encode();
  final size = active.length;
  final legacy = await openLegacy(
    'bottleflip-local-v2\n$size\n$active$previous',
    previousVersion,
  );
  try {
    final store = createLocalFlipStore();
    try {
      await store.load();
      throw StateError('Upgrade should wait for the open legacy connection');
    } on LocalStorageUpgradeBlocked {
      legacy.close();
    }
    check(
      (await store.load()).players.single.id == 'current',
      'Current snapshot was lost',
    );
    check(
      (await store.loadPrevious()).players.single.id == 'previous',
      'Undo snapshot was lost',
    );
    if (previousVersion >= 3) {
      await _checkOldVideoStore();
      final library = createVideoLibrary();
      final entry = (await library.inspect()).entries.single;
      check(
        entry.id == 'saved-video' && entry.size == 3,
        'Existing recording absent from the new index',
      );
      final media = await library.play(entry.id);
      check(
        media.url.startsWith('blob:'),
        'Existing recording did not survive upgrade',
      );
      try {
        final response = await web.window.fetch(media.url.toJS).toDart;
        check(
          (await response.text().toDart).toDart == 'abc',
          'Old recording payload changed after upgrade',
        );
      } finally {
        media.release();
      }
      await library.delete(entry.id, expectedRevision: entry.storageRevision);
    }
    for (final legacyVersion in [1, 2, 3, 4, 5, 6]) {
      try {
        final reopened = await openLegacy(null, legacyVersion);
        reopened.close();
        throw StateError('Legacy version unexpectedly reopened');
      } on StateError catch (error) {
        check(
          error.message == 'VersionError',
          'Legacy connection was not rejected by the schema version',
        );
      }
    }
    var refused = false;
    try {
      legacy.transaction('snapshots'.toJS, 'readwrite');
    } catch (_) {
      refused = true;
    }
    check(refused, 'Closed legacy connection allowed writes');
    await store.save(
      await store.loadPrevious(),
      kind: SnapshotWrite.undoRestore,
    );
    check(
      (await createLocalFlipStore().load()).players.single.id == 'previous',
      'Undo failed after migration',
    );
    final rival = createLocalFlipStore();
    await rival.load();
    final upgraded = FlipData(
      bottles: [BottleProfile(id: 'bottle', name: 'Water')],
    );
    await store.save(upgraded, kind: SnapshotWrite.restore);
    try {
      await rival.save(FlipData());
      throw StateError('Concurrent tab overwrote a newer snapshot');
    } on SnapshotConflict catch (conflict) {
      check(
        conflict.latest.bottles.single.name == 'Water',
        'Stale tab lost data',
      );
    }
    final reopened = createLocalFlipStore();
    check(
      (await reopened.load()).archiveVersion == 2,
      'New data did not persist',
    );
    check(
      (await reopened.loadPrevious()).players.single.id == 'previous',
      'Undo copy lost',
    );
    await reopened.save(
      await reopened.loadPrevious(),
      kind: SnapshotWrite.undoRestore,
    );
    check((await store.load()).archiveVersion == 1, 'Undo did not restore v1');
  } finally {
    legacy.close();
  }
}
