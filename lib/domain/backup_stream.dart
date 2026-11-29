part of 'models.dart';

/// Uses the original JSON schema. Long arrays are written and parsed a row
/// at a time, including the series within each record.
abstract final class BackupStream {
  static Stream<List<int>> write(FlipData data) =>
      Stream.fromIterable(chunks(data));

  static Iterable<Uint8List> chunks(FlipData data) =>
      encodeChunks(_writeData(data));

  static Iterable<Uint8List> encodeChunks(Iterable<String> pieces) sync* {
    const chunkSize = 64 * 1024;
    var chunk = Uint8List(chunkSize);
    var used = 0;
    for (final piece in pieces) {
      final bytes = utf8.encode(piece);
      for (var start = 0; start < bytes.length;) {
        final count = math.min(chunkSize - used, bytes.length - start);
        chunk.setRange(used, used + count, bytes, start);
        used += count;
        start += count;
        if (used == chunkSize) {
          yield chunk;
          chunk = Uint8List(chunkSize);
          used = 0;
        }
      }
    }
    if (used != 0) yield Uint8List.sublistView(chunk, 0, used);
  }

  static Iterable<String> _writeData(FlipData data) => _object(
    {
      'format': 'bottleflip',
      'version': data.archiveVersion,
      'preferences': data.preferences.toJson(),
    },
    {
      'players': _array(
        data.players,
        (player) => [jsonEncode(player.toJson())],
      ),
      if (data.bottles.isNotEmpty)
        'bottles': _array(
          data.bottles,
          (bottle) => [jsonEncode(bottle.toJson())],
        ),
      for (final item in data.journal.fields.entries)
        item.key: _array(item.value, (row) => [jsonEncode(row)]),
      if (data.sessions.isNotEmpty)
        'sessions': _array(
          data.sessions,
          (item) => [jsonEncode(item.toJson())],
        ),
      'records': _array(data.records, _record),
      'pending': _array(data.pending, _record),
    },
  );

  static Iterable<String> _record(FlipRecord record) =>
      _object(record.toJson(includeSeries: false), {
        if (record.trace case final trace?)
          'trace': _object(trace.toJson(includeFrames: false), {
            'frames': _array(
              trace.frames,
              (frame) => [jsonEncode(frame.toJson())],
            ),
          }),
        'corrections': _array(
          record.corrections,
          (correction) => [jsonEncode(correction.toJson())],
        ),
      });

  static Iterable<String> _object(
    Json fields,
    Map<String, Iterable<String>> series,
  ) sync* {
    yield '{';
    var comma = false;
    for (final key in {...fields.keys, ...series.keys}) {
      if (comma) yield ',';
      comma = true;
      yield jsonEncode(key);
      yield ':';
      yield* series[key] ?? [jsonEncode(fields[key])];
    }
    yield '}';
  }

  static Iterable<String> _array<T>(
    Iterable<T> items,
    Iterable<String> Function(T) encode,
  ) sync* {
    yield '[';
    var comma = false;
    for (final item in items) {
      if (comma) yield ',';
      comma = true;
      yield* encode(item);
    }
    yield ']';
  }

  static Future<FlipData> read(
    Stream<List<int>> bytes, {
    bool stored = false,
  }) async {
    final input = _BackupJsonInput(utf8.decoder.bind(bytes));
    // IDs and names repeated for every attempt can share one string.
    final textPool = <String, String>{};
    String shareText(String value) =>
        textPool[value] ??
        (textPool.length < 4096 ? textPool[value] = value : value);
    try {
      final players = <String, Player>{};
      final bottles = <String, BottleProfile>{};
      final records = <FlipRecord>[];
      final pending = <FlipRecord>[];
      final sessions = <SessionLog>[];
      final journal = <String, List<Json>>{};
      final seen = <String>{};
      Preferences? preferences;
      var format = false;
      var version = false;
      var hasPlayers = false;
      var hasRecords = false;
      var hasPending = false;
      await input.object((key) async {
        switch (key) {
          case 'format':
            format = await input.value() == 'bottleflip';
            if (!format) {
              throw const FormatException('Unsupported backup format');
            }
          case 'version':
            version = FlipData.supportsVersion(await input.value());
            if (!version) {
              throw const FormatException('Unsupported backup version');
            }
          case 'preferences':
            final json = await input.value() as Json;
            if (!stored) {
              _checkCount(
                (json['notices'] as List).length,
                Notice.values.length,
              );
            }
            preferences = Preferences.fromJson(json);
          case 'players':
            hasPlayers = true;
            await input.array(() async {
              final player = Player.fromJson(await input.value() as Json);
              if (!stored) _checkIdLength(player.id);
              players.putIfAbsent(player.id, () => player);
            });
          case 'bottles':
            await input.array(() async {
              final bottle = BottleProfile.fromJson(
                await input.value() as Json,
              );
              if (bottles.containsKey(bottle.id)) {
                throw const FormatException('Duplicate bottle');
              }
              bottles[bottle.id] = bottle;
            });
          case 'sessions':
            await input.array(() async {
              sessions.add(SessionLog.fromJson(await input.value() as Json));
            });
          case 'records':
            hasRecords = true;
            await input.array(
              () async =>
                  records.add(await _readRecord(input, shareText, stored)),
            );
          case 'pending':
            hasPending = true;
            await input.array(
              () async =>
                  pending.add(await _readRecord(input, shareText, stored)),
            );
          case _ when ActivityJournal.sections.contains(key):
            final rows = <Json>[];
            await input.array(
              () async => rows.add(await input.value() as Json),
            );
            journal[key] = rows;
          default:
            await input.value();
        }
      });
      await input.finish();
      if (!format ||
          !version ||
          !hasPlayers ||
          !hasRecords ||
          !hasPending ||
          preferences == null) {
        throw const FormatException('Incomplete BottleFlip backup');
      }
      // v1 readers give stored records precedence over pending IDs regardless
      // of the property order in the JSON document.
      List<FlipRecord> normalize(List<FlipRecord> items) {
        items.retainWhere((record) => seen.add(record.id));
        for (var i = 0; i < items.length; i++) {
          final record = items[i];
          if (record.playerId != null &&
              !players.containsKey(record.playerId)) {
            items[i] = record.assign(null);
          }
        }
        return items;
      }

      return FlipData(
        players: players.values,
        bottles: bottles.values,
        records: normalize(records),
        pending: normalize(pending),
        sessions: _uniqueSessions(
          sessions.map(
            (session) =>
                session.withoutPlayers((id) => !players.containsKey(id)),
          ),
        ),
        journal: ActivityJournal.fromJson(journal),
        preferences: preferences!,
      );
    } on TypeError {
      throw const FormatException('Invalid backup field type');
    } on ArgumentError {
      throw const FormatException('Invalid backup field value');
    } finally {
      await input.close();
    }
  }

  static Future<FlipRecord> _readRecord(
    _BackupJsonInput input,
    String Function(String) shareText,
    bool stored,
  ) async {
    final fields = <String, dynamic>{};
    final corrections = <Correction>[];
    SensorTrace? trace;
    var hasCorrections = false;
    await input.object((key) async {
      switch (key) {
        case 'trace':
          if (await input.consumeNull()) return;
          final meta = <String, dynamic>{};
          final frames = <SensorFrame>[];
          var hasFrames = false;
          await input.object((key) async {
            if (key == 'frames') {
              hasFrames = true;
              await input.array(() async {
                frames.add(SensorFrame.fromJson(await input.value() as List));
              });
            } else {
              meta[key] = await input.value();
            }
          });
          if (!hasFrames) throw const FormatException('Missing trace frames');
          trace = SensorTrace.fromJson(meta, decodedFrames: frames);
        case 'corrections':
          hasCorrections = true;
          await input.array(() async {
            final json = await input.value() as Json;
            if (!stored) _checkDate(json['at'] as String);
            corrections.add(Correction.fromJson(json));
          });
        case 'sessionId':
        case 'playerId':
        case 'engineVersion':
        case 'bottleId':
        case 'bottleName':
          final value = await input.value();
          fields[key] = value is String && value.length <= 256
              ? shareText(value)
              : value;
        case 'id':
        case 'at':
        case 'mode':
        case 'original':
        case 'evidence':
        case 'waterMl':
        case 'competitor':
        case 'turnMs':
          fields[key] = await input.value();
        default:
          await input.value();
      }
    });
    if (!hasCorrections) throw const FormatException('Missing corrections');
    if (!stored) _checkDate(fields['at'] as String);
    final record = FlipRecord.fromJson(
      fields,
      decodedCorrections: corrections,
      decodedTrace: trace,
    );
    if (!stored) record._validateImported(enforceFrameLimit: false);
    return record;
  }
}

/// Small JSON values still go through dart:convert. The archive arrays are
/// walked structurally so their combined size does not dictate parser memory.
class _BackupJsonInput {
  _BackupJsonInput(Stream<String> chunks) : _chunks = StreamIterator(chunks);

  static const _maxValueUnits = 1024 * 1024;
  final StreamIterator<String> _chunks;
  String _chunk = '';
  int _offset = 0;
  int _rows = 0;

  Future<bool> _fill() async {
    while (_offset >= _chunk.length) {
      if (!await _chunks.moveNext()) return false;
      _chunk = _chunks.current;
      _offset = 0;
    }
    return true;
  }

  static bool _space(int unit) =>
      unit == 32 || unit == 10 || unit == 13 || unit == 9;

  Future<int?> _peek() async {
    while (await _fill()) {
      while (_offset < _chunk.length) {
        final unit = _chunk.codeUnitAt(_offset);
        if (!_space(unit)) return unit;
        _offset++;
      }
    }
    return null;
  }

  Future<bool> _take(int unit) async {
    if (await _peek() != unit) return false;
    _offset++;
    return true;
  }

  Future<void> _expect(int unit) async {
    if (!await _take(unit)) throw const FormatException('Invalid backup JSON');
  }

  Future<bool> consumeNull() async {
    if (await _peek() != 110) return false; // n
    if (await value() != null) {
      throw const FormatException('Invalid null value');
    }
    return true;
  }

  Future<void> array(Future<void> Function() row) async {
    await _expect(91); // [
    if (await _take(93)) return;
    do {
      await row();
      // Buffered streams can resolve many microtasks without painting.
      if (++_rows % 2048 == 0) await Future<void>.delayed(Duration.zero);
    } while (await _take(44));
    await _expect(93); // ]
  }

  Future<void> object(Future<void> Function(String) field) async {
    final keys = <String>{};
    await _expect(123); // {
    if (await _take(125)) return;
    do {
      final key = await value();
      if (key is! String ||
          key.length > 256 ||
          keys.length >= 64 ||
          !keys.add(key)) {
        throw const FormatException('Invalid or duplicate backup field');
      }
      await _expect(58); // :
      await field(key);
    } while (await _take(44));
    await _expect(125); // }
  }

  Future<Object?> value() async {
    if (await _peek() == null) throw const FormatException('Truncated backup');
    final token = StringBuffer();
    var depth = 0;
    var quoted = false;
    var escaped = false;
    var end = false;
    while (!end && await _fill()) {
      final start = _offset;
      while (_offset < _chunk.length) {
        final unit = _chunk.codeUnitAt(_offset);
        if (quoted) {
          if (escaped) {
            escaped = false;
          } else if (unit == 92) {
            escaped = true;
          } else if (unit == 34) {
            quoted = false;
          }
        } else if (unit == 34) {
          quoted = true;
        } else if (unit == 91 || unit == 123) {
          if (++depth > BackupLimits.maxDepth - 5) {
            throw const BackupLimitException(
              'Backup value is nested too deeply',
            );
          }
        } else if (depth == 0 &&
            (unit == 44 ||
                unit == 58 ||
                unit == 93 ||
                unit == 125 ||
                _space(unit))) {
          end = true;
          break;
        } else if (unit == 93 || unit == 125) {
          depth--;
        }
        _offset++;
        if (token.length + _offset - start > _maxValueUnits) {
          throw const BackupLimitException('One backup value is too large');
        }
      }
      token.write(_chunk.substring(start, _offset));
    }
    return jsonDecode(token.toString());
  }

  Future<void> finish() async {
    if (await _peek() != null) {
      throw const FormatException('Unexpected trailing backup data');
    }
  }

  Future<void> close() => _chunks.cancel();
}
