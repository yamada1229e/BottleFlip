import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'capture_ports.dart';
import 'clip_web.dart';
import 'platform_web.dart' show runLocalTransaction;

part 'recording_draft_web.dart';

const recordingStore = 'recordings';
const _changesStore = 'videoChanges';

void _writeVideoChange(web.IDBTransaction tx, String id, VideoEntry? entry) {
  tx
      .objectStore(_changesStore)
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

VideoEntry _decodeVideo(String raw, String? id) {
  if (raw.length > 64 * 1024 || id == null) {
    throw const FormatException('Invalid video metadata');
  }
  final entry = VideoEntry.fromJson(jsonDecode(raw) as Json);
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
    _mediaTransaction<void>([recordingStore, _changesStore], true, (
      tx,
      finish,
    ) {
      tx
          .objectStore(recordingStore)
          .add(
            _VideoRow(info: jsonEncode(entry.toJson()), blob: blob),
            entry.id.toJS,
          );
      _writeVideoChange(tx, entry.id, entry);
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

  @override
  Future<VideoCatalog> inspect() async {
    final entries = <VideoEntry>[];
    final problems = <VideoProblem>[];
    await _videoTransaction<void>(false, (store, finish) {
      final indexed = <String>{};
      final rows = store.index('metadata').openKeyCursor();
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
            problems.add(VideoProblem(id));
          }
          cursor.continue_();
        }).toJS;
      }

      rows.onsuccess = ((web.Event _) {
        if (rows.result.isUndefinedOrNull) {
          examineUnindexed();
          return;
        }
        final cursor = rows.result as web.IDBCursor;
        final id = _keyString(cursor.primaryKey);
        if (id != null) {
          indexed.add(id);
          try {
            entries.add(_decodeVideo((cursor.key as JSString).toDart, id));
          } catch (_) {
            problems.add(VideoProblem(id));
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
  Future<void> downloadRecovery(VideoProblem problem) async {
    final id = problem.id;
    if (id == null) throw const CaptureException(CaptureIssue.invalidData);
    final blob = await _mediaTransaction<web.Blob?>(
      [recordingStore, _partsStore],
      false,
      (tx, finish) {
        if (problem.draft) {
          _rawParts(tx, id, finish);
          return;
        }
        _readVideoRow(tx, id, (row) {
          final media = row?.getProperty<JSAny?>('blob'.toJS);
          if (media.isA<web.Blob>()) {
            finish(media as web.Blob);
            return;
          }
          final partsId = _keyString(row?.getProperty<JSAny?>('partsId'.toJS));
          if (partsId == null) {
            finish(null);
          } else {
            _rawParts(tx, partsId, finish);
          }
        });
      },
    );
    if (blob == null || blob.size < 1 || blob.size > _maxVideoBytes) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    final mime = blob.type.split(';').first;
    final extension = switch (mime) {
      'video/webm' => 'webm',
      'video/mp4' => 'mp4',
      'video/quicktime' => 'mov',
      _ => 'bin',
    };
    downloadVideoBlob(
      blob.slice(0, blob.size, 'application/octet-stream'),
      'bottleflip-recovery.$extension',
    );
  }

  @override
  Future<List<VideoChange>> pendingChanges() =>
      _mediaTransaction([_changesStore], false, (tx, finish) {
        final result = <VideoChange>[];
        final request = tx.objectStore(_changesStore).openCursor();
        request.onsuccess = ((web.Event _) {
          try {
            if (request.result.isUndefinedOrNull) {
              finish(result);
              return;
            }
            final cursor = request.result as web.IDBCursorWithValue;
            final id = (cursor.key as JSString).toDart;
            final value = jsonDecode((cursor.value as JSString).toDart) as Json;
            final credit = value['credit'];
            result.add(
              VideoChange(
                id,
                value['version'] as String,
                credit == null ? null : VideoCredit.fromJson(credit as Json),
              ),
            );
            cursor.continue_();
          } catch (_) {
            tx.abort();
          }
        }).toJS;
      });

  @override
  Future<void> markChangesApplied(List<VideoChange> changes) =>
      _mediaTransaction([_changesStore], true, (tx, finish) {
        final store = tx.objectStore(_changesStore);
        for (final change in changes) {
          final key = change.id.toJS;
          final read = store.get(key);
          read.onsuccess = ((web.Event _) {
            try {
              if (read.result.isA<JSString>()) {
                final value =
                    jsonDecode((read.result as JSString).toDart) as Json;
                if (value['version'] == change.revision) store.delete(key);
              }
            } catch (_) {
              tx.abort();
            }
          }).toJS;
        }
        finish(null);
      });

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
        final info = _decodeVideo(row.info, id);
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
          final updated = _decodeVideo(row.info, id).toJson()
            ..['favorite'] = value;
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
    await _mediaTransaction<void>(
      [recordingStore, _partsStore, _changesStore],
      true,
      (tx, finish) {
        _readVideoRow(tx, id, (row) {
          if (row?.partsId case final partsId?
              when partsId.startsWith(_draftPrefix)) {
            tx.objectStore(_partsStore).delete(_partRange(partsId));
          }
          tx.objectStore(recordingStore).delete(id.toJS);
          if (row != null) _writeVideoChange(tx, id, null);
          finish(null);
        });
      },
    );
  }
}
