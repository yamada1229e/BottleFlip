part of 'platform_web.dart';

const _segmentHeader = 'bottleflip-segments-v1\n';
const _segments = 'snapshotSegments';
const _segmentBytes = 64 * 1024;
const _batchSize = 8;

FlipStore createFlipStore() => _SegmentedFlipStore();

class _Segment {
  const _Segment(this.id, this.count);

  final String id;
  final int count;

  factory _Segment.fromJson(Json json) {
    final id = json['id'] as String;
    final count = json['count'] as int;
    if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(id) ||
        count < 1 ||
        count > 0x7fffffff) {
      throw const FormatException('Invalid snapshot segment');
    }
    return _Segment(id, count);
  }

  Json toJson() => {'id': id, 'count': count};

  JSArray<JSAny> key(int index) => <JSAny>[id.toJS, index.toJS].toJS;

  web.IDBKeyRange range(int start, int end) =>
      web.IDBKeyRange.bound(key(start), key(end));

  Stream<Uint8List> read() async* {
    for (var first = 0; first < count; first += _batchSize) {
      final last = math.min(count, first + _batchSize) - 1;
      final result = await runLocalTransaction<List<JSUint8Array>>(
        [_segments],
        false,
        (tx, complete) {
          final request = tx
              .objectStore(_segments)
              .getAll(range(first, last), _batchSize);
          request.onsuccess = ((web.Event _) {
            try {
              complete((request.result as JSArray<JSUint8Array>).toDart);
            } catch (_) {
              tx.abort();
            }
          }).toJS;
        },
      );
      if (result.length != last - first + 1) {
        throw const FormatException('Missing snapshot segment');
      }
      for (final raw in result) {
        final chunk = raw.toDart;
        if (chunk.isEmpty || chunk.length > _segmentBytes) {
          throw const FormatException('Invalid snapshot segment length');
        }
        yield chunk;
      }
    }
  }

  static void write(
    web.IDBTransaction tx,
    Iterable<Uint8List> chunks,
    void Function(_Segment) complete,
  ) {
    final id = web.window.crypto.randomUUID();
    final store = tx.objectStore(_segments);
    final iterator = chunks.iterator;
    var index = 0;
    void step() {
      try {
        if (!iterator.moveNext()) {
          complete(_Segment(id, index));
          return;
        }
        final request = store.add(
          iterator.current.toJS,
          _Segment(id, 0).key(index++),
        );
        request.onsuccess = ((web.Event _) => step()).toJS;
      } catch (_) {
        tx.abort();
      }
    }

    step();
  }
}

class _SegmentedFlipStore implements FlipStore, VideoCreditStore {
  Object? _revision;
  bool _known = false, _usable = false, _stored = false;
  _Segment? _active, _previous;
  String? _legacyActive, _legacyPrevious;

  @override
  bool get hasPrevious => _previous != null || _legacyPrevious != null;

  @override
  Future<FlipData> loadPrevious() async {
    if (_previous case final previous?) {
      return BackupStream.read(previous.read(), stored: true);
    }
    if (_legacyPrevious case final previous?) {
      return FlipData.decodeStored(previous);
    }
    throw StateError('No previous snapshot');
  }

  @override
  Future<FlipData> load() async {
    // A different tab can commit a new generation while chunks are being read.
    // Restart from its pointer once when the opened generation disappears.
    for (var attempt = 0; ; attempt++) {
      try {
        return await _load();
      } catch (_) {
        if (attempt == 1 || !_known || await _readPointer() == _revision) {
          rethrow;
        }
      }
    }
  }

  Future<Object?> _readPointer() =>
      runLocalTransaction<Object?>([_store], false, _readRevision);

  Future<FlipData> _load() async {
    _known = _usable = false;
    _active = _previous = null;
    _legacyActive = _legacyPrevious = null;
    final value = await _readPointer();
    _revision = value;
    _known = true;
    _stored |= value != null || _hadSnapshot();
    FlipData data;
    if (value == null && !_stored) {
      data = FlipData();
    } else if (value is! String) {
      throw LocalSnapshotUnavailable(missing: value == null);
    } else if (value.startsWith(_segmentHeader)) {
      final json = jsonDecode(value.substring(_segmentHeader.length)) as Json;
      _active = _Segment.fromJson(json['active'] as Json);
      if (json['previous'] case final Json previous) {
        _previous = _Segment.fromJson(previous);
      }
      data = await BackupStream.read(_active!.read(), stored: true);
    } else {
      final (active, previous) = splitLegacySnapshot(value);
      _legacyPrevious = previous;
      data = FlipData.decodeStored(active);
      _legacyActive = active;
    }
    _usable = true;
    if (_stored) _markSnapshot();
    return data;
  }

  @override
  Future<void> save(
    FlipData data, {
    SnapshotWrite kind = SnapshotWrite.save,
    String? redactPlayerId,
  }) => _save(data, kind: kind, redactPlayerId: redactPlayerId);

  @override
  Future<void> saveVideoCredits(
    FlipData data,
    List<VideoChange> changes, {
    required bool changed,
  }) => _save(data, changes: changes, writeSnapshot: changed);

  Future<void> _save(
    FlipData data, {
    SnapshotWrite kind = SnapshotWrite.save,
    String? redactPlayerId,
    List<VideoChange> changes = const [],
    bool writeSnapshot = true,
  }) async {
    if (!_known) {
      try {
        await load();
      } catch (_) {
        if (!_known || kind == SnapshotWrite.save) rethrow;
      }
    }
    if (!_usable && kind == SnapshotWrite.save) {
      throw const LocalSnapshotUnavailable();
    }

    final expected = _revision;
    final oldActive = _active;
    final oldPrevious = _previous;
    final keepCurrent = kind == SnapshotWrite.restore && _usable;
    var keep = switch (kind) {
      SnapshotWrite.save => oldPrevious,
      SnapshotWrite.restore => keepCurrent ? oldActive : oldPrevious,
      SnapshotWrite.undoRestore || SnapshotWrite.erase => null,
    };
    final legacy = switch (kind) {
      SnapshotWrite.save => _legacyPrevious,
      SnapshotWrite.restore => _legacyActive ?? _legacyPrevious,
      SnapshotWrite.undoRestore || SnapshotWrite.erase => null,
    };
    Iterable<Uint8List>? copy = legacy == null ? null : _legacyChunks(legacy);
    if (redactPlayerId != null && hasPrevious) {
      copy = BackupStream.chunks(
        (await loadPrevious()).withoutPlayer(redactPlayerId),
      );
      keep = null;
    }
    var snapshotConflict = false, receiptConflict = false;
    final saved = await runLocalTransaction<(_Segment, _Segment?, String)?>(
      [_store, _segments, if (changes.isNotEmpty) videoChangesStore],
      true,
      (tx, complete) {
        void write() {
          if (!writeSnapshot) {
            complete(null);
            return;
          }
          // Drop superseded generations in this transaction, freeing space.
          // Aborting restores both the old pointer and every old chunk.
          for (final segment in [oldActive, oldPrevious].nonNulls) {
            if (segment.id != keep?.id) {
              tx
                  .objectStore(_segments)
                  .delete(segment.range(0, segment.count - 1));
            }
          }
          void writeActive(_Segment? previous) {
            _Segment.write(tx, BackupStream.chunks(data), (active) {
              final pointer =
                  _segmentHeader +
                  jsonEncode({
                    'active': active.toJson(),
                    if (previous != null) 'previous': previous.toJson(),
                  });
              tx.objectStore(_store).put(pointer.toJS, _snapshotKey.toJS);
              complete((active, previous, pointer));
            });
          }

          if (copy case final chunks?) {
            _Segment.write(tx, chunks, writeActive);
          } else {
            writeActive(keep);
          }
        }

        _readRevision(tx, (actual) {
          if (actual != expected) {
            snapshotConflict = true;
            complete(null);
          } else if (changes.isEmpty) {
            write();
          } else {
            _acknowledgeChanges(tx, changes, (matches) {
              if (!matches) {
                receiptConflict = true;
                complete(null);
              } else {
                write();
              }
            });
          }
        });
      },
      timeout: const Duration(minutes: 3),
    );
    if (snapshotConflict) throw SnapshotConflict(await load());
    if (receiptConflict) throw const VideoChangesConflict();
    if (saved == null) return;
    final (active, previous, revision) = saved;
    _active = active;
    _previous = previous;
    _revision = revision;
    _legacyActive = _legacyPrevious = null;
    _known = _usable = _stored = true;
    _markSnapshot();
  }
}

// Read all expected receipts before deleting any of them. The same IDB
// transaction owns both stores, including the no-op snapshot case.
void _acknowledgeChanges(
  web.IDBTransaction tx,
  List<VideoChange> changes,
  void Function(bool) complete,
) {
  final store = tx.objectStore(videoChangesStore);
  final expected = changes.iterator;
  void next() {
    if (!expected.moveNext()) {
      for (final change in changes) {
        store.delete(change.id.toJS);
      }
      complete(true);
      return;
    }
    final change = expected.current;
    final key = change.id.toJS;
    final read = store.get(key);
    read.onsuccess = ((web.Event _) {
      try {
        final latest = decodeVideoChange(key, read.result);
        if (latest == null || !change.sameReceipt(latest)) {
          complete(false);
        } else {
          next();
        }
      } catch (_) {
        tx.abort();
      }
    }).toJS;
  }

  next();
}

Iterable<Uint8List> _legacyChunks(String json) => BackupStream.encodeChunks(
  (() sync* {
    for (var offset = 0; offset < json.length;) {
      var end = math.min(offset + 16 * 1024, json.length);
      if (end < json.length && (json.codeUnitAt(end - 1) & 0xfc00) == 0xd800) {
        end++;
      }
      yield json.substring(offset, end);
      offset = end;
    }
  })(),
);
