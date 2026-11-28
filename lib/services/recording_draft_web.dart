part of 'video_web.dart';

const _draftStore = 'recordingDrafts';
const _partsStore = 'recordingParts';
const _draftPrefix = 'interrupted-';
const _maxParts = 4096;
const _maxVideoBytes = 96 * 1024 * 1024;

// No age-based deletion. A suspended tab can still finish a recording unless
// the user explicitly deletes its stale draft, fenced by the part count.
bool _staleDraft(Json header) =>
    DateTime.now().millisecondsSinceEpoch - (header['touched'] as int) >= 60000;

web.IDBKeyRange _partRange(String id) => web.IDBKeyRange.bound(
  [id.toJS, 0.toJS].toJS,
  [id.toJS, _maxParts.toJS].toJS,
);

Future<T> _mediaTransaction<T>(
  List<String> names,
  bool write,
  void Function(web.IDBTransaction, void Function(T)) action,
) async {
  final database = await openLocalDatabase();
  final stores = names.map((name) => name.toJS).toList().toJS;
  final tx = write
      ? database.transaction(
          stores,
          'readwrite',
          web.IDBTransactionOptions(durability: 'strict'),
        )
      : database.transaction(stores);
  final done = Completer<T>();
  late T value;
  tx.oncomplete = ((web.Event _) {
    if (!done.isCompleted) done.complete(value);
  }).toJS;
  tx.onabort = ((web.Event _) {
    if (!done.isCompleted) {
      done.completeError(const CaptureException(CaptureIssue.storage));
    }
  }).toJS;
  try {
    action(tx, (result) => value = result);
  } catch (_) {
    tx.abort();
  }
  return done.future.timeout(
    const Duration(seconds: 20),
    onTimeout: () {
      try {
        tx.abort();
      } catch (_) {}
      throw const CaptureException(CaptureIssue.storage);
    },
  );
}

Json? _header(JSAny? raw) =>
    raw.isUndefinedOrNull ? null : jsonDecode((raw as JSString).toDart) as Json;

void _readHeader(web.IDBTransaction tx, String id, void Function(Json?) use) {
  final req = tx.objectStore(_draftStore).get(id.toJS);
  req.onsuccess = ((web.Event _) {
    try {
      use(_header(req.result));
    } catch (_) {
      tx.abort();
    }
  }).toJS;
}

void _eraseParts(web.IDBTransaction tx, String id) {
  tx.objectStore(_draftStore).delete(id.toJS);
  tx.objectStore(_partsStore).delete(_partRange(id));
}

Future<List<VideoEntry>> _recoverableDrafts() =>
    _mediaTransaction([_draftStore], false, (tx, finish) {
      final req = tx.objectStore(_draftStore).openCursor();
      final entries = <VideoEntry>[];
      req.onsuccess = ((web.Event _) {
        try {
          if (req.result.isUndefinedOrNull) {
            finish(entries);
            return;
          }
          final cursor = req.result as web.IDBCursorWithValue;
          final info = _header(cursor.value)!;
          if (_staleDraft(info)) entries.add(VideoEntry.fromJson(info));
          cursor.continue_();
        } catch (_) {
          tx.abort();
        }
      }).toJS;
    });

Future<({web.Blob? blob, Json? info})> _readParts(
  String id, {
  required bool staleOnly,
}) => _mediaTransaction([_draftStore, _partsStore], false, (tx, finish) {
  _readHeader(tx, id, (head) {
    if (head == null || staleOnly && !_staleDraft(head)) {
      finish((blob: null, info: null));
      return;
    }
    _assembleParts(
      tx,
      id,
      head['count'] as int,
      VideoEntry.fromJson(head),
      (blob) => finish((blob: blob, info: head)),
    );
  });
});

// Called inside the metadata transaction so deletion in another tab can't
// race between looking up a recording and reading its parts.
void _assembleParts(
  web.IDBTransaction tx,
  String id,
  int count,
  VideoEntry info,
  void Function(web.Blob) complete,
) {
  if (!id.startsWith(_draftPrefix) ||
      count < 1 ||
      count > _maxParts ||
      info.size < 1 ||
      info.size > _maxVideoBytes) {
    throw const FormatException('Invalid recording parts');
  }
  final request = tx.objectStore(_partsStore).getAll(_partRange(id), count + 1);
  request.onsuccess = ((web.Event _) {
    try {
      final parts = (request.result as JSArray<web.Blob>).toDart;
      if (parts.length != count ||
          parts.fold<int>(0, (size, blob) => size + blob.size) != info.size) {
        throw const FormatException('Incomplete recording');
      }
      complete(
        web.Blob(<JSAny>[...parts].toJS, web.BlobPropertyBag(type: info.mime)),
      );
    } catch (_) {
      tx.abort();
    }
  }).toJS;
}

class RecordingDraft {
  RecordingDraft(this.metadata, this.onPressure);
  final VideoEntry metadata;
  final void Function(CaptureIssue) onPressure;
  late final String id = metadata.id;
  Future<void> _writes = Future.value();
  final _tail = <web.Blob>[];
  var _committed = 0, _bytes = 0, _queued = 0, _queuedBytes = 0;
  bool _failed = false;
  int durationMs = 0;

  void append(web.Blob part, int elapsed) {
    durationMs = elapsed;
    _queued++;
    _queuedBytes += part.size;
    if (_queued > 3 ||
        _queuedBytes > 8 * 1024 * 1024 ||
        _committed + _queued >= _maxParts) {
      onPressure(CaptureIssue.limit);
    }
    _writes = _writes.then((_) async {
      try {
        if (!_failed) {
          await _mediaTransaction<void>([_draftStore, _partsStore], true, (
            tx,
            finish,
          ) {
            _readHeader(tx, id, (old) {
              if ((old?['count'] ?? 0) != _committed ||
                  _committed >= _maxParts) {
                throw StateError('Draft changed in another tab');
              }
              final info = metadata.toJson()
                ..addAll({
                  'count': _committed + 1,
                  'size': _bytes + part.size,
                  'duration': elapsed,
                  'touched': DateTime.now().millisecondsSinceEpoch,
                });
              tx
                  .objectStore(_partsStore)
                  .add(part, [id.toJS, _committed.toJS].toJS);
              tx.objectStore(_draftStore).put(jsonEncode(info).toJS, id.toJS);
              finish(null);
            });
          });
          _committed++;
          _bytes += part.size;
          return;
        }
      } catch (_) {
        _failed = true;
        onPressure(CaptureIssue.storage);
      } finally {
        _queued--;
        _queuedBytes -= part.size;
      }
      // Preserve the last undurable chunk(s) for direct export after quota errors.
      _tail.add(part);
    });
  }

  Future<void> discard() async {
    await _writes;
    await _mediaTransaction<void>([_partsStore, _draftStore], true, (
      tx,
      finish,
    ) {
      _eraseParts(tx, id);
      finish(null);
    });
    _tail.clear();
  }

  Future<web.Blob> file() async {
    await _writes;
    final prefix = _committed == 0
        ? null
        : (await _readParts(id, staleOnly: false)).blob;
    if (_committed > 0 && prefix?.size != _bytes) {
      throw const CaptureException(CaptureIssue.storage);
    }
    return web.Blob(
      <JSAny>[?prefix, ..._tail].toJS,
      web.BlobPropertyBag(type: metadata.mime),
    );
  }

  Future<int> size() async {
    await _writes;
    return _bytes + _tail.fold<int>(0, (size, blob) => size + blob.size);
  }

  Future<void> save(VideoEntry entry) async {
    final byteCount = await size();
    final count = _committed + _tail.length;
    if (byteCount != entry.size ||
        byteCount < 1 ||
        byteCount > _maxVideoBytes ||
        count < 1 ||
        count > _maxParts) {
      throw const CaptureException(CaptureIssue.invalidData);
    }
    await _mediaTransaction<void>(
      [recordingStore, _partsStore, _draftStore],
      true,
      (tx, finish) {
        _readHeader(tx, id, (head) {
          if ((head?['count'] ?? 0) != _committed) {
            throw StateError('Draft changed');
          }
          final parts = tx.objectStore(_partsStore);
          for (final (index, chunk) in _tail.indexed) {
            parts.add(chunk, [id.toJS, (_committed + index).toJS].toJS);
          }
          // Publish existing chunks and any retried tail in one transaction.
          tx
              .objectStore(recordingStore)
              .add(
                _VideoRow(
                  info: jsonEncode(entry.toJson()),
                  partsId: id,
                  partCount: count,
                ),
                entry.id.toJS,
              );
          tx.objectStore(_draftStore).delete(id.toJS);
          finish(null);
        });
      },
    );
    _tail.clear();
  }
}
