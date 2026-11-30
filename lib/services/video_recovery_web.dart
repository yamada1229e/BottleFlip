part of 'video_web.dart';

const _mediaOwnershipStores = [
  recordingStore,
  _draftStore,
  _partsStore,
  _ownersStore,
  videoChangesStore,
];

class _DamagedMedia {
  const _DamagedMedia(this.key, this.signature, this.draft);
  final JSAny key;
  final Object signature;
  final bool draft;
}

JSObject? _mediaObject(JSAny? value) =>
    value.isA<JSObject>() ? value as JSObject : null;

Object _mediaSignature(JSAny? value) {
  final row = _mediaObject(value);
  final media = row?.getProperty<JSAny?>('blob'.toJS) ?? value;
  final blob = media.isA<web.Blob>() ? media as web.Blob : null;
  final count = row?.getProperty<JSAny?>('partCount'.toJS);
  return (
    _keyString(value),
    _keyString(row?.getProperty<JSAny?>('info'.toJS)),
    _keyString(row?.getProperty<JSAny?>('partsId'.toJS)),
    count.isA<JSNumber>() ? (count as JSNumber).toDartDouble : null,
    blob?.size,
    blob?.type,
  );
}

VideoProblem _damagedMedia(JSAny key, JSAny? raw, {required bool draft}) =>
    VideoProblem(
      _keyString(key),
      draft: draft,
      storageReference: _DamagedMedia(key, _mediaSignature(raw), draft),
    );

void _readDamaged(
  web.IDBTransaction tx,
  VideoProblem problem,
  void Function(JSAny key, JSAny? raw) use,
) {
  final reference = problem.storageReference;
  if (reference is! _DamagedMedia || reference.draft != problem.draft) {
    throw const CaptureException(CaptureIssue.invalidData);
  }
  final store = tx.objectStore(problem.draft ? _draftStore : recordingStore);
  final request = store.openCursor(reference.key);
  request.onsuccess = ((web.Event _) {
    try {
      if (request.result.isUndefinedOrNull) {
        throw StateError('Media no longer exists');
      }
      final cursor = request.result as web.IDBCursorWithValue;
      if (_mediaSignature(cursor.value) != reference.signature) {
        throw StateError('Media changed; refresh the catalog');
      }
      use(cursor.primaryKey!, cursor.value);
    } catch (_) {
      tx.abort();
    }
  }).toJS;
}

void _withFinalizedParts(
  web.IDBTransaction tx,
  String id,
  String? fallback,
  void Function(String?) use, {
  bool deleting = false,
}) {
  final request = tx
      .objectStore(_ownersStore)
      .index('recording')
      .getKey(id.toJS);
  request.onsuccess = ((web.Event _) {
    try {
      final verified = _keyString(request.result);
      final partsId = verified ?? fallback;
      if (partsId == null || !partsId.startsWith(_draftPrefix)) {
        use(null);
        return;
      }
      _readMediaValue(tx.objectStore(_draftStore), partsId.toJS, (draft) {
        if (!draft.isUndefinedOrNull) {
          use(null);
        } else if (verified != null && !deleting) {
          use(verified);
        } else {
          // A schema-6 recording has no owner row. Keep its parts if
          // another row still references them or a new owner claims them.
          _readPartOwner(tx, partsId, (owner) {
            if (verified == null && owner != null) {
              use(null);
              return;
            }
            _withRecordingReferences(tx, partsId, (references) {
              final ours =
                  references.length == 1 && _keyString(references.single) == id;
              use(
                ours || verified != null && references.isEmpty ? partsId : null,
              );
            });
          });
        }
      });
    } catch (_) {
      tx.abort();
    }
  }).toJS;
}

void _withDraftParts(
  web.IDBTransaction tx,
  String id,
  void Function(_PartOwner?, bool) use,
) {
  _readPartOwner(tx, id, (owner) {
    _withRecordingReferences(tx, id, (references) {
      use(owner, owner?.recording == null && references.isEmpty);
    });
  });
}

void _removeDraft(
  web.IDBTransaction tx,
  JSAny key, {
  required bool damaged,
  required void Function(void) finish,
}) {
  final id = _keyString(key);
  if (id == null || !id.startsWith(_draftPrefix)) {
    if (!damaged) throw StateError('Invalid draft key');
    tx.objectStore(_draftStore).delete(key);
    finish(null);
    return;
  }
  _withDraftParts(tx, id, (owner, exclusive) {
    if (!exclusive || owner != null && !_staleAt(owner.touched)) {
      throw StateError('Draft is active or ownership changed');
    }
    _eraseDraft(tx, id);
    finish(null);
  });
}

void _removeRecording(
  web.IDBTransaction tx,
  JSAny key,
  JSAny? raw,
  void Function(void) finish,
) {
  final id = _keyString(key);
  final row = _mediaObject(raw);
  final partsId = _keyString(row?.getProperty<JSAny?>('partsId'.toJS));
  void remove() {
    tx.objectStore(recordingStore).delete(key);
    if (id != null) _writeVideoChange(tx, id, null);
    finish(null);
  }

  if (id == null) {
    remove();
    return;
  }
  _withFinalizedParts(tx, id, partsId, (owned) {
    if (owned != null) _eraseParts(tx, owned);
    remove();
  }, deleting: true);
}

Future<void> _deleteDamaged(VideoProblem problem) => _mediaTransaction<void>(
  _mediaOwnershipStores,
  true,
  (tx, finish) => _readDamaged(tx, problem, (key, raw) {
    if (problem.draft) {
      _removeDraft(tx, key, damaged: true, finish: finish);
    } else {
      _removeRecording(tx, key, raw, finish);
    }
  }),
);

Future<void> _downloadDamaged(VideoProblem problem) async {
  final blob = await _mediaTransaction<web.Blob?>(
    [recordingStore, _draftStore, _partsStore, _ownersStore],
    false,
    (tx, finish) => _readDamaged(tx, problem, (key, raw) {
      final id = _keyString(key);
      if (problem.draft) {
        if (id == null || !id.startsWith(_draftPrefix)) {
          finish(null);
          return;
        }
        _withDraftParts(tx, id, (owner, exclusive) {
          if (exclusive && (owner == null || _staleAt(owner.touched))) {
            _rawParts(tx, id, finish);
          } else {
            finish(null);
          }
        });
        return;
      }
      final row = _mediaObject(raw);
      final media = row?.getProperty<JSAny?>('blob'.toJS);
      final direct = media ?? raw;
      if (direct.isA<web.Blob>()) {
        finish(direct as web.Blob);
        return;
      }
      final partsId = _keyString(row?.getProperty<JSAny?>('partsId'.toJS));
      if (id == null) {
        finish(null);
        return;
      }
      _withFinalizedParts(tx, id, partsId, (owned) {
        if (owned != null) {
          _rawParts(tx, owned, finish);
        } else {
          finish(null);
        }
      });
    }),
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
