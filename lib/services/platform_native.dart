import 'package:flutter/services.dart';

const _channel = MethodChannel('bottleflip/local');

Future<String?> loadSnapshot() => _channel.invokeMethod<String>('load');
Future<bool> saveSnapshot(String snapshot, String? expected) async =>
    await _channel.invokeMethod<bool>('save', {
      'snapshot': snapshot,
      'expected': expected,
    }) ??
    false;

const supportsBackupFiles = false;
Future<void> exportJson(String json, String filename) =>
    Clipboard.setData(ClipboardData(text: json));
Future<String?> pickBackup() async =>
    (await Clipboard.getData(Clipboard.kTextPlain))?.text;
