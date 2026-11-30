import 'dart:convert';
import 'dart:js_interop';

import '../domain/models.dart';
import 'capture_ports.dart';

const videoChangesStore = 'videoChanges';

VideoChange? decodeVideoChange(JSAny? key, JSAny? raw) {
  if (!key.isA<JSString>() || !raw.isA<JSString>()) return null;
  try {
    final id = (key as JSString).toDart;
    final text = (raw as JSString).toDart;
    if (id.isEmpty || id.length > 256 || text.length > 4096) return null;
    final json = jsonDecode(text) as Json;
    final version = json['version'] as String;
    if (version.isEmpty || version.length > 64) return null;
    final fields = json['credit'];
    final credit = fields == null ? null : VideoCredit.fromJson(fields as Json);
    if (credit != null && credit.id != id) return null;
    return VideoChange(id, version, credit);
  } catch (_) {
    return null;
  }
}
