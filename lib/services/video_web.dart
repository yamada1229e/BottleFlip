import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'capture_ports.dart';
import 'clip_web.dart';
import 'platform_web.dart' show openLocalDatabase;

const recordingStore = 'recordings';

extension type _VideoRow._(JSObject _) implements JSObject {
  external factory _VideoRow({required String info, required web.Blob blob});
  external String get info;
  external web.Blob get blob;
}

VideoLibrary createVideoLibrary() => _WebVideoLibrary();

void downloadVideoBlob(web.Blob blob, String filename) {
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
}

Future<T> _videoTransaction<T>(
  bool write,
  void Function(web.IDBObjectStore, void Function(T)) action,
) async {
  final db = await openLocalDatabase();
  final transaction = write
      ? db.transaction(
          recordingStore.toJS,
          'readwrite',
          web.IDBTransactionOptions(durability: 'strict'),
        )
      : db.transaction(recordingStore.toJS);
  final done = Completer<T>();
  late T result;
  transaction.oncomplete = ((web.Event _) {
    if (!done.isCompleted) done.complete(result);
  }).toJS;
  transaction.onabort = ((web.Event _) {
    if (!done.isCompleted) {
      done.completeError(const CaptureException(CaptureIssue.storage));
    }
  }).toJS;
  try {
    action(transaction.objectStore(recordingStore), (value) => result = value);
  } catch (_) {
    transaction.abort();
  }
  return done.future.timeout(
    const Duration(seconds: 20),
    onTimeout: () {
      try {
        transaction.abort();
      } catch (_) {
        // It may have committed while the timeout was queued.
      }
      throw const CaptureException(CaptureIssue.storage);
    },
  );
}

Future<void> storeRecording(VideoEntry entry, web.Blob blob) =>
    _videoTransaction<void>(true, (store, finish) {
      store.add(
        _VideoRow(info: jsonEncode(entry.toJson()), blob: blob),
        entry.id.toJS,
      );
      finish(null);
    });

class _WebVideoLibrary implements VideoLibrary {
  @override
  bool get supported => web.window.isSecureContext;

  @override
  bool get canCut => supported && supportsClips;

  @override
  Future<VideoEntry> cut(
    String id,
    String newId,
    int startMs,
    int endMs,
  ) async {
    final row = await _load(id);
    if (row == null) throw const CaptureException(CaptureIssue.storage);
    final source = _entry(row);
    final blob = await renderClip(row.blob, source, startMs, endMs);
    final clip = VideoEntry(
      id: newId,
      created: source.created.add(Duration(milliseconds: startMs)),
      durationMs: endMs - startMs,
      mime: blob.type,
      size: blob.size,
      width: source.width,
      height: source.height,
      playerId: source.playerId,
      bottleId: source.bottleId,
      sessionId: source.sessionId,
      thumbnail: source.thumbnail,
      hasAudio: source.hasAudio,
      sourceVideoId: id,
    );
    await storeRecording(clip, blob);
    return clip;
  }

  VideoEntry _entry(_VideoRow row) =>
      VideoEntry.fromJson(jsonDecode(row.info) as Json);

  @override
  Future<List<VideoEntry>> list() => _videoTransaction(false, (store, finish) {
    final read = store.getAll();
    read.onsuccess = ((web.Event _) {
      try {
        final rows =
            (read.result as JSArray<_VideoRow>).toDart.map(_entry).toList()
              ..sort((a, b) => b.created.compareTo(a.created));
        finish(rows);
      } catch (_) {
        store.transaction.abort();
      }
    }).toJS;
  });

  Future<_VideoRow?> _load(
    String id, {
    bool write = false,
    void Function(web.IDBObjectStore, _VideoRow)? update,
  }) => _videoTransaction(write, (store, finish) {
    final read = store.get(id.toJS);
    read.onsuccess = ((web.Event _) {
      try {
        final row = read.result.isUndefinedOrNull
            ? null
            : read.result as _VideoRow;
        if (row != null) update?.call(store, row);
        finish(row);
      } catch (_) {
        store.transaction.abort();
      }
    }).toJS;
  });

  @override
  Future<MediaLink> play(String id) async {
    final row = await _load(id);
    if (row == null) throw const CaptureException(CaptureIssue.storage);
    final url = web.URL.createObjectURL(row.blob);
    return MediaLink(url, () => web.URL.revokeObjectURL(url));
  }

  @override
  Future<void> download(String id) async {
    final row = await _load(id);
    if (row == null) throw const CaptureException(CaptureIssue.storage);
    final entry = _entry(row);
    downloadVideoBlob(
      row.blob,
      'bottleflip-video-${entry.id}.${entry.extension}',
    );
  }

  @override
  Future<void> favorite(String id, bool value) async {
    await _load(
      id,
      write: true,
      update: (store, row) {
        final updated = _entry(row).toJson()..['favorite'] = value;
        store.put(
          _VideoRow(info: jsonEncode(updated), blob: row.blob),
          id.toJS,
        );
      },
    );
  }

  @override
  Future<void> delete(String id) =>
      _videoTransaction<void>(true, (store, finish) {
        store.delete(id.toJS);
        finish(null);
      });
}
