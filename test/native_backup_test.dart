import 'dart:io';
import 'dart:typed_data';

import 'package:bottleflip/services/backup_input.dart';
import 'package:bottleflip/services/platform_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bottleflip/backup');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'native export streams to its private directory and cleans up on cancel',
    () async {
      final root = await Directory('.dart_tool')
          .createTemp('native-backup-test-');
      addTearDown(() => root.delete(recursive: true));
      final parent = Directory('${root.path}/bottleflip-exports');
      final outside = await File('${root.path}/user-file')
          .writeAsString('keep');
      final chunks = [
        [1, 2],
        [3],
      ];
      final results = <bool?>[null, true];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'directory') return parent.path;
        expect(call.method, 'export');
        final file = File(call.arguments as String);
        expect(await file.readAsBytes(), [1, 2, 3]);
        expect(file.parent.parent.absolute.path, parent.absolute.path);
        return results.removeAt(0);
      });
      for (final expected in [
        BackupSaveResult.cancelled,
        BackupSaveResult.saved,
      ]) {
        expect(
          await saveBackupFile(
            Stream.fromIterable(chunks),
            'bottleflip-backup-test.json',
          ),
          expected,
        );
        expect(await parent.list().isEmpty, isTrue);
        expect(await outside.readAsString(), 'keep');
      }
    },
  );

  test('native import releases the streamed document after reading', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'open' => {'length': 3},
        'read' when calls.length == 2 => Uint8List.fromList([1, 2, 3]),
        _ => null,
      };
    });
    final source = (await pickBackupFile())!;
    expect(source.byteLength, 3);
    try {
      expect(await source.open().expand((chunk) => chunk).toList(), [1, 2, 3]);
    } finally {
      await source.release?.call();
    }
    expect(calls, ['open', 'read', 'read', 'close']);
  });
}
