import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../domain/models.dart';
import 'backup_input.dart';
import 'snapshot.dart';
import 'storage.dart';

import 'capture_ports.dart' show VideoChange;
import 'video_change_web.dart';

part 'storage_web.dart';

const _store = 'snapshots';
const _databaseVersion = 7;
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
      if (!recordings.indexNames.contains('partsOwner')) {
        recordings.createIndex('partsOwner', 'partsId'.toJS);
      }
      final owners = database.objectStoreNames.contains('recordingOwners')
          ? request.transaction!.objectStore('recordingOwners')
          : database.createObjectStore('recordingOwners');
      if (!owners.indexNames.contains('recording')) {
        owners.createIndex(
          'recording',
          'recording'.toJS,
          web.IDBIndexParameters(unique: true),
        );
      }
      for (final name in [
        'recordingParts',
        'recordingDrafts',
        _segments,
        videoChangesStore,
      ]) {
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

Future<T> runLocalTransaction<T>(
  List<String> names,
  bool write,
  void Function(web.IDBTransaction, void Function(T)) start, {
  Duration timeout = _timeout,
}) async {
  final stores = names.map((name) => name.toJS).toList().toJS;
  final db = await openLocalDatabase();
  web.IDBTransaction transaction;
  try {
    transaction = _startTransaction(db, stores, write);
  } catch (_) {
    db.close();
    _database = null;
    transaction = _startTransaction(await openLocalDatabase(), stores, write);
  }
  final done = Completer<T>();
  late T value;
  var supplied = false;
  final timer = Timer(timeout, () {
    try {
      transaction.abort();
    } catch (_) {}
    if (!done.isCompleted) {
      done.completeError(StateError('Local storage transaction timed out'));
    }
  });
  transaction.onabort = ((web.Event _) {
    if (!done.isCompleted) {
      done.completeError(StateError('Local storage transaction failed'));
    }
  }).toJS;
  transaction.oncomplete = ((web.Event _) {
    if (done.isCompleted) return;
    if (supplied) {
      done.complete(value);
    } else {
      done.completeError(StateError('Missing local transaction result'));
    }
  }).toJS;
  try {
    start(transaction, (result) {
      supplied = true;
      value = result;
    });
  } catch (_) {
    transaction.abort();
  }
  return done.future.whenComplete(timer.cancel);
}

web.IDBTransaction _startTransaction(
  web.IDBDatabase db,
  JSArray<JSString> stores,
  bool write,
) => write
    ? db.transaction(
        stores,
        'readwrite',
        web.IDBTransactionOptions(durability: 'strict'),
      )
    : db.transaction(stores);

void _readRevision(web.IDBTransaction tx, void Function(Object?) use) {
  final read = tx.objectStore(_store).openCursor(_snapshotKey.toJS);
  read.onsuccess = ((web.Event _) {
    try {
      final cursor = read.result;
      if (cursor.isUndefinedOrNull) {
        use(null);
        return;
      }
      final value = (cursor as web.IDBCursorWithValue).value;
      use(
        value.isA<JSString>()
            ? (value as JSString).toDart
            : _InvalidSnapshot.value,
      );
    } catch (_) {
      tx.abort();
    }
  }).toJS;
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
    // IndexedDB remains usable when access to localStorage is disabled.
  }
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

@JS('window.showSaveFilePicker')
external JSPromise<web.FileSystemFileHandle> _showSaveFilePicker(
  JSObject options,
);

JSUint8Array _jsBytes(List<int> bytes) =>
    (bytes is Uint8List ? bytes : Uint8List.fromList(bytes)).toJS;

Future<BackupSaveResult> saveBackupFile(
  Stream<List<int>> bytes,
  String filename,
) async {
  if (web.window.isSecureContext &&
      web.window
          .getProperty<JSAny?>('showSaveFilePicker'.toJS)
          .isA<JSFunction>()) {
    final web.FileSystemFileHandle file;
    try {
      file = await _showSaveFilePicker(
        {'suggestedName': filename}.jsify()! as JSObject,
      ).toDart;
    } catch (error) {
      if (error.toString().contains('AbortError')) {
        return BackupSaveResult.cancelled;
      }
      rethrow;
    }
    final stream = await file.createWritable().toDart;
    try {
      await for (final chunk in bytes) {
        await stream.write(_jsBytes(chunk)).toDart;
      }
      await stream.close().toDart;
    } catch (_) {
      try {
        await stream.abort().toDart;
      } catch (_) {}
      rethrow;
    }
    return BackupSaveResult.saved;
  }
  final parts = <JSAny>[await for (final chunk in bytes) _jsBytes(chunk)];
  _download(
    web.Blob(parts.toJS, web.BlobPropertyBag(type: 'application/json')),
    filename,
  );
  return BackupSaveResult.downloadStarted;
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
