import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/platform_web.dart'
    show openLocalDatabase, runLocalTransaction;
import 'package:bottleflip/services/video_web.dart';
import 'package:web/web.dart' as web;

import 'indexeddb_browser.dart' show check;

// Simulate the passage of time on a fixture that owns this isolated origin.
Future<void> ageDraft(String id) => runLocalTransaction<void>(
  ['recordingDrafts', 'recordingOwners'],
  true,
  (tx, done) {
    final store = tx.objectStore('recordingDrafts');
    final request = store.get(id.toJS);
    request.onsuccess = ((web.Event _) {
      final head = jsonDecode(
        (request.result as JSString).toDart,
      ) as Map<String, dynamic>;
      head['touched'] = 0;
      store.put(jsonEncode(head).toJS, id.toJS);
      final owners = tx.objectStore('recordingOwners');
      final owner = owners.get(id.toJS);
      owner.onsuccess = ((web.Event _) {
        final value = owner.result as JSObject;
        value.setProperty('touched'.toJS, 0.toJS);
        owners.put(value, id.toJS);
        done(null);
      }).toJS;
    }).toJS;
  },
);

Future<void> verifyDraftRecovery() async {
  const id = 'interrupted-fixture';
  final library = createVideoLibrary();
  final draft = RecordingDraft(
    VideoEntry(
      id: id,
      created: DateTime.utc(2026),
      durationMs: 0,
      mime: 'video/webm',
      size: 0,
    ),
    (issue) => throw StateError('Unexpected pressure: $issue'),
  );
  web.Blob part(String value) => web.Blob(<JSAny>[value.toJS].toJS);
  draft.append(part('part1'), 1000);
  draft.append(part('part2'), 2000);
  var step = 'read active parts';
  try {
    check(
      (await (await draft.file()).text().toDart).toDart == 'part1part2',
      'Wrong chunk sequence',
    );
    step = 'list active';
    check(
      (await library.inspect()).entries.isEmpty,
      'Active draft was exposed',
    );
    var rejected = false;
    try {
      await library.delete(id);
    } on CaptureException {
      rejected = true;
    }
    check(rejected, 'Another tab deleted a live draft');
    final discarded = RecordingDraft(
      VideoEntry(
        id: 'interrupted-discard',
        created: DateTime.utc(2026),
        durationMs: 0,
        mime: 'video/webm',
        size: 0,
      ),
      (issue) => throw StateError('Unexpected pressure'),
    );
    discarded.append(part('private recording'), 1000);
    await discarded.discard();
    final db = await openLocalDatabase();
    for (final name in ['recordingParts', 'recordingDrafts']) {
      final store = db.transaction(name.toJS).objectStore(name);
      final query = store.count(
        name == 'recordingDrafts'
            ? discarded.id.toJS
            : [discarded.id.toJS, 0.toJS].toJS,
      );
      final count = Completer<int>();
      query.onsuccess = ((web.Event _) => count.complete(
        (query.result as JSNumber).toDartInt,
      )).toJS;
      check(await count.future == 0, 'Discard left private data in $name');
    }
    await ageDraft(id);
    step = 'read interrupted metadata';
    final entry = (await library.inspect()).entries.single;
    check(
      entry.id == id && entry.size == 10 && entry.durationMs == 2000,
      'Incomplete draft metadata',
    );
    step = 'read interrupted media';
    final link = await library.play(id);
    try {
      check(
        link.url.startsWith('blob:'),
        'Recovery did not create a local media URL',
      );
      check(
        (await (await draft.file()).text().toDart).toDart == 'part1part2',
        'Recovered bytes differ',
      );
    } finally {
      link.release();
    }
    await library.delete(id, expectedRevision: entry.storageRevision);
    check(
      (await library.inspect()).entries.isEmpty,
      'Deleted draft remained visible',
    );
  } catch (error) {
    throw StateError('$step: $error');
  }
}
