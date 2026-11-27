import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

const _store = 'snapshots';
Future<web.IDBDatabase>? _database;

Future<web.IDBDatabase> _connection() async {
  try {
    return await (_database ??= _openDatabase());
  } catch (_) {
    _database = null;
    rethrow;
  }
}

Future<web.IDBDatabase> _openDatabase() {
  final done = Completer<web.IDBDatabase>();
  final request = web.window.indexedDB.open('bottleflip', 1);
  request.onupgradeneeded = ((web.Event _) {
    (request.result as web.IDBDatabase).createObjectStore(_store);
  }).toJS;
  request.onsuccess = ((web.Event _) {
    if (done.isCompleted) {
      (request.result as web.IDBDatabase).close();
    } else {
      final database = request.result as web.IDBDatabase;
      database.onversionchange = ((web.Event _) {
        database.close();
        _database = null;
      }).toJS;
      done.complete(database);
    }
  }).toJS;
  void fail(web.Event _) {
    if (!done.isCompleted) {
      done.completeError(StateError('Cannot open local storage'));
    }
  }

  request.onerror = fail.toJS;
  request.onblocked = fail.toJS;
  return done.future;
}

Future<String?> loadSnapshot() async {
  final database = await _connection();
  final request = database
      .transaction(_store.toJS)
      .objectStore(_store)
      .get('data'.toJS);
  final done = Completer<String?>();
  request.onsuccess = ((web.Event _) {
    done.complete((request.result as JSString?)?.toDart);
  }).toJS;
  request.onerror = ((web.Event _) {
    done.completeError(StateError('Cannot read local storage'));
  }).toJS;
  return done.future;
}

Future<bool> saveSnapshot(String snapshot, String? expected) async {
  final database = await _connection();
  final transaction = database.transaction(_store.toJS, 'readwrite');
  final store = transaction.objectStore(_store);
  final done = Completer<bool>();
  var matches = false;
  transaction.oncomplete = ((web.Event _) => done.complete(matches)).toJS;
  transaction.onabort = ((web.Event _) {
    done.completeError(StateError('Cannot save to local storage'));
  }).toJS;
  final read = store.get('data'.toJS);
  read.onsuccess = ((web.Event _) {
    matches = (read.result as JSString?)?.toDart == expected;
    if (matches) store.put(snapshot.toJS, 'data'.toJS);
  }).toJS;
  return done.future;
}

const supportsBackupFiles = true;

Future<void> exportJson(String json, String filename) async {
  final blob = web.Blob(
    <JSAny>[json.toJS].toJS,
    web.BlobPropertyBag(type: 'application/json'),
  );
  final url = web.URL.createObjectURL(blob);
  final link = web.HTMLAnchorElement()
    ..href = url
    ..download = filename;
  web.document.body?.append(link);
  link.click();
  link.remove();
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
}

Future<String?> pickBackup() {
  final done = Completer<String?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = '.json,application/json';
  input.onchange = ((web.Event _) async {
    try {
      final file = input.files?.item(0);
      done.complete(file == null ? null : (await file.text().toDart).toDart);
    } catch (error, stack) {
      done.completeError(error, stack);
    } finally {
      input.remove();
    }
  }).toJS;
  input.oncancel = ((web.Event _) {
    input.remove();
    done.complete(null);
  }).toJS;
  input.style.display = 'none';
  web.document.body?.append(input);
  input.click();
  return done.future;
}
