import 'dart:convert';

enum Outcome {
  upright,
  cap,
  miss,
  excluded;

  bool get isSuccess => this == upright || this == cap;
}

enum CaptureMode { manual, automatic, offline }

enum Notice { achievement, lowBattery, disconnected, synced }

typedef Json = Map<String, dynamic>;

class Player {
  const Player(this.id, this.name, this.avatar, this.color);

  final String id;
  final String name;
  final int avatar;
  final int color;

  factory Player.fromJson(Json json) {
    final name = (json['name'] as String).trim();
    final avatar = json['avatar'] as int;
    final color = json['color'] as int;
    if (name.isEmpty ||
        name.length > 32 ||
        avatar < 0 ||
        avatar >= 6 ||
        color < 0 ||
        color >= 6) {
      throw const FormatException('Invalid player');
    }
    return Player(_id(json['id']), name, avatar, color);
  }

  Json toJson() => {'id': id, 'name': name, 'avatar': avatar, 'color': color};
}

class SensorFrame {
  const SensorFrame(
    this.ms,
    this.ax,
    this.ay,
    this.az,
    this.gx,
    this.gy,
    this.gz,
  );

  final int ms;
  final double ax, ay, az, gx, gy, gz;

  factory SensorFrame.fromJson(List<dynamic> values) {
    if (values.length != 7) throw const FormatException('Invalid sensor frame');
    return SensorFrame(
      _nonnegativeInt(values[0]),
      _finite(values[1]),
      _finite(values[2]),
      _finite(values[3]),
      _finite(values[4]),
      _finite(values[5]),
      _finite(values[6]),
    );
  }

  List<num> toJson() => [ms, ax, ay, az, gx, gy, gz];
}

class SensorTrace {
  SensorTrace({
    required this.deviceId,
    required this.isDemo,
    required this.peakG,
    required this.airtimeMs,
    required this.rotations,
    required this.impactG,
    required this.restMs,
    required this.gravityZ,
    required Iterable<SensorFrame> frames,
  }) : frames = List.unmodifiable(frames);

  final String deviceId;
  final bool isDemo;
  final double peakG, rotations, impactG, gravityZ;
  final int airtimeMs, restMs;
  final List<SensorFrame> frames;

  factory SensorTrace.fromJson(Json json) => SensorTrace(
    deviceId: _id(json['deviceId']),
    isDemo: json['demo'] as bool,
    peakG: _nonnegative(json['peakG']),
    airtimeMs: _nonnegativeInt(json['airtimeMs']),
    rotations: _nonnegative(json['rotations']),
    impactG: _nonnegative(json['impactG']),
    restMs: _nonnegativeInt(json['restMs']),
    gravityZ: _finite(json['gravityZ']),
    frames: (json['frames'] as List).map(
      (frame) => SensorFrame.fromJson(frame as List),
    ),
  );

  Json toJson() => {
    'deviceId': deviceId,
    'demo': isDemo,
    'peakG': peakG,
    'airtimeMs': airtimeMs,
    'rotations': rotations,
    'impactG': impactG,
    'restMs': restMs,
    'gravityZ': gravityZ,
    'frames': frames.map((frame) => frame.toJson()).toList(),
  };
}

class Correction {
  const Correction(this.outcome, this.at);

  final Outcome outcome;
  final DateTime at;

  factory Correction.fromJson(Json json) => Correction(
    Outcome.values.byName(json['outcome'] as String),
    DateTime.parse(json['at'] as String),
  );

  Json toJson() => {
    'outcome': outcome.name,
    'at': at.toUtc().toIso8601String(),
  };
}

class FlipRecord {
  FlipRecord({
    required this.id,
    required this.at,
    required this.sessionId,
    required this.playerId,
    required this.mode,
    required this.original,
    this.engineVersion,
    this.trace,
    Iterable<Correction> corrections = const [],
  }) : corrections = List.unmodifiable(corrections);

  final String id, sessionId;
  final DateTime at;
  final String? playerId, engineVersion;
  final CaptureMode mode;
  final Outcome original;
  final SensorTrace? trace;
  final List<Correction> corrections;

  Outcome get outcome =>
      corrections.isEmpty ? original : corrections.last.outcome;

  FlipRecord assign(String? playerId) => _copy(playerId, corrections);

  FlipRecord correct(Outcome result, DateTime now) => result == outcome
      ? this
      : _copy(playerId, [...corrections, Correction(result, now)]);

  FlipRecord _copy(String? player, List<Correction> history) => FlipRecord(
    id: id,
    at: at,
    sessionId: sessionId,
    playerId: player,
    mode: mode,
    original: original,
    engineVersion: engineVersion,
    trace: trace,
    corrections: history,
  );

  factory FlipRecord.fromJson(Json json) => FlipRecord(
    id: _id(json['id']),
    at: DateTime.parse(json['at'] as String),
    sessionId: _id(json['sessionId']),
    playerId: json['playerId'] == null ? null : _id(json['playerId']),
    mode: CaptureMode.values.byName(json['mode'] as String),
    original: Outcome.values.byName(json['original'] as String),
    engineVersion: json['engineVersion'] as String?,
    trace: json['trace'] == null
        ? null
        : SensorTrace.fromJson(json['trace'] as Json),
    corrections: (json['corrections'] as List).map(
      (value) => Correction.fromJson(value as Json),
    ),
  );

  Json toJson() => {
    'id': id,
    'at': at.toUtc().toIso8601String(),
    'sessionId': sessionId,
    'playerId': playerId,
    'mode': mode.name,
    'original': original.name,
    'engineVersion': engineVersion,
    'trace': trace?.toJson(),
    'corrections': corrections.map((value) => value.toJson()).toList(),
  };
}

class Preferences {
  const Preferences({
    this.language = 'ja',
    this.dark = true,
    this.autoReconnect = true,
    this.autoSync = true,
    this.demoEnabled = false,
    this.notices = const {
      Notice.achievement,
      Notice.lowBattery,
      Notice.disconnected,
      Notice.synced,
    },
  });

  final String language;
  final bool dark, autoReconnect, autoSync, demoEnabled;
  final Set<Notice> notices;

  Preferences copyWith({
    String? language,
    bool? dark,
    bool? autoReconnect,
    bool? autoSync,
    bool? demoEnabled,
    Set<Notice>? notices,
  }) => Preferences(
    language: language ?? this.language,
    dark: dark ?? this.dark,
    autoReconnect: autoReconnect ?? this.autoReconnect,
    autoSync: autoSync ?? this.autoSync,
    demoEnabled: demoEnabled ?? this.demoEnabled,
    notices: notices == null ? this.notices : Set.unmodifiable(notices),
  );

  factory Preferences.fromJson(Json json) {
    final language = json['language'] as String;
    if (language != 'ja' && language != 'en') {
      throw const FormatException('Invalid language');
    }
    return Preferences(
      language: language,
      dark: json['dark'] as bool,
      autoReconnect: json['autoReconnect'] as bool,
      autoSync: json['autoSync'] as bool,
      demoEnabled: json['demoEnabled'] as bool,
      notices: Set.unmodifiable(
        (json['notices'] as List).map(
          (value) => Notice.values.byName(value as String),
        ),
      ),
    );
  }

  Json toJson() => {
    'language': language,
    'dark': dark,
    'autoReconnect': autoReconnect,
    'autoSync': autoSync,
    'demoEnabled': demoEnabled,
    'sounds': const <String>[], // Retain the v1 backup field for older readers.
    'notices': notices.map((value) => value.name).toList(),
  };
}

class FlipData {
  FlipData({
    Iterable<Player> players = const [],
    Iterable<FlipRecord> records = const [],
    Iterable<FlipRecord> pending = const [],
    this.preferences = const Preferences(),
  }) : players = List.unmodifiable(players),
       records = List.unmodifiable(records),
       pending = List.unmodifiable(pending);

  static const formatVersion = 1;

  final List<Player> players;
  final List<FlipRecord> records;
  final List<FlipRecord> pending;
  final Preferences preferences;

  FlipData copyWith({
    Iterable<Player>? players,
    Iterable<FlipRecord>? records,
    Iterable<FlipRecord>? pending,
    Preferences? preferences,
  }) => FlipData(
    players: players ?? this.players,
    records: records ?? this.records,
    pending: pending ?? this.pending,
    preferences: preferences ?? this.preferences,
  );

  static FlipData decode(String source) {
    final json = jsonDecode(source) as Json;
    if (json['format'] != 'bottleflip' || json['version'] != formatVersion) {
      throw const FormatException('Unsupported backup version');
    }
    final players = <String, Player>{};
    for (final value in json['players'] as List) {
      final player = Player.fromJson(value as Json);
      players.putIfAbsent(player.id, () => player);
    }
    final seen = <String>{};
    List<FlipRecord> parseRecords(List<dynamic> items) => [
      for (final item in items)
        if (FlipRecord.fromJson(item as Json) case final record
            when seen.add(record.id))
          players.containsKey(record.playerId) ? record : record.assign(null),
    ];
    return FlipData(
      players: players.values,
      records: parseRecords(json['records'] as List),
      pending: parseRecords(json['pending'] as List),
      preferences: Preferences.fromJson(json['preferences'] as Json),
    );
  }

  String encode({bool pretty = false}) {
    final json = {
      'format': 'bottleflip',
      'version': formatVersion,
      'players': players.map((value) => value.toJson()).toList(),
      'records': records.map((value) => value.toJson()).toList(),
      'pending': pending.map((value) => value.toJson()).toList(),
      'preferences': preferences.toJson(),
    };
    return (pretty ? const JsonEncoder.withIndent('  ') : const JsonEncoder())
        .convert(json);
  }
}

String _id(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Invalid ID');
  }
  return value;
}

double _finite(Object? value) {
  if (value is! num || !value.isFinite) {
    throw const FormatException('Invalid number');
  }
  return value.toDouble();
}

double _nonnegative(Object? value) {
  final result = _finite(value);
  if (result < 0) throw const FormatException('Negative measurement');
  return result;
}

int _nonnegativeInt(Object? value) {
  if (value is! int || value < 0) throw const FormatException('Invalid time');
  return value;
}
