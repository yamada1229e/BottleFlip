import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'backup_limits.dart';

part 'backup_stream.dart';
part 'journal.dart';
part 'measurement.dart';
part 'training.dart';

enum Outcome {
  upright,
  cap,
  miss,
  excluded,
  review;

  bool get isAttempt => this != excluded && this != review;
  bool get isSuccess => this == upright || this == cap;
}

enum CaptureMode {
  manual,
  automatic,
  offline,
  camera,
  ble,
  hybrid;

  bool get isLive => this == camera || this == ble || this == hybrid;
}

enum Notice {
  achievement,
  lowBattery,
  disconnected,
  synced,
  goal,
  schedule,
  match,
}

enum AppSound { achievement, victory }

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

  Outcome get demoOutcome {
    if (!isDemo) throw ArgumentError('Expected synthetic sensor data');
    if (peakG < 1.8 || rotations < 0.6) return Outcome.excluded;
    if (impactG < 2 || restMs < 350) return Outcome.miss;
    if (gravityZ >= 0.8) return Outcome.upright;
    if (gravityZ <= -0.8) return Outcome.cap;
    return Outcome.miss;
  }

  void validateMeasurements({bool enforceFrameLimit = true}) {
    // Broad sanity limits in g, degrees/second, turns and milliseconds.
    const maxDuration = 120000;
    if (!_within(peakG, 0, 256) ||
        !_within(impactG, 0, peakG) ||
        !_within(rotations, 0, 200) ||
        !_within(gravityZ, -1.5, 1.5) ||
        airtimeMs < 0 ||
        airtimeMs > maxDuration ||
        restMs < 0 ||
        restMs > maxDuration) {
      throw const FormatException('Invalid sensor measurement');
    }
    if (enforceFrameLimit) {
      _checkCount(frames.length, BackupLimits.maxFramesPerRecord);
    }
    var previous = -1;
    for (final frame in frames) {
      if (frame.ms <= previous ||
          frame.ms > maxDuration ||
          !_within(frame.ax, -256, 256) ||
          !_within(frame.ay, -256, 256) ||
          !_within(frame.az, -256, 256) ||
          !_within(frame.gx, -32000, 32000) ||
          !_within(frame.gy, -32000, 32000) ||
          !_within(frame.gz, -32000, 32000)) {
        throw const FormatException('Invalid sensor frame');
      }
      previous = frame.ms;
    }
    if (frames.isNotEmpty && airtimeMs > frames.last.ms - frames.first.ms) {
      throw const FormatException('Airtime exceeds sensor trace');
    }
  }

  factory SensorTrace.fromJson(
    Json json, {
    Iterable<SensorFrame>? decodedFrames,
  }) => SensorTrace(
    deviceId: _id(json['deviceId']),
    isDemo: json['demo'] as bool,
    peakG: _nonnegative(json['peakG']),
    airtimeMs: _nonnegativeInt(json['airtimeMs']),
    rotations: _nonnegative(json['rotations']),
    impactG: _nonnegative(json['impactG']),
    restMs: _nonnegativeInt(json['restMs']),
    gravityZ: _finite(json['gravityZ']),
    frames:
        decodedFrames ??
        (json['frames'] as List).map(
          (frame) => SensorFrame.fromJson(frame as List),
        ),
  );

  Json toJson({bool includeFrames = true}) => {
    'deviceId': deviceId,
    'demo': isDemo,
    'peakG': peakG,
    'airtimeMs': airtimeMs,
    'rotations': rotations,
    'impactG': impactG,
    'restMs': restMs,
    'gravityZ': gravityZ,
    if (includeFrames) 'frames': frames.map((frame) => frame.toJson()).toList(),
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
    this.evidence,
    this.bottleId,
    this.bottleName,
    this.waterMl,
    this.competitorId,
    this.turnElapsedMs,
    Iterable<Correction> corrections = const [],
  }) : corrections = List.unmodifiable(corrections);

  final String id, sessionId;
  final DateTime at;
  final String? playerId, engineVersion;
  final CaptureMode mode;
  final Outcome original;
  final SensorTrace? trace;
  final MeasurementEvidence? evidence;
  final String? bottleId, bottleName;
  final int? waterMl, turnElapsedMs;
  final String? competitorId;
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
    evidence: evidence,
    bottleId: bottleId,
    bottleName: bottleName,
    waterMl: waterMl,
    competitorId: competitorId,
    turnElapsedMs: turnElapsedMs,
    corrections: history,
  );

  factory FlipRecord.fromJson(
    Json json, {
    Iterable<Correction>? decodedCorrections,
    SensorTrace? decodedTrace,
  }) => FlipRecord(
    id: _id(json['id']),
    at: DateTime.parse(json['at'] as String),
    sessionId: _id(json['sessionId']),
    playerId: json['playerId'] == null ? null : _id(json['playerId']),
    mode: CaptureMode.values.byName(json['mode'] as String),
    original: Outcome.values.byName(json['original'] as String),
    engineVersion: json['engineVersion'] as String?,
    evidence: json['evidence'] == null
        ? null
        : MeasurementEvidence.fromJson(json['evidence'] as Json),
    bottleId: json['bottleId'] == null ? null : _id(json['bottleId']),
    bottleName: json['bottleName'] as String?,
    waterMl: json['waterMl'] as int?,
    competitorId: _optionalId(json['competitor']),
    turnElapsedMs: json['turnMs'] == null
        ? null
        : _intRange(json['turnMs'], 0, 24 * 60 * 60 * 1000),
    trace:
        decodedTrace ??
        (json['trace'] == null
            ? null
            : SensorTrace.fromJson(json['trace'] as Json)),
    corrections:
        decodedCorrections ??
        (json['corrections'] as List).map(
          (value) => Correction.fromJson(value as Json),
        ),
  );

  Json toJson({bool includeSeries = true}) => {
    'id': id,
    'at': at.toUtc().toIso8601String(),
    'sessionId': sessionId,
    'playerId': playerId,
    'mode': mode.name,
    'original': original.name,
    'engineVersion': engineVersion,
    if (evidence != null) 'evidence': evidence!.toJson(),
    if (bottleId != null) 'bottleId': bottleId,
    if (bottleName != null) 'bottleName': bottleName,
    if (waterMl != null) 'waterMl': waterMl,
    if (competitorId != null) 'competitor': competitorId,
    if (turnElapsedMs != null) 'turnMs': turnElapsedMs,
    if (includeSeries || trace == null) 'trace': trace?.toJson(),
    if (includeSeries)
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
    this.capturePreference = CapturePreference.automatic,
    this.sounds = const {},
    this.statisticsPeriod,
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
  final CapturePreference capturePreference;
  final Set<AppSound> sounds;
  final String? statisticsPeriod;

  Preferences copyWith({
    String? language,
    bool? dark,
    bool? autoReconnect,
    bool? autoSync,
    bool? demoEnabled,
    Set<Notice>? notices,
    CapturePreference? capturePreference,
    Set<AppSound>? sounds,
    String? statisticsPeriod,
  }) => Preferences(
    language: language ?? this.language,
    dark: dark ?? this.dark,
    autoReconnect: autoReconnect ?? this.autoReconnect,
    autoSync: autoSync ?? this.autoSync,
    demoEnabled: demoEnabled ?? this.demoEnabled,
    capturePreference: capturePreference ?? this.capturePreference,
    sounds: sounds == null ? this.sounds : Set.unmodifiable(sounds),
    statisticsPeriod: statisticsPeriod ?? this.statisticsPeriod,
    notices: notices == null ? this.notices : Set.unmodifiable(notices),
  );

  factory Preferences.fromJson(Json json) {
    final language = json['language'] as String;
    if (language != 'ja' && language != 'en') {
      throw const FormatException('Invalid language');
    }
    final period = json['statisticsPeriod'] as String?;
    if (period != null &&
        !const {'day', 'week', 'month', 'year', 'all'}.contains(period)) {
      throw const FormatException('Invalid statistics period');
    }
    final sounds = (json['sounds'] as List? ?? const [])
        .whereType<String>()
        .where((name) => AppSound.values.any((item) => item.name == name))
        .map(AppSound.values.byName)
        .toSet();
    return Preferences(
      language: language,
      statisticsPeriod: period,
      sounds: Set.unmodifiable(sounds),
      dark: json['dark'] as bool,
      autoReconnect: json['autoReconnect'] as bool,
      autoSync: json['autoSync'] as bool,
      demoEnabled: json['demoEnabled'] as bool,
      capturePreference: json['capturePreference'] == null
          ? CapturePreference.automatic
          : CapturePreference.values.byName(
              json['capturePreference'] as String,
            ),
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
    if (capturePreference != CapturePreference.automatic)
      'capturePreference': capturePreference.name,
    'sounds': sounds.map((sound) => sound.name).toList(),
    if (statisticsPeriod != null) 'statisticsPeriod': statisticsPeriod,
    'notices': notices.map((value) => value.name).toList(),
  };
}

class FlipData {
  FlipData({
    Iterable<Player> players = const [],
    Iterable<BottleProfile> bottles = const [],
    Iterable<FlipRecord> records = const [],
    Iterable<FlipRecord> pending = const [],
    Iterable<SessionLog> sessions = const [],
    this.journal = const ActivityJournal(),
    this.preferences = const Preferences(),
  }) : players = List.unmodifiable(players),
       bottles = List.unmodifiable(bottles),
       records = List.unmodifiable(records),
       pending = List.unmodifiable(pending),
       sessions = List.unmodifiable(sessions);

  static const formatVersion = 3;
  static bool supportsVersion(Object? version) =>
      version == 1 || version == 2 || version == formatVersion;

  int get archiveVersion {
    if (sessions.isNotEmpty ||
        !journal.isEmpty ||
        bottles.any((item) => item.photo != null) ||
        preferences.sounds.isNotEmpty ||
        preferences.statisticsPeriod != null ||
        preferences.notices.any((item) => item.index > Notice.synced.index) ||
        preferences.capturePreference != CapturePreference.automatic ||
        records.any(_needsV3) ||
        pending.any(_needsV3)) {
      return formatVersion;
    }
    return bottles.isNotEmpty || records.any(_isNew) || pending.any(_isNew)
        ? 2
        : 1;
  }

  static bool _needsV3(FlipRecord record) =>
      record.competitorId != null ||
      record.turnElapsedMs != null ||
      record.evidence?.reason == ReviewReason.interrupted;
  static bool _isNew(FlipRecord record) =>
      record.mode.isLive ||
      record.evidence != null ||
      record.bottleId != null ||
      record.bottleName != null ||
      record.waterMl != null ||
      record.original == Outcome.review ||
      record.corrections.any((item) => item.outcome == Outcome.review);

  final List<Player> players;
  final List<BottleProfile> bottles;
  final List<FlipRecord> records;
  final List<FlipRecord> pending;
  final List<SessionLog> sessions;
  final ActivityJournal journal;
  final Preferences preferences;

  FlipData copyWith({
    Iterable<Player>? players,
    Iterable<BottleProfile>? bottles,
    Iterable<FlipRecord>? records,
    Iterable<FlipRecord>? pending,
    Iterable<SessionLog>? sessions,
    ActivityJournal? journal,
    Preferences? preferences,
  }) => FlipData(
    players: players ?? this.players,
    bottles: bottles ?? this.bottles,
    records: records ?? this.records,
    pending: pending ?? this.pending,
    sessions: sessions ?? this.sessions,
    journal: journal ?? this.journal,
    preferences: preferences ?? this.preferences,
  );

  FlipData withoutPlayer(String id) {
    FlipRecord disassociate(FlipRecord row) =>
        row.playerId == id ? row.assign(null) : row;
    return copyWith(
      players: players.where((player) => player.id != id),
      records: records.map(disassociate),
      pending: pending.map(disassociate),
      sessions: sessions.map(
        (session) => session.withoutPlayers((player) => player == id),
      ),
      journal: journal.copyWith(
        layouts: journal.layouts.where((row) => row.playerId != id),
        goals: journal.goals.where((row) => row.playerId != id),
        hits: journal.hits.where((row) => row.playerId != id),
        schedules: journal.schedules.where((row) => row.playerId != id),
        announcements: journal.announcements.where((row) => row.playerId != id),
        videos: journal.videos.map(
          (row) => row.playerId == id
              ? VideoCredit(row.id, row.at, null, row.clip)
              : row,
        ),
      ),
    );
  }

  static FlipData decode(String source) {
    try {
      return _decode(source, importing: true);
    } on TypeError {
      throw const FormatException('Invalid backup field type');
    } on ArgumentError {
      throw const FormatException('Invalid backup field value');
    }
  }

  // Snapshots already written by v0.1.0 can exceed the new import limits.
  static FlipData decodeStored(String source) =>
      _decode(source, importing: false);

  static FlipData _decode(String source, {required bool importing}) {
    BackupLimits.inspect(source, importing: importing);
    final json = jsonDecode(source) as Json;
    if (json['format'] != 'bottleflip' || !supportsVersion(json['version'])) {
      throw const FormatException('Unsupported backup version');
    }
    final playerItems = json['players'] as List;
    final recordItems = json['records'] as List;
    final pendingItems = json['pending'] as List;
    if (importing) {
      _checkCount(playerItems.length, BackupLimits.maxPlayers);
      _checkCount(
        recordItems.length + pendingItems.length,
        BackupLimits.maxRecords,
      );
      _checkCount(
        (json['preferences']['notices'] as List).length,
        Notice.values.length,
      );
    }
    final players = <String, Player>{};
    for (final value in playerItems) {
      final player = Player.fromJson(value as Json);
      if (importing) _checkIdLength(player.id);
      players.putIfAbsent(player.id, () => player);
    }
    final seen = <String>{};
    final budget = _RecordBudget();
    List<FlipRecord> parseRecords(List<dynamic> items) => [
      for (final item in items)
        if ((importing
                ? budget.parse(item as Json)
                : FlipRecord.fromJson(item as Json))
            case final record when seen.add(record.id))
          players.containsKey(record.playerId) ? record : record.assign(null),
    ];
    return FlipData(
      players: players.values,
      bottles: _readBottles(json['bottles'] as List? ?? const []),
      records: parseRecords(recordItems),
      pending: parseRecords(pendingItems),
      sessions: _uniqueSessions(
        (json['sessions'] as List? ?? const []).map(
          (value) =>
              SessionLog.fromJson(value as Json)
                  .withoutPlayers((id) => !players.containsKey(id)),
        ),
      ),
      journal: ActivityJournal.fromJson(json),
      preferences: Preferences.fromJson(json['preferences'] as Json),
    );
  }

  String encode({bool pretty = false}) {
    final json = {
      'format': 'bottleflip',
      'version': archiveVersion,
      if (bottles.isNotEmpty)
        'bottles': bottles.map((bottle) => bottle.toJson()).toList(),
      'players': players.map((value) => value.toJson()).toList(),
      'records': records.map((value) => value.toJson()).toList(),
      'pending': pending.map((value) => value.toJson()).toList(),
      if (sessions.isNotEmpty)
        'sessions': sessions.map((value) => value.toJson()).toList(),
      for (final entry in journal.fields.entries)
        entry.key: entry.value.toList(),
      'preferences': preferences.toJson(),
    };
    return (pretty ? const JsonEncoder.withIndent('  ') : const JsonEncoder())
        .convert(json);
  }
}

List<SessionLog> _uniqueSessions(Iterable<SessionLog> items) {
  final ids = <String>{};
  return [
    for (final item in items)
      if (ids.add(item.id))
        item
      else
        throw const FormatException('Duplicate session'),
  ];
}

List<BottleProfile> _readBottles(List<dynamic> values) {
  final bottles = <String, BottleProfile>{};
  for (final value in values) {
    final bottle = BottleProfile.fromJson(value as Json);
    if (bottles.containsKey(bottle.id)) {
      throw const FormatException('Duplicate bottle');
    }
    bottles[bottle.id] = bottle;
  }
  return bottles.values.toList();
}

class _RecordBudget {
  int _frames = 0;
  int _corrections = 0;

  FlipRecord parse(Json json) {
    final corrections = json['corrections'] as List;
    _checkCount(corrections.length, BackupLimits.maxCorrectionsPerRecord);
    _checkCount(
      _corrections += corrections.length,
      BackupLimits.maxCorrections,
    );
    final trace = json['trace'] as Json?;
    if (trace != null) {
      final frames = trace['frames'] as List;
      _checkCount(frames.length, BackupLimits.maxFramesPerRecord);
      _checkCount(_frames += frames.length, BackupLimits.maxFrames);
    }
    _checkDate(json['at'] as String);
    for (final correction in corrections) {
      _checkDate((correction as Json)['at'] as String);
    }
    final record = FlipRecord.fromJson(json);
    record._validateImported();
    return record;
  }
}

extension on FlipRecord {
  void _validateImported({bool enforceFrameLimit = true}) {
    _checkIdLength(id);
    _checkIdLength(sessionId);
    _checkIdLength(playerId);
    _checkIdLength(engineVersion);
    _checkIdLength(bottleId);
    if ((bottleName?.length ?? 0) > 80 ||
        (waterMl != null && (waterMl! < 0 || waterMl! > 100000))) {
      throw const FormatException('Invalid bottle metadata');
    }
    final measurements = trace;
    if (measurements != null) {
      _checkIdLength(measurements.deviceId);
      measurements.validateMeasurements(enforceFrameLimit: enforceFrameLimit);
      if (engineVersion == 'demo-1' &&
          (!measurements.isDemo || measurements.demoOutcome != original)) {
        throw const FormatException('Inconsistent demo judgment');
      }
    }
  }
}

void _checkCount(int count, int limit) {
  if (count > limit) {
    throw const BackupLimitException('Backup has too many entries');
  }
}

void _checkIdLength(String? value) {
  if (value != null && value.length > 256) {
    throw const BackupLimitException('Backup identifier is too long');
  }
}

final _timestamp = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$',
);

void _checkDate(String value) {
  final match = value.length <= 32 ? _timestamp.firstMatch(value) : null;
  if (match == null) throw const FormatException('Invalid timestamp');
  int part(int index) => int.parse(match[index]!);
  final year = part(1);
  final month = part(2);
  final day = part(3);
  if (month < 1 ||
      month > 12 ||
      day < 1 ||
      day > DateTime.utc(year, month + 1, 0).day ||
      part(4) > 23 ||
      part(5) > 59 ||
      part(6) > 59) {
    throw const FormatException('Invalid timestamp');
  }
}

bool _within(double value, double lower, double upper) =>
    value.isFinite && value >= lower && value <= upper;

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
