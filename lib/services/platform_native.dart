import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/backup_limits.dart';
import 'backup_input.dart';
import 'snapshot.dart';
import 'storage.dart';

FlipStore createFlipStore() =>
    LocalFlipStore(read: loadSnapshot, persist: saveSnapshot);

const _channel = MethodChannel('bottleflip/local');
const _documents = MethodChannel('bottleflip/backup');

Future<SnapshotRead> loadSnapshot() async {
  final bytes = await _channel.invokeMethod<Uint8List>('load');
  if (bytes == null) return const SnapshotRead(null, null);
  try {
    final value = utf8.decode(bytes);
    final hasBom =
        bytes.length >= 3 &&
        bytes[0] == 0xef &&
        bytes[1] == 0xbb &&
        bytes[2] == 0xbf;
    return SnapshotRead(value, hasBom ? bytes : value);
  } on FormatException {
    return SnapshotRead(null, bytes);
  }
}

Future<bool> saveSnapshot(String snapshot, Object? expected) async =>
    await _channel.invokeMethod<bool>('save', {
      'snapshot': snapshot,
      'expected': expected,
    }) ??
    false;

const supportsBackupFiles = false; // Feedback logs still use the clipboard.
const supportsBackupClipboard = true;
const supportsPersistentStorage = false;
Future<bool?> persistentStorage({bool request = false}) async => null;

Future<void> exportJson(String json, String filename) =>
    Clipboard.setData(ClipboardData(text: json));

Future<BackupSaveResult> saveBackupFile(
  Stream<List<int>> bytes,
  String filename,
) async {
  final path = await _documents.invokeMethod<String>('directory');
  if (path == null) throw StateError('Backup directory missing');
  final parent = await Directory(path).create(recursive: true);
  await _removeAbandonedExports(parent);
  final directory = await parent.createTemp('bottleflip-export-');
  try {
    final file = File('${directory.path}/$filename');
    final output = file.openWrite();
    try {
      await output.addStream(bytes);
    } finally {
      await output.close();
    }
    final saved = await _documents.invokeMethod<bool>('export', file.path);
    return saved == true ? BackupSaveResult.saved : BackupSaveResult.cancelled;
  } finally {
    await directory.delete(recursive: true);
  }
}

Future<void> _removeAbandonedExports(Directory parent) async {
  final cutoff = DateTime.now().subtract(const Duration(days: 1));
  await for (final entry in parent.list(followLinks: false)) {
    if (entry is! Directory) continue;
    final name = entry.uri.pathSegments.where((part) => part.isNotEmpty).last;
    if (!RegExp(r'^bottleflip-export-[a-zA-Z0-9]+$').hasMatch(name)) continue;
    try {
      if ((await entry.stat()).modified.isBefore(cutoff)) {
        // Only remove files produced by the export flow inside this directory.
        final files = await entry.list(followLinks: false).toList();
        if (files.every(
          (file) =>
              file is File &&
              file.uri.pathSegments.last.startsWith('bottleflip-backup-') &&
              file.uri.pathSegments.last.endsWith('.json'),
        )) {
          for (final file in files) {
            await file.delete();
          }
          await entry.delete();
        }
      }
    } on FileSystemException {
      // Retry next time if the provider was still using the file.
    }
  }
}

Future<BackupInput?> pickBackupFile() async {
  final picked = await _documents.invokeMapMethod<String, Object?>('open');
  if (picked == null) return null;
  return BackupInput(
    picked['length'] as int?,
    _readDocument,
    release: () => _documents.invokeMethod<void>('close'),
  );
}

Stream<List<int>> _readDocument() async* {
  while (true) {
    final chunk = await _documents.invokeMethod<Uint8List>('read');
    if (chunk == null) return;
    yield chunk;
  }
}

Future<String?> pickBackup() async {
  try {
    return await _channel.invokeMethod<String>(
      'pickBackup',
      BackupLimits.maxBytes,
    );
  } on PlatformException catch (error) {
    if (error.code == 'backup_limit') {
      throw const BackupLimitException('Backup exceeds 32 MiB');
    }
    rethrow;
  }
}
