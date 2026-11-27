import 'dart:async';
import 'dart:js_interop';

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/snapshot.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:web/web.dart' as web;

Future<web.IDBDatabase> openLegacy([String? snapshot]) {
  final request = web.window.indexedDB.open('bottleflip', 1);
  final done = Completer<web.IDBDatabase>();
  var created = false;
  request.onupgradeneeded = ((web.Event _) {
    if (snapshot == null) {
      request.transaction?.abort();
      return;
    }
    created = true;
    (request.result as web.IDBDatabase)
        .createObjectStore('snapshots')
        .put(snapshot.toJS, 'data'.toJS);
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

Future<void> verifyIndexedDbUpgrade() async {
  final previous = FlipData(players: [const Player('previous', '以前', 0, 0)])
      .encode();
  final active = FlipData(players: [const Player('current', '復元済み', 0, 0)])
      .encode();
  final size = active.length;
  final legacy = await openLegacy(
    'bottleflip-local-v2\n$size\n$active$previous',
  );
  try {
    final store = LocalFlipStore();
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
      store.loadPrevious().players.single.id == 'previous',
      'Undo snapshot was lost',
    );
    try {
      final reopened = await openLegacy();
      reopened.close();
      throw StateError('Legacy version unexpectedly reopened');
    } on StateError catch (error) {
      check(
        error.message == 'VersionError',
        'Legacy connection was not rejected by the schema version',
      );
    }
    var refused = false;
    try {
      legacy.transaction('snapshots'.toJS, 'readwrite');
    } catch (_) {
      refused = true;
    }
    check(refused, 'Closed legacy connection allowed writes');
    await store.save(store.loadPrevious(), kind: SnapshotWrite.undoRestore);
    check(
      (await LocalFlipStore().load()).players.single.id == 'previous',
      'Undo failed after migration',
    );
  } finally {
    legacy.close();
  }
}
