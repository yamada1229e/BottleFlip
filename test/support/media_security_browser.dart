import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/platform_web.dart' show runLocalTransaction;
import 'package:bottleflip/services/video_web.dart';
import 'package:web/web.dart' as web;

import 'indexeddb_browser.dart' show check;
import 'recording_draft_browser.dart' show ageDraft;

const _peerApi = 'bottleflipMediaPeer';

web.Blob _part(String text) =>
    web.Blob(<JSAny>[text.toJS].toJS, web.BlobPropertyBag(type: 'video/webm'));

VideoEntry _entry(String id, int size) => VideoEntry(
  id: id,
  created: DateTime.utc(2026),
  durationMs: 1000,
  mime: 'video/webm',
  size: size,
);

// This callback runs in another window with an independent Dart/IDB connection.
void installMediaPeer() {
  RecordingDraft? draft;
  Future<JSAny?> run(String command, String id) async {
    switch (command) {
      case 'prepare':
        draft = RecordingDraft(
          _entry(id, 0),
          (issue) => throw StateError('Unexpected storage pressure: $issue'),
        );
        draft!.append(_part('first'), 1000);
        await draft!.size();
        await ageDraft(id);
      case 'append':
        draft!.append(_part('next'), 2000);
        await draft!.size();
        await ageDraft(draft!.id);
      case 'publish':
        try {
          await draft!.save(_entry(id, await draft!.size()));
          return true.toJS;
        } on CaptureException {
          return false.toJS;
        }
    }
    return true.toJS;
  }

  web.window.setProperty(
    _peerApi.toJS,
    ((JSString command, JSString id) => run(
      command.toDart,
      id.toDart,
    ).toJS).toJS,
  );
}

Future<void> _expectRejected(
  Future<void> Function() operation,
  String label,
) async {
  try {
    await operation();
  } on CaptureException {
    return;
  }
  throw StateError(label);
}

Future<String> _readRecording(VideoLibrary library, String id) async {
  final link = await library.play(id);
  try {
    final response = await web.window.fetch(link.url.toJS).toDart;
    return (await response.text().toDart).toDart;
  } finally {
    link.release();
  }
}

Future<void> verifyMediaOwnership() async {
  final library = createVideoLibrary();
  final second = web.window.open('/?mediaPeer=1', '_blank');
  if (second == null) throw StateError('Could not open media test tab');
  try {
    final deadline = Stopwatch()..start();
    while (!second.getProperty<JSAny?>(_peerApi.toJS).isA<JSFunction>()) {
      if (deadline.elapsed.inSeconds >= 10) {
        throw StateError('Media test tab did not start');
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    Future<bool> peer(String command, String id) async {
      final reply = second.callMethod<JSPromise<JSBoolean>>(
        _peerApi.toJS,
        command.toJS,
        id.toJS,
      );
      return (await reply.toDart).toDart;
    }

    const draftId = 'interrupted-security-other-tab';
    const finalId = 'security-finalized-other-tab';
    await peer('prepare', draftId);
    final captured = (await library.inspect()).entries.firstWhere(
      (row) => row.id == draftId,
    );
    await peer('append', '');
    await _expectRejected(
      () => library.delete(draftId, expectedRevision: captured.storageRevision),
      'Stale view deleted a newer revision',
    );
    final updated = (await library.inspect()).entries.firstWhere(
      (row) => row.id == draftId,
    );
    check(await peer('publish', finalId), 'Could not publish in the other tab');
    await _expectRejected(
      () => library.delete(draftId, expectedRevision: updated.storageRevision),
      'Old draft deletion succeeded after publication',
    );
    check(
      await _readRecording(library, finalId) == 'firstnext',
      'Published recording bytes changed after a stale deletion',
    );

    const removedId = 'interrupted-security-removed';
    await peer('prepare', removedId);
    final removable = (await library.inspect()).entries.firstWhere(
      (row) => row.id == removedId,
    );
    await library.delete(
      removedId,
      expectedRevision: removable.storageRevision,
    );
    check(
      !await peer('publish', 'security-removed-promoted'),
      'Other tab published an already-deleted draft',
    );

    const duplicate = 'security-damaged-link';
    const recoverable = 'security-damaged-bytes';
    await runLocalTransaction<void>(['recordings'], true, (tx, done) {
      final rows = tx.objectStore('recordings');
      rows.put({'info': '{', 'partsId': draftId}.jsify(), duplicate.toJS);
      rows.put(
        {'info': '{', 'blob': _part('recoverable')}.jsify(),
        recoverable.toJS,
      );
      rows.put({'info': '{', 'blob': _part('numeric key')}.jsify(), 127.toJS);
      done(null);
    });
    final damaged = (await library.inspect()).problems;
    final crossLinked = damaged.firstWhere((row) => row.id == duplicate);
    await _expectRejected(
      () => library.downloadRecovery(crossLinked),
      'Recovery opened a different recording\'s owned bytes',
    );
    await library.deleteDamaged(crossLinked);
    check(
      await _readRecording(library, finalId) == 'firstnext',
      'Deleting a damaged row deleted another recording',
    );

    final safe = damaged.firstWhere((row) => row.id == recoverable);
    await library.downloadRecovery(safe);
    await library.deleteDamaged(safe);
    await library.deleteDamaged(damaged.firstWhere((row) => row.id == null));
    final refreshed = await library.inspect();
    check(
      !refreshed.problems.any(
        (row) => [null, duplicate, recoverable].contains(row.id),
      ),
      'Individually deleted damaged rows are still visible',
    );
    final saved = refreshed.entries.firstWhere((row) => row.id == finalId);
    await library.delete(finalId, expectedRevision: saved.storageRevision);
  } finally {
    second.close();
  }
}
