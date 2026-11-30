import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'capture_ports.dart';
import 'clip_web.dart';
import 'platform_web.dart' show runLocalTransaction;
import 'video_change_web.dart';

part 'recording_draft_web.dart';
part 'video_recovery_web.dart';

const recordingStore = 'recordings';

void _writeVideoChange(web.IDBTransaction tx, String id, VideoEntry? entry) {
  tx
      .objectStore(videoChangesStore)
      .put(
        jsonEncode({
          'version': web.window.crypto.randomUUID(),
          if (entry != null)
            'credit': VideoCredit(
              id,
              entry.created,
              entry.playerId,
              entry.sourceVideoId != null,
            ).toJson(),
        }).toJS,
        id.toJS,
      );
}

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

String? _keyString(JSAny? value) =>
    value.isA<JSString>() ? (value as JSString).toDart : null;

String _videoInfo(VideoEntry entry, {String? revision}) => jsonEncode({
  ...entry.toJson(),
  'revision': revision ?? web.window.crypto.randomUUID(),
});

VideoEntry _decodeVideo(String raw, String? id, {String? draftRevision}) {
  if (raw.length > 64 * 1024 || id == null) {
    throw const FormatException('Invalid video metadata');
  }
  final json = jsonDecode(raw) as Json;
  final entry = VideoEntry.fromJson(
    json,
    storageRevision: draftRevision ?? json['revision'] as String?,
  );
  if (entry.id != id ||
      entry.size < 1 ||
      entry.size > _maxVideoBytes ||
      entry.durationMs < 0 ||
      !const {
        'video/webm',
        'video/mp4',
        'video/quicktime',
      }.contains(entry.mime.split(';').first.toLowerCase())) {
    throw const FormatException('Invalid video metadata');
  }
  return entry;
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
) => _readMediaValue(tx.objectStore(recordingStore), id.toJS, (value) {
  use(value.isUndefinedOrNull ? null : value as _VideoRow);
});

void _readMediaValue(
  web.IDBObjectStore store,
  JSAny key,
  void Function(JSAny?) use,
) {
  final read = store.get(key);
  read.onsuccess = ((web.Event _) {
    try {
      use(read.result);
    } catch (_) {
      store.transaction.abort();
    }
  }).toJS;
}

Future<void> storeRecording(VideoEntry entry, web.Blob blob) {
  if (entry.id.startsWith(_draftPrefix)) {
    throw const CaptureException(CaptureIssue.invalidData);
  }
  return _mediaTransaction<void>([recordingStore, videoChangesStore], true, (
    tx,
    finish,
  ) {
    tx
        .objectStore(recordingStore)
        .add(_VideoRow(info: _videoInfo(entry), blob: blob), entry.id.toJS);
    _writeVideoChange(tx, entry.id, entry);
    finish(null);
  });
}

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

  @override
  Future<VideoCatalog> inspect() async {
    final entries = <VideoEntry>[];
    final problems = <VideoProblem>[];
    await _videoTransaction<void>(false, (store, finish) {
      final indexed = <String>{};
      final rows = store.index('metadata').openKeyCursor();
      void addProblem(web.IDBCursor cursor, JSAny key) {
        _readMediaValue(store, key, (value) {
          problems.add(_damagedMedia(key, value, draft: false));
          cursor.continue_();
        });
      }

      void examineUnindexed() {
        final keys = store.openKeyCursor();
        keys.onsuccess = ((web.Event _) {
          if (keys.result.isUndefinedOrNull) {
            finish(null);
            return;
          }
          final cursor = keys.result as web.IDBCursor;
          final id = _keyString(cursor.key);
          if (id == null || !indexed.contains(id)) {
            addProblem(cursor, cursor.key!);
          } else {
            cursor.continue_();
          }
        }).toJS;
      }

      rows.onsuccess = ((web.Event _) {
        if (rows.result.isUndefinedOrNull) {
          examineUnindexed();
          return;
        }
        final cursor = rows.result as web.IDBCursor;
        final id = _keyString(cursor.primaryKey);
        // Non-string keys are handled by the primary-key cursor.
        if (id != null) {
          indexed.add(id);
          try {
            if (id.startsWith(_draftPrefix)) {
              throw const FormatException('Invalid finalized key');
            }
            entries.add(_decodeVideo((cursor.key as JSString).toDart, id));
          } catch (_) {
            addProblem(cursor, cursor.primaryKey!);
            return;
          }
        }
        cursor.continue_();
      }).toJS;
    });
    await _recoverableDrafts(entries, problems);
    entries.sort((a, b) => b.created.compareTo(a.created));
    return VideoCatalog(entries, problems);
  }

  @override
  Future<void> downloadRecovery(VideoProblem problem) =>
      _downloadDamaged(problem);

  @override
  Future<void> deleteDamaged(VideoProblem problem) => _deleteDamaged(problem);

  @override
  Future<({List<VideoChange> changes, int damaged})> pendingChanges() =>
      _mediaTransaction([videoChangesStore], false, (tx, finish) {
        final result = <VideoChange>[];
        var damaged = 0;
        final request = tx.objectStore(videoChangesStore).openCursor();
        request.onsuccess = ((web.Event _) {
          if (request.result.isUndefinedOrNull) {
            finish((changes: result, damaged: damaged));
            return;
          }
          final cursor = request.result as web.IDBCursorWithValue;
          final change = decodeVideoChange(cursor.key, cursor.value);
          if (change == null) {
            damaged++;
          } else {
            result.add(change);
          }
          cursor.continue_();
        }).toJS;
      });

  Future<({VideoEntry info, web.Blob blob})?> _readVideo(String id) async {
    if (id.startsWith(_draftPrefix)) {
      final draft = await _readParts(id, staleOnly: true);
      final blob = draft.blob;
      return blob == null
          ? null
          : (info: VideoEntry.fromJson(draft.info!), blob: blob);
    }
    return _mediaTransaction(
      [recordingStore, _partsStore, _draftStore, _ownersStore],
      false,
      (tx, finish) {
        _readVideoRow(tx, id, (row) {
          if (row == null) {
            finish(null);
            return;
          }
          final info = _decodeVideo(row.info, id);
          if (row.blob case final blob?) {
            finish((
              info: info,
              blob: blob,
            )); // Saved in an earlier version or a clip.
          } else {
            _withFinalizedParts(tx, id, row.partsId, (owned) {
              if (owned == null) {
                finish(null);
                return;
              }
              _assembleParts(
                tx,
                owned,
                row.partCount!,
                info,
                (blob) => finish((info: info, blob: blob)),
              );
            });
          }
        });
      },
    );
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
          _decodeVideo(row.info, id);
          final updated = (jsonDecode(row.info) as Json)..['favorite'] = value;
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
  Future<void> delete(String id, {String? expectedRevision}) =>
      _mediaTransaction<void>(_mediaOwnershipStores, true, (tx, finish) {
        final draft = id.startsWith(_draftPrefix);
        final store = tx.objectStore(draft ? _draftStore : recordingStore);
        _readMediaValue(store, id.toJS, (raw) {
          if (raw.isUndefinedOrNull) throw StateError('Video already changed');
          if (draft) {
            final header = _header(raw)!;
            if (expectedRevision == null ||
                (raw as JSString).toDart != expectedRevision ||
                !_staleDraft(header)) {
              throw StateError('Draft revision changed');
            }
            _removeDraft(tx, id.toJS, damaged: false, finish: finish);
          } else {
            final row = raw as _VideoRow;
            final entry = _decodeVideo(row.info, id);
            if (entry.storageRevision != expectedRevision) {
              throw StateError('Recording revision changed');
            }
            _removeRecording(tx, id.toJS, raw, finish);
          }
        });
      });
}
