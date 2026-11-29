import 'dart:convert';

import '../domain/backup_limits.dart';
import '../domain/models.dart';
import 'backup_input.dart';
import 'platform.dart' as platform;

export 'backup_input.dart' show BackupSaveResult;

Future<FlipData?> readBackup({
  bool clipboard = false,
  required Future<bool> Function(int?) confirmLargeFile,
}) async {
  if (clipboard) {
    final text = await platform.pickBackup();
    return text == null
        ? null
        : BackupStream.read(Stream.value(utf8.encode(text)));
  }
  final file = await platform.pickBackupFile();
  if (file == null) return null;
  try {
    final size = file.byteLength;
    var largeApproved = size == null || size > BackupLimits.maxBytes;
    if (largeApproved && !await confirmLargeFile(size)) return null;

    Stream<List<int>> checkedBytes() async* {
      var read = 0;
      await for (final chunk in file.open()) {
        read += chunk.length;
        if (!largeApproved && read > BackupLimits.maxBytes) {
          if (!await confirmLargeFile(null)) throw const _ImportCancelled();
          largeApproved = true;
        }
        yield chunk;
      }
    }

    return await BackupStream.read(checkedBytes());
  } on _ImportCancelled {
    return null;
  } finally {
    await file.release?.call();
  }
}

class _ImportCancelled implements Exception {
  const _ImportCancelled();
}

Future<BackupSaveResult> writeBackup(FlipData data, String filename) =>
    platform.saveBackupFile(BackupStream.write(data), filename);
