part of 'models.dart';

enum CapturePreference {
  automatic,
  camera,
  ble,
  hybrid;

  CaptureMode? resolve({required bool cameraReady, required bool bleReady}) =>
      switch (this) {
        automatic =>
          cameraReady && bleReady
              ? CaptureMode.hybrid
              : cameraReady
              ? CaptureMode.camera
              : bleReady
              ? CaptureMode.ble
              : null,
        camera => cameraReady ? CaptureMode.camera : null,
        ble => bleReady ? CaptureMode.ble : null,
        hybrid => cameraReady && bleReady ? CaptureMode.hybrid : null,
      };

  bool get allowsCamera => this != ble;
}

enum SessionKind { free, attempts, time, successes, streak, versus, custom }

enum MatchRule { attempts, timeAttack, timeLimit, streak, cap, points, custom }

enum SessionEnd { completed, stopped, interrupted }

class SessionPlan {
  const SessionPlan({
    this.kind = SessionKind.free,
    this.attempts = 10,
    this.seconds = 60,
    this.successes = 5,
    this.streak = 3,
    this.rule = MatchRule.attempts,
    this.uprightPoints = 1,
    this.capPoints = 3,
    this.pointGoal = 12,
  });
  final SessionKind kind;
  final int attempts, seconds, successes, streak;
  final MatchRule rule;
  final int uprightPoints, capPoints, pointGoal;

  bool get competitive => kind == SessionKind.versus;
  bool get timed =>
      competitive &&
      (rule == MatchRule.timeAttack || rule == MatchRule.timeLimit);

  factory SessionPlan.fromJson(Json json) => SessionPlan(
    kind: SessionKind.values.byName(json['kind'] as String),
    rule: MatchRule.values.byName(json['rule'] as String),
    attempts: _intRange(json['attempts'], 1, 500),
    seconds: _intRange(json['seconds'], 5, 3600),
    successes: _intRange(json['successes'], 1, 500),
    streak: _intRange(json['streak'], 1, 500),
    uprightPoints: _intRange(json['upright'], 0, 100),
    capPoints: _intRange(json['cap'], 0, 100),
    pointGoal: json['pointsGoal'] == null
        ? 12
        : _intRange(json['pointsGoal'], 1, 50000),
  );

  Json toJson() => {
    'kind': kind.name,
    'rule': rule.name,
    'attempts': attempts,
    'seconds': seconds,
    'successes': successes,
    'streak': streak,
    'upright': uprightPoints,
    'cap': capPoints,
    if (rule == MatchRule.custom) 'pointsGoal': pointGoal,
  };
}

class Competitor {
  const Competitor(
    this.id,
    this.name,
    this.color, {
    this.playerId,
    this.anonymous = false,
  });
  final String id, name;
  final int color;
  final String? playerId;
  final bool anonymous;

  Competitor anonymized() =>
      Competitor(id, 'Deleted player', color, anonymous: true);

  factory Competitor.fromJson(Json json) => Competitor(
    _id(json['id']),
    _text(json['name'], 32),
    _intRange(json['color'], 0, 7),
    playerId: _optionalId(json['player']),
    anonymous: json['anonymous'] as bool? ?? false,
  );

  Json toJson() => {
    'id': id,
    'name': name,
    'color': color,
    'player': playerId,
    if (anonymous) 'anonymous': true,
  };
}

class CaptureChange {
  const CaptureChange(this.at, this.mode);
  final DateTime at;
  final CaptureMode? mode;

  factory CaptureChange.fromJson(Json json) {
    final value = json['mode'] as String?;
    final mode = value == null ? null : CaptureMode.values.byName(value);
    if (mode != null && !mode.isLive) {
      throw const FormatException('Invalid capture mode');
    }
    return CaptureChange(_archiveDate(json['at']), mode);
  }

  Json toJson() => {'at': at.toUtc().toIso8601String(), 'mode': mode?.name};
}

class SessionLog {
  SessionLog({
    required this.id,
    required this.started,
    required this.plan,
    required this.preference,
    this.playerId,
    this.bottleId,
    this.waterMl,
    this.ended,
    this.end,
    this.elapsedMs = 0,
    Iterable<CaptureChange> changes = const [],
    Iterable<Competitor> competitors = const [],
    Iterable<String> forfeits = const [],
  }) : changes = List.unmodifiable(changes),
       competitors = List.unmodifiable(competitors),
       forfeits = Set.unmodifiable(forfeits);

  final String id;
  final DateTime started;
  final DateTime? ended;
  final SessionEnd? end;
  final int elapsedMs;
  final SessionPlan plan;
  final CapturePreference preference;
  final String? playerId, bottleId;
  final int? waterMl;
  final List<CaptureChange> changes;
  final List<Competitor> competitors;
  final Set<String> forfeits;

  SessionLog copyWith({
    DateTime? ended,
    SessionEnd? end,
    int? elapsedMs,
    Iterable<CaptureChange>? changes,
    Iterable<String>? forfeits,
  }) => SessionLog(
    id: id,
    started: started,
    plan: plan,
    preference: preference,
    playerId: playerId,
    bottleId: bottleId,
    waterMl: waterMl,
    ended: ended ?? this.ended,
    end: end ?? this.end,
    elapsedMs: elapsedMs ?? this.elapsedMs,
    changes: changes ?? this.changes,
    competitors: competitors,
    forfeits: forfeits ?? this.forfeits,
  );

  SessionLog withoutPlayers(bool Function(String id) removed) {
    bool matches(String? id) => id != null && removed(id);
    if (!matches(playerId) &&
        !competitors.any((member) => matches(member.playerId))) {
      return this;
    }
    return SessionLog(
      id: id,
      started: started,
      plan: plan,
      preference: preference,
      playerId: matches(playerId) ? null : playerId,
      bottleId: bottleId,
      waterMl: waterMl,
      ended: ended,
      end: end,
      elapsedMs: elapsedMs,
      changes: changes,
      forfeits: forfeits,
      competitors: [
        for (final member in competitors)
          matches(member.playerId) ? member.anonymized() : member,
      ],
    );
  }

  factory SessionLog.fromJson(Json json) {
    final started = _archiveDate(json['start']);
    final ended = json['end'] == null ? null : _archiveDate(json['end']);
    final end = json['reason'] == null
        ? null
        : SessionEnd.values.byName(json['reason'] as String);
    if ((ended == null) != (end == null) ||
        ended != null && ended.isBefore(started)) {
      throw const FormatException('Invalid session end');
    }
    final plan = SessionPlan.fromJson(json['plan'] as Json);
    final competitors = _boundedList(
      json['competitors'],
      8,
    ).map((value) => Competitor.fromJson(value as Json)).toList();
    final ids = competitors.map((member) => member.id).toSet();
    final players = competitors
        .map((member) => member.playerId)
        .nonNulls
        .toList();
    if ((plan.competitive ? competitors.length < 2 : competitors.isNotEmpty) ||
        ids.length != competitors.length ||
        players.toSet().length != players.length) {
      throw const FormatException('Invalid competitors');
    }
    final forfeits = _boundedList(json['forfeits'], 8).map(_id).toList();
    if (forfeits.any((id) => !ids.contains(id))) {
      throw const FormatException('Invalid forfeits');
    }
    final changes = <CaptureChange>[];
    var last = started;
    for (final value in _boundedList(json['changes'], 1024)) {
      final change = CaptureChange.fromJson(value as Json);
      if (change.at.isBefore(last) ||
          ended != null && change.at.isAfter(ended)) {
        throw const FormatException('Invalid capture timeline');
      }
      last = change.at;
      changes.add(change);
    }
    return SessionLog(
      id: _id(json['id']),
      started: started,
      ended: ended,
      end: end,
      elapsedMs: _intRange(json['elapsed'], 0, 24 * 60 * 60 * 1000),
      plan: plan,
      competitors: competitors,
      forfeits: forfeits,
      changes: changes,
      preference: CapturePreference.values.byName(json['preference'] as String),
      playerId: _optionalId(json['player']),
      bottleId: _optionalId(json['bottle']),
      waterMl: json['water'] == null
          ? null
          : _intRange(json['water'], 0, 100000),
    );
  }

  Json toJson() => {
    'id': id,
    'start': started.toUtc().toIso8601String(),
    'end': ended?.toUtc().toIso8601String(),
    'reason': end?.name,
    'elapsed': elapsedMs,
    'plan': plan.toJson(),
    'preference': preference.name,
    'player': playerId,
    'bottle': bottleId,
    'water': waterMl,
    'competitors': competitors.map((member) => member.toJson()).toList(),
    'forfeits': forfeits.toList(),
    'changes': changes.map((change) => change.toJson()).toList(),
  };
}

int _intRange(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) {
    throw const FormatException('Integer outside valid range');
  }
  return value;
}

String _text(Object? value, int max) {
  if (value is! String || value.trim().isEmpty || value.length > max) {
    throw const FormatException('Invalid text');
  }
  return value.trim();
}

DateTime _archiveDate(Object? value) {
  if (value is! String) throw const FormatException('Invalid date');
  _checkDate(value);
  return DateTime.parse(value);
}

List<dynamic> _boundedList(Object? value, int max) {
  if (value is! List || value.length > max) {
    throw const FormatException('Invalid array length');
  }
  return value;
}

String? _optionalId(Object? value) {
  if (value == null) return null;
  final identifier = _id(value);
  _checkIdLength(identifier);
  return identifier;
}
