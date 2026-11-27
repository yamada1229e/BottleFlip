import 'dart:typed_data';

import '../domain/models.dart';

enum CaptureIssue {
  unavailable,
  secureContext,
  permission,
  noCamera,
  busy,
  constraints,
  disconnected,
  profileMissing,
  invalidData,
  storage,
  limit,
}

class CaptureException implements Exception {
  const CaptureException(this.issue);
  final CaptureIssue issue;
}

class CameraChoice {
  const CameraChoice(this.id, this.label);
  final String id, label;
}

class CameraQuality {
  const CameraQuality(this.height, this.fps);
  final int height, fps;
  @override
  bool operator ==(Object other) =>
      other is CameraQuality && height == other.height && fps == other.fps;
  @override
  int get hashCode => Object.hash(height, fps);
}

typedef MediaSettings = ({int? width, int? height, double? fps});

class CameraOptions {
  const CameraOptions({this.deviceId, this.facing, this.quality});
  final String? deviceId, facing;
  final CameraQuality? quality;
}

class CameraFrame {
  const CameraFrame(this.width, this.height, this.rgba, this.ms);
  final int width, height, ms;
  final Uint8List rgba;
}

class VideoEntry {
  const VideoEntry({
    required this.id,
    required this.created,
    required this.durationMs,
    required this.mime,
    required this.size,
    this.width,
    this.height,
    this.fps,
    this.playerId,
    this.bottleId,
    this.sessionId,
    this.thumbnail,
    this.favorite = false,
  });
  final String id, mime;
  final DateTime created;
  final int durationMs, size;
  final int? width, height;
  final double? fps;
  final String? playerId, bottleId, sessionId, thumbnail;
  final bool favorite;
  String get extension => mime.startsWith('video/mp4')
      ? 'mp4'
      : mime.startsWith('video/quicktime')
      ? 'mov'
      : 'webm';

  Json toJson() => {
    'id': id,
    'at': created.toUtc().toIso8601String(),
    'duration': durationMs,
    'mime': mime,
    'size': size,
    'width': width,
    'height': height,
    'fps': fps,
    'player': playerId,
    'bottle': bottleId,
    'session': sessionId,
    'thumbnail': thumbnail,
    'favorite': favorite,
  };

  factory VideoEntry.fromJson(Json value) => VideoEntry(
    id: value['id'] as String,
    created: DateTime.parse(value['at'] as String),
    durationMs: value['duration'] as int,
    mime: value['mime'] as String,
    size: value['size'] as int,
    width: value['width'] as int?,
    height: value['height'] as int?,
    fps: (value['fps'] as num?)?.toDouble(),
    playerId: value['player'] as String?,
    bottleId: value['bottle'] as String?,
    sessionId: value['session'] as String?,
    thumbnail: value['thumbnail'] as String?,
    favorite: value['favorite'] as bool,
  );
}

class MediaLink {
  const MediaLink(this.url, this.release);
  final String url;
  final void Function() release;
}

abstract interface class VideoLibrary {
  bool get supported;
  Future<List<VideoEntry>> list();
  Future<MediaLink> play(String id);
  Future<void> download(String id);
  Future<void> favorite(String id, bool value);
  Future<void> delete(String id);
}

abstract interface class CameraPort {
  CaptureIssue? get unavailable;
  bool get isOpen;
  bool get recording;
  bool get supportsBarcode;
  bool get supportsVideo;
  String? get previewView;
  MediaSettings? get actualSettings;
  void attachPreview(Object element);
  List<CameraQuality> get qualityOptions;
  List<String> get videoTypes;
  (double, double)? get zoomRange;
  Stream<CaptureIssue> get faults;
  Future<List<CameraChoice>> devices();
  Future<void> open(CameraOptions options);
  Future<void> close();
  Future<void> zoom(double value);
  Future<String?> scanBarcode();
  CameraFrame? frame(int ms);
  Future<void> beginRecording({required bool microphone, required String mime});
  Future<VideoEntry> endRecording({
    required String id,
    String? playerId,
    String? bottleId,
    String? sessionId,
  });
  void dispose();
}

class MotionSample {
  const MotionSample(
    this.timestampMs,
    this.ax,
    this.ay,
    this.az, {
    this.gx,
    this.gy,
    this.gz,
  });
  final int timestampMs;
  final double ax, ay, az;
  final double? gx, gy, gz;

  bool get valid =>
      timestampMs >= 0 &&
      [ax, ay, az].every((v) => v.isFinite && v.abs() <= 256) &&
      (gx == null && gy == null && gz == null ||
          [
            gx,
            gy,
            gz,
          ].every((v) => v != null && v.isFinite && v.abs() <= 32000));
}

/// The adapter maps the bottle's neck direction onto +Z, increasing device
/// timestamps to milliseconds, and input to g and degrees per second.
abstract interface class BleProfile {
  String get label;
  String get service;
  String get notifications;
  bool matches(String name);
  Iterable<MotionSample> decode(Uint8List packet);
}

class BleStatus {
  const BleStatus({
    this.name,
    this.connected = false,
    this.ready = false,
    this.battery,
    this.issue,
  });
  final String? name;
  final bool connected, ready;
  final int? battery;
  final CaptureIssue? issue;
}

abstract interface class BlePort {
  CaptureIssue? get unavailable;
  BleStatus get status;
  Stream<BleStatus> get changes;
  Stream<MotionSample> get samples;
  Future<void> select();
  Future<void> reconnect();
  Future<void> disconnect();
  void dispose();
}
