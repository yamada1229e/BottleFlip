part of 'models.dart';

enum MeasurementSource { camera, ble }

enum ReviewReason {
  lowConfidence,
  disagreement,
  missingSource,
  lostTracking,
  interrupted,
}

class MeasurementRules {
  const MeasurementRules({
    this.minConfidence = .72,
    this.stableMs = 550,
    this.launchG = 1.9,
    this.cameraWeight = .55,
  });

  final double minConfidence, launchG, cameraWeight;
  final int stableMs;

  static const defaults = MeasurementRules();

  factory MeasurementRules.fromJson(Json json) {
    final confidence = _finite(json['minConfidence']);
    final launch = _finite(json['launchG']);
    final weight = _finite(json['cameraWeight']);
    final stable = json['stableMs'] as int;
    if (!_within(confidence, .60, .90) ||
        !_within(launch, 1.5, 2.8) ||
        !_within(weight, .35, .65) ||
        stable < 350 ||
        stable > 1000) {
      throw const FormatException('Invalid measurement settings');
    }
    return MeasurementRules(
      minConfidence: confidence,
      stableMs: stable,
      launchG: launch,
      cameraWeight: weight,
    );
  }

  Json toJson() => {
    'minConfidence': minConfidence,
    'stableMs': stableMs,
    'launchG': launchG,
    'cameraWeight': cameraWeight,
  };
}

class SourceReading {
  const SourceReading({
    required this.id,
    required this.source,
    required this.startMs,
    required this.endMs,
    required this.outcome,
    required this.confidence,
    this.stableMs,
  });

  final String id;
  final MeasurementSource source;
  final int startMs, endMs;
  final int? stableMs;
  final Outcome outcome;
  final double confidence;

  bool get isValid =>
      id.isNotEmpty &&
      id.length <= 256 &&
      startMs >= 0 &&
      endMs >= startMs &&
      endMs - startMs <= 120000 &&
      _within(confidence, 0, 1) &&
      (stableMs == null || stableMs! >= 0 && stableMs! <= 120000);

  factory SourceReading.fromJson(Json json) {
    final reading = SourceReading(
      id: _id(json['id']),
      source: MeasurementSource.values.byName(json['source'] as String),
      startMs: json['startMs'] as int,
      endMs: json['endMs'] as int,
      outcome: Outcome.values.byName(json['outcome'] as String),
      confidence: _finite(json['confidence']),
      stableMs: json['stableMs'] as int?,
    );
    if (!reading.isValid) throw const FormatException('Invalid source reading');
    return reading;
  }

  Json toJson() => {
    'id': id,
    'source': source.name,
    'startMs': startMs,
    'endMs': endMs,
    'outcome': outcome.name,
    'confidence': confidence,
    'stableMs': stableMs,
  };
}

class MeasurementEvidence {
  MeasurementEvidence({
    required this.rules,
    required Iterable<SourceReading> readings,
    this.reason,
  }) : readings = List.unmodifiable(readings);

  final MeasurementRules rules;
  final List<SourceReading> readings;
  final ReviewReason? reason;

  factory MeasurementEvidence.fromJson(Json json) {
    final items = json['readings'] as List;
    if (items.isEmpty || items.length > 2) {
      throw const FormatException('Invalid evidence count');
    }
    final readings = items
        .map((item) => SourceReading.fromJson(item as Json))
        .toList();
    if (readings.map((item) => item.source).toSet().length != readings.length) {
      throw const FormatException('Duplicate measurement source');
    }
    return MeasurementEvidence(
      rules: MeasurementRules.fromJson(json['rules'] as Json),
      readings: readings,
      reason: json['reason'] == null
          ? null
          : ReviewReason.values.byName(json['reason'] as String),
    );
  }

  Json toJson() => {
    'rules': rules.toJson(),
    'readings': readings.map((reading) => reading.toJson()).toList(),
    'reason': reason?.name,
  };
}

bool validBarcode(String code) {
  if (!RegExp(r'^(?:[0-9]{8}|[0-9]{13})$').hasMatch(code)) return false;
  var sum = 0;
  for (var i = 0; i < code.length - 1; i++) {
    sum += (code.codeUnitAt(i) - 48) * ((code.length - 2 - i).isEven ? 3 : 1);
  }
  return (10 - sum % 10) % 10 == code.codeUnitAt(code.length - 1) - 48;
}

class RuleChange {
  const RuleChange(this.at, this.before, this.after, this.samples);
  final DateTime at;
  final MeasurementRules before, after;
  final int samples;

  factory RuleChange.fromJson(Json json) {
    final samples = json['samples'] as int;
    if (samples < 0 || samples > 100) {
      throw const FormatException('Invalid sample count');
    }
    return RuleChange(
      DateTime.parse(json['at'] as String),
      MeasurementRules.fromJson(json['before'] as Json),
      MeasurementRules.fromJson(json['after'] as Json),
      samples,
    );
  }

  Json toJson() => {
    'at': at.toUtc().toIso8601String(),
    'before': before.toJson(),
    'after': after.toJson(),
    'samples': samples,
  };
}

bool boundedJpeg(List<int> bytes, int maxSide) {
  if (bytes.length < 15 ||
      bytes[0] != 0xff ||
      bytes[1] != 0xd8 ||
      bytes[bytes.length - 2] != 0xff ||
      bytes.last != 0xd9) {
    return false;
  }
  var position = 2;
  bool foundFrame = false;
  while (position + 3 < bytes.length) {
    if (bytes[position++] != 0xff) return false;
    final marker = bytes[position++];
    final length = bytes[position] * 256 + bytes[position + 1];
    if (length < 2 || position + length > bytes.length) return false;
    if (marker == 0xda) return foundFrame;
    if (marker == 0xc0 || marker == 0xc2) {
      if (foundFrame || length < 8 || bytes[position + 2] != 8) return false;
      final height = bytes[position + 3] * 256 + bytes[position + 4];
      final width = bytes[position + 5] * 256 + bytes[position + 6];
      if (height < 1 || height > maxSide || width < 1 || width > maxSide) {
        return false;
      }
      foundFrame = true;
    } else if (marker >= 0xc0 &&
        marker <= 0xcf &&
        marker != 0xc4 &&
        marker != 0xcc) {
      return false;
    }
    position += length;
  }
  return false;
}

class BottleProfile {
  BottleProfile({
    required this.id,
    required this.name,
    this.barcode,
    this.maker = '',
    this.capacityMl,
    this.photo,
    this.favorite = false,
    this.autoTune = false,
    this.rules = MeasurementRules.defaults,
    Iterable<RuleChange> changes = const [],
  }) : changes = List.unmodifiable(changes);

  final String id, name, maker;
  final String? barcode, photo;
  final int? capacityMl;
  final bool favorite, autoTune;
  final MeasurementRules rules;
  final List<RuleChange> changes;

  BottleProfile copyWith({
    bool? favorite,
    bool? autoTune,
    MeasurementRules? rules,
    Iterable<RuleChange>? changes,
  }) => BottleProfile(
    id: id,
    name: name,
    barcode: barcode,
    maker: maker,
    capacityMl: capacityMl,
    photo: photo,
    favorite: favorite ?? this.favorite,
    autoTune: autoTune ?? this.autoTune,
    rules: rules ?? this.rules,
    changes: changes ?? this.changes,
  );

  factory BottleProfile.fromJson(Json json) {
    final id = _id(json['id']);
    final name = (json['name'] as String).trim();
    final maker = (json['maker'] as String).trim();
    final code = json['barcode'] as String?;
    final capacity = json['capacityMl'] as int?;
    final photo = json['photo'] as String?;
    if (photo != null) {
      if (photo.length > 60000) throw const FormatException('Photo too large');
      if (!boundedJpeg(base64Decode(photo), 256)) {
        throw const FormatException('Invalid photo');
      }
    }
    final changes = json['changes'] as List;
    if (name.isEmpty ||
        name.length > 80 ||
        maker.length > 80 ||
        (code != null && !validBarcode(code)) ||
        (capacity != null && (capacity < 1 || capacity > 100000)) ||
        changes.length > 16) {
      throw const FormatException('Invalid bottle profile');
    }
    _checkIdLength(id);
    return BottleProfile(
      id: id,
      name: name,
      maker: maker,
      barcode: code,
      capacityMl: capacity,
      photo: photo,
      favorite: json['favorite'] as bool,
      autoTune: json['autoTune'] as bool,
      rules: MeasurementRules.fromJson(json['rules'] as Json),
      changes: changes.map((change) => RuleChange.fromJson(change as Json)),
    );
  }

  Json toJson() => {
    'id': id,
    'name': name,
    'maker': maker,
    'barcode': barcode,
    'capacityMl': capacityMl,
    if (photo != null) 'photo': photo,
    'favorite': favorite,
    'autoTune': autoTune,
    'rules': rules.toJson(),
    'changes': changes.map((change) => change.toJson()).toList(),
  };
}
