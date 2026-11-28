import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'backup_input.dart';
import 'snapshot.dart';

const _store = 'snapshots';
const _databaseVersion = 5;
const _snapshotKey = 'data';
const _storedMarker = 'bottleflip-had-snapshot';
const _timeout = Duration(seconds: 15);

enum _InvalidSnapshot { value }

Future<web.IDBDatabase>? _database;

Future<web.IDBDatabase> openLocalDatabase() async {
  final opening = _database ??= _openDatabase();
  try {
    return await opening;
  } catch (_) {
    if (identical(_database, opening)) _database = null;
    rethrow;
  }
}

Future<web.IDBDatabase> _openDatabase() {
  final done = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open('bottleflip', _databaseVersion);
  void fail(web.Event _) {
    if (!done.isCompleted) {
      done.completeError(StateError('Cannot open local storage'));
    }
  }

  final timer = Timer(_timeout, () {
    if (!done.isCompleted) {
      done.completeError(StateError('Local storage open timed out'));
    }
  });
  request.onupgradeneeded = ((web.Event _) {
    if (done.isCompleted) {
      request.transaction?.abort();
    } else {
      final database = request.result as web.IDBDatabase;
      // Upgrading in place leaves the exact snapshot and undo copy intact.
      // Earlier apps can no longer reopen this database for writing.
      if (!database.objectStoreNames.contains(_store)) {
        database.createObjectStore(_store);
      }
      final recordings = database.objectStoreNames.contains('recordings')
          ? request.transaction!.objectStore('recordings')
          : database.createObjectStore('recordings');
      if (!recordings.indexNames.contains('metadata')) {
        recordings.createIndex('metadata', 'info'.toJS);
      }
      for (final name in ['recordingParts', 'recordingDrafts']) {
        if (!database.objectStoreNames.contains(name)) {
          database.createObjectStore(name);
        }
      }
    }
  }).toJS;
  request.onsuccess = ((web.Event _) {
    final database = request.result as web.IDBDatabase;
    if (done.isCompleted) {
      database.close();
    } else {
      final opening = _database;
      void invalidate(web.Event _) {
        if (identical(_database, opening)) _database = null;
      }

      database.onclose = invalidate.toJS;
      database.onversionchange = ((web.Event event) {
        database.close();
        invalidate(event);
      }).toJS;
      done.complete(database);
    }
  }).toJS;
  request.onerror = fail.toJS;
  request.onblocked = ((web.Event _) {
    if (!done.isCompleted) {
      done.completeError(const LocalStorageUpgradeBlocked());
    }
  }).toJS;
  return done.future.whenComplete(timer.cancel);
}

Future<web.IDBTransaction> _transaction({required bool write}) async {
  for (var attempt = 0; ; attempt++) {
    final database = await openLocalDatabase();
    final opening = _database;
    try {
      return write
          ? database.transaction(
              _store.toJS,
              'readwrite',
              web.IDBTransactionOptions(durability: 'strict'),
            )
          : database.transaction(_store.toJS);
    } catch (_) {
      database.close();
      if (identical(_database, opening)) _database = null;
      if (attempt == 1) rethrow;
    }
  }
}

Object? _revision(JSAny? value) {
  return value.isA<JSString>()
      ? (value as JSString).toDart
      : _InvalidSnapshot.value;
}

bool _hadSnapshot() {
  try {
    return web.window.localStorage.getItem(_storedMarker) == '1';
  } catch (_) {
    return false;
  }
}

void _markSnapshot() {
  try {
    web.window.localStorage.setItem(_storedMarker, '1');
  } catch (_) {
    // IndexedDB is still usable when localStorage access is disabled.
  }
}

Future<T> _withSnapshot<T>(
  web.IDBTransaction transaction,
  T Function(Object? revision, web.IDBObjectStore store) action,
) {
  final store = transaction.objectStore(_store);
  final read = store.openCursor(_snapshotKey.toJS);
  final done = Completer<T>();
  late T output;
  void fail() {
    if (!done.isCompleted) {
      done.completeError(StateError('Local storage transaction failed'));
    }
  }

  final timer = Timer(_timeout, () {
    try {
      transaction.abort();
    } catch (_) {
      // The transaction may already have ended.
    }
    fail();
  });
  transaction.oncomplete = ((web.Event _) {
    if (!done.isCompleted) done.complete(output);
  }).toJS;
  transaction.onabort = ((web.Event _) => fail()).toJS;
  read.onsuccess = ((web.Event _) {
    try {
      final cursor = read.result;
      // A cursor distinguishes an absent key from a stored null, including
      // on Wasm where JS null and undefined both enter Dart as null.
      final revision = cursor.isUndefinedOrNull
          ? null
          : _revision((cursor as web.IDBCursorWithValue).value);
      output = action(revision, store);
    } catch (_) {
      fail();
      transaction.abort();
    }
  }).toJS;
  return done.future.whenComplete(timer.cancel);
}

Future<SnapshotRead> loadSnapshot() async {
  final revision = await _withSnapshot(
    await _transaction(write: false),
    (revision, _) => revision,
  );
  if (revision != null) _markSnapshot();
  return SnapshotRead(
    revision is String ? revision : null,
    revision,
    previouslyStored: revision != null || _hadSnapshot(),
  );
}

Future<bool> saveSnapshot(String snapshot, Object? expected) async {
  final saved = await _withSnapshot(await _transaction(write: true), (
    revision,
    store,
  ) {
    if (revision != expected) return false;
    store.put(snapshot.toJS, _snapshotKey.toJS);
    return true;
  });
  if (saved) _markSnapshot();
  return saved;
}

const supportsBackupFiles = true;
const supportsBackupClipboard = false;
const supportsPersistentStorage = true;

Future<bool?> persistentStorage({bool request = false}) async {
  try {
    final storage = web.window.navigator.storage;
    return (await (request ? storage.persist() : storage.persisted()).toDart)
        .toDart;
  } catch (_) {
    return null;
  }
}

Future<void> exportJson(String json, String filename) async {
  final blob = web.Blob(
    <JSAny>[json.toJS].toJS,
    web.BlobPropertyBag(type: 'application/json'),
  );
  _download(blob, filename);
}

Future<bool> saveBackupFile(Stream<List<int>> bytes, String filename) async {
  final parts = <JSAny>[
    await for (final chunk in bytes)
      (chunk is Uint8List ? chunk : Uint8List.fromList(chunk)).toJS,
  ];
  _download(
    web.Blob(parts.toJS, web.BlobPropertyBag(type: 'application/json')),
    filename,
  );
  return true;
}

void _download(web.Blob blob, String filename) {
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  web.document.body?.append(link);
  link.click();
  link.remove();
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
}

Future<String?> pickBackup() async => null;

Future<BackupInput?> pickBackupFile() {
  final done = Completer<BackupInput?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.json,application/json';
  input.onchange = ((web.Event _) {
    final file = input.files?.item(0);
    input.remove();
    if (!done.isCompleted) {
      done.complete(
        file == null ? null : BackupInput(file.size, () => _fileBytes(file)),
      );
    }
  }).toJS;
  input.oncancel = ((web.Event _) {
    input.remove();
    if (!done.isCompleted) done.complete(null);
  }).toJS;
  input.style.display = 'none';
  web.document.body?.append(input);
  input.click();
  return done.future;
}

Stream<List<int>> _fileBytes(web.File file) async* {
  const step = 64 * 1024;
  for (var start = 0; start < file.size; start += step) {
    final end = start + step < file.size ? start + step : file.size;
    final buffer = (await file.slice(start, end).arrayBuffer().toDart).toDart;
    yield buffer.asUint8List();
  }
}
