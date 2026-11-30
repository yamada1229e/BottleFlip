import 'dart:convert';
import 'dart:js_interop';

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/backup_input.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/platform_web.dart';
import 'package:bottleflip/services/storage.dart';
import 'package:bottleflip/services/video_web.dart';
import 'package:web/web.dart' as web;

import 'indexeddb_browser.dart' show check;

@JS()
external void snapshotFailureAfter(int successfulChunks);
@JS()
external void configureTestBackupPicker(String scenario);
@JS()
external int get writtenTestBackupBytes;

Future<void> verifySegmentedRestore({required bool large}) async {
  final store = createLocalFlipStore();
  final current = (await store.load()).copyWith(
    players: [const Player('current', 'Current user', 0, 0)],
  );
  await store.save(current);
  final text = '練' * 256;
  final start = DateTime.utc(2026);
  final source = FlipData(
    records: List.generate(
      large ? 20001 : 260,
      (index) => FlipRecord(
        id: 'backup-$index',
        at: start,
        sessionId: text,
        playerId: null,
        mode: CaptureMode.manual,
        original: Outcome.cap,
        engineVersion: text,
      ),
    ),
  );
  var inputBytes = 0;
  final restored = await BackupStream.read(
    BackupStream.write(source).map((chunk) {
      inputBytes += chunk.length;
      return chunk;
    }),
  );
  if (large) check(inputBytes > 34 * 1000 * 1000, 'Missing large fixture');

  snapshotFailureAfter(2);
  var rejected = false;
  try {
    await store.save(restored, kind: SnapshotWrite.restore);
  } catch (_) {
    rejected = true;
  } finally {
    snapshotFailureAfter(-1);
  }
  check(rejected, 'Expected injected quota failure');
  final recovered = createLocalFlipStore();
  check(
    (await recovered.load()).players.single.id == 'current',
    'Restore failure changed current data',
  );
  check(!recovered.hasPrevious, 'Restore failure changed previous data');
  await store.save(restored, kind: SnapshotWrite.restore);
  final opened = createLocalFlipStore();
  final result = await opened.load();
  check(
    result.records.length == source.records.length,
    'Missing records after restore',
  );
  check(
    result.records.last.engineVersion == text,
    'The final chunk was not restored',
  );
  final previous = await opened.loadPrevious();
  check(previous.players.single.id == 'current', 'Missing restore copy');
  await opened.save(previous, kind: SnapshotWrite.undoRestore);
  check(
    (await createLocalFlipStore().load()).players.single.id == 'current',
    'Undo failed',
  );
}

Future<void> verifyMediaRepair() async {
  final library = createVideoLibrary();
  final entry = VideoEntry(
    id: 'good-fixture',
    created: DateTime.utc(2026),
    durationMs: 40,
    mime: 'video/webm',
    size: 3,
  );
  final clip = web.Blob(
    <JSAny>['abc'.toJS].toJS,
    web.BlobPropertyBag(type: 'video/webm'),
  );
  await storeRecording(entry, clip);

  await runLocalTransaction<void>(['recordings', 'recordingDrafts'], true, (
    tx,
    done,
  ) {
    final store = tx.objectStore('recordings');
    store.put({'info': '{', 'blob': clip}.jsify(), 'broken-fixture'.toJS);
    store.put({'blob': clip}.jsify(), 'missing-index-fixture'.toJS);
    tx
        .objectStore('recordingDrafts')
        .put('{'.toJS, 'interrupted-broken-fixture'.toJS);
    done(null);
  });
  final catalog = await library.inspect();
  check(
    catalog.entries.single.id == entry.id,
    'A damaged row hid the healthy recording',
  );
  final problemIds = catalog.problems.map((p) => p.id).toSet();
  check(
    problemIds.containsAll([
      'broken-fixture',
      'missing-index-fixture',
      'interrupted-broken-fixture',
    ]),
    'Damaged keys were not identified',
  );
  final media = await library.play(entry.id);
  try {
    check(media.url.startsWith('blob:'), 'Healthy recording is unplayable');
    await library.download(entry.id);
    await library.downloadRecovery(
      catalog.problems.firstWhere((p) => p.id == 'broken-fixture'),
    );
  } finally {
    media.release();
  }

  final store = createLocalFlipStore();
  final original = await store.load();
  final stale = createLocalFlipStore();
  final outdated = await stale.load();
  await runLocalTransaction<void>(['videoChanges'], true, (tx, done) {
    tx.objectStore('videoChanges').put('{'.toJS, 'damaged-credit'.toJS);
    done(null);
  });
  check(
    (await library.pendingChanges()).damaged == 1,
    'Damaged receipt hidden',
  );
  Future<FlipData> reconcile(FlipStore target, FlipData current) async {
    final pending = await library.pendingChanges();
    final next = applyVideoCredits(current, pending.changes);
    if (pending.changes.isNotEmpty) {
      await (target as VideoCreditStore).saveVideoCredits(
        next,
        pending.changes,
        changed: !identical(next, current),
      );
    }
    return next;
  }

  snapshotFailureAfter(0);
  var failed = false;
  try {
    await reconcile(store, original);
  } catch (_) {
    failed = true;
  } finally {
    snapshotFailureAfter(-1);
  }
  check(failed, 'Missing injected archive write failure');
  check(
    (await library.pendingChanges()).changes.isNotEmpty,
    'Failed index update discarded the receipt',
  );

  final reopened = createLocalFlipStore();
  final reconciled = await reconcile(reopened, await reopened.load());
  check(
    reconciled.journal.videos.where((row) => row.id == entry.id).length == 1,
    'Reopening did not finish the receipt exactly once',
  );
  check(
    (await library.pendingChanges()).changes.isEmpty,
    'Committed receipt was not cleared',
  );
  await library.delete(
    entry.id,
    expectedRevision: catalog.entries.single.storageRevision,
  );
  check(
    (await library.inspect()).entries.isEmpty,
    'Media deletion did not commit',
  );
  var staleRejected = false;
  try {
    await reconcile(stale, outdated);
  } on SnapshotConflict {
    staleRejected = true;
  }
  check(staleRejected, 'Old no-op consumed a deletion for a newer snapshot');
  check(
    (await library.pendingChanges()).changes.single.id == entry.id,
    'A stale writer deleted the receipt',
  );
  final consumed = await library.pendingChanges();
  final deleted = await reconcile(reopened, reconciled);
  var oldReceiptRejected = false;
  try {
    await (reopened as VideoCreditStore).saveVideoCredits(
      deleted,
      consumed.changes,
      changed: false,
    );
  } on VideoChangesConflict {
    oldReceiptRejected = true;
  }
  check(oldReceiptRejected, 'A completed receipt could be reapplied');
  check(
    (await library.pendingChanges()).damaged == 1,
    'Normal reconciliation changed a damaged receipt',
  );
  check(
    deleted.journal.videos.every((row) => row.id != entry.id),
    'Deleted credit remained',
  );
}

Future<void> verifyBackupExport() async {
  final bytes = utf8.encode('{"format":"bottleflip"}');
  configureTestBackupPicker('cancel');
  check(
    await saveBackupFile(Stream.value(bytes), 'test.json') ==
        BackupSaveResult.cancelled,
    'Picker cancellation was reported as saved',
  );
  configureTestBackupPicker('write');
  check(
    await saveBackupFile(Stream.value(bytes), 'test.json') ==
            BackupSaveResult.saved &&
        writtenTestBackupBytes == bytes.length,
    'File stream did not finish successfully',
  );
  configureTestBackupPicker('download');
  check(
    await saveBackupFile(Stream.value(bytes), 'test.json') ==
        BackupSaveResult.downloadStarted,
    'Browser download was reported as a confirmed copy',
  );
}
