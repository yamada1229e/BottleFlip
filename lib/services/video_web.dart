import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'capture_ports.dart';
import 'clip_web.dart';
import 'platform_web.dart' show openLocalDatabase;

part 'recording_draft_web.dart';

const recordingStore = 'recordings';

extension type _VideoRow._(JSObject _) implements JSObject {
  external factory _VideoRow({
    required String info,
    web.Blob? blob,
    String? partsId,
    int? partCount,
  });
  external String get info;
  external web.Blob? get blob;
  external String? get partsId;
  external int? get partCount;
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
) => _mediaTransaction([recordingStore], write, (tx, finish) {
  action(tx.objectStore(recordingStore), finish);
});

void _readVideoRow(
  web.IDBTransaction tx,
  String id,
  void Function(_VideoRow?) use,
) {
  final read = tx.objectStore(recordingStore).get(id.toJS);
  read.onsuccess = ((web.Event _) {
    try {
      use(read.result.isUndefinedOrNull ? null : read.result as _VideoRow);
    } catch (_) {
      tx.abort();
    }
  }).toJS;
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
    final row = await _readVideo(id);
    if (row == null) throw const CaptureException(CaptureIssue.storage);
    final source = row.info;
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
  Future<List<VideoEntry>> list() async {
    final entries = await _videoTransaction<List<VideoEntry>>(false, (
      store,
      finish,
    ) {
      final entries = <VideoEntry>[];
      final read = store.index('metadata').openKeyCursor();
      read.onsuccess = ((web.Event _) {
        try {
          if (read.result.isUndefinedOrNull) {
            finish(entries);
            return;
          }
          final cursor = read.result as web.IDBCursor;
          entries.add(
            VideoEntry.fromJson(
              jsonDecode((cursor.key as JSString).toDart) as Json,
            ),
          );
          cursor.continue_();
        } catch (_) {
          store.transaction.abort();
        }
      }).toJS;
    });
    entries.addAll(await _recoverableDrafts());
    return entries..sort((a, b) => b.created.compareTo(a.created));
  }

  Future<({VideoEntry info, web.Blob blob})?> _readVideo(String id) async {
    if (id.startsWith(_draftPrefix)) {
      final draft = await _readParts(id, staleOnly: true);
      final blob = draft.blob;
      return blob == null
          ? null
          : (info: VideoEntry.fromJson(draft.info!), blob: blob);
    }
    return _mediaTransaction([recordingStore, _partsStore], false, (
      tx,
      finish,
    ) {
      _readVideoRow(tx, id, (row) {
        if (row == null) {
          finish(null);
          return;
        }
        final info = _entry(row);
        if (row.blob case final blob?) {
          finish((
            info: info,
            blob: blob,
          )); // Saved in an earlier version or a clip.
        } else {
          _assembleParts(
            tx,
            row.partsId!,
            row.partCount!,
            info,
            (blob) => finish((info: info, blob: blob)),
          );
        }
      });
    });
  }

  @override
  Future<MediaLink> play(String id) async {
    final row = await _readVideo(id);
    if (row == null) throw const CaptureException(CaptureIssue.storage);
    final url = web.URL.createObjectURL(row.blob);
    return MediaLink(url, () => web.URL.revokeObjectURL(url));
  }

  @override
  Future<void> download(String id) async {
    final row = await _readVideo(id);
    if (row == null) throw const CaptureException(CaptureIssue.storage);
    final entry = row.info;
    downloadVideoBlob(
      row.blob,
      'bottleflip-video-${entry.id}.${entry.extension}',
    );
  }

  @override
  Future<void> favorite(String id, bool value) async {
    if (id.startsWith(_draftPrefix)) {
      await _mediaTransaction<void>([_draftStore], true, (tx, finish) {
        _readHeader(tx, id, (head) {
          if (head == null || !_staleDraft(head)) {
            throw StateError('Draft is active');
          }
          head['favorite'] = value;
          tx.objectStore(_draftStore).put(jsonEncode(head).toJS, id.toJS);
          finish(null);
        });
      });
      return;
    }
    await _mediaTransaction<void>([recordingStore], true, (tx, finish) {
      _readVideoRow(tx, id, (row) {
        if (row != null) {
          final updated = _entry(row).toJson()..['favorite'] = value;
          tx
              .objectStore(recordingStore)
              .put(
                _VideoRow(
                  info: jsonEncode(updated),
                  blob: row.blob,
                  partsId: row.partsId,
                  partCount: row.partCount,
                ),
                id.toJS,
              );
        }
        finish(null);
      });
    });
  }

  @override
  Future<void> delete(String id) async {
    if (id.startsWith(_draftPrefix)) {
      await _mediaTransaction<void>([_partsStore, _draftStore], true, (
        tx,
        finish,
      ) {
        _readHeader(tx, id, (head) {
          if (head != null && !_staleDraft(head)) {
            throw StateError('Draft is active');
          }
          _eraseParts(tx, id);
          finish(null);
        });
      });
      return;
    }
    await _mediaTransaction<void>([recordingStore, _partsStore], true, (
      tx,
      finish,
    ) {
      _readVideoRow(tx, id, (row) {
        if (row?.partsId case final partsId?
            when partsId.startsWith(_draftPrefix)) {
          tx.objectStore(_partsStore).delete(_partRange(partsId));
        }
        tx.objectStore(recordingStore).delete(id.toJS);
        finish(null);
      });
    });
  }
}
