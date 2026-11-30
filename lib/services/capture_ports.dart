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
  modelFailed,
  noFrames,
  noSamples,
  calibrationRequired,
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
  int? get width => switch (height) {
    1080 => 1920,
    2160 => 3840,
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is CameraQuality && height == other.height && fps == other.fps;
  @override
  int get hashCode => Object.hash(height, fps);
}

typedef OverlayBox = ({double x, double y, double width, double height});

class RecordingOverlay {
  const RecordingOverlay({this.stats, this.boxes = const []});
  final String? stats;
  final List<OverlayBox> boxes;
}

typedef MediaSettings = ({int? width, int? height, double? fps});

class CameraOptions {
  const CameraOptions({this.deviceId, this.facing, this.quality});
  final String? deviceId, facing;
  final CameraQuality? quality;
}

class CameraFrame {
  const CameraFrame(this.width, this.height, this.rgba, this.ms, {this.detail});
  final int width, height, ms;
  final Uint8List rgba;
  final CameraDetail? detail;
}

/// A same-frame crop in normalized full-image coordinates, preserving aspect ratio.
class CameraDetail {
  const CameraDetail(this.region, this.frame);
  final OverlayBox region;
  final CameraFrame frame;
}

abstract interface class RegionCamera {
  CameraFrame? frameNear(int ms, OverlayBox region);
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
    this.hasAudio,
    this.sourceVideoId,
    this.storageRevision,
  });
  final String id, mime;
  final DateTime created;
  final int durationMs, size;
  final int? width, height;
  final double? fps;
  final String? playerId, bottleId, sessionId, thumbnail;
  final bool favorite;
  final bool? hasAudio;
  final String? storageRevision;
  final String? sourceVideoId;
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
    'audio': hasAudio,
    'source': sourceVideoId,
  };

  factory VideoEntry.fromJson(Json value, {String? storageRevision}) =>
      VideoEntry(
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
        hasAudio: value['audio'] as bool?,
        sourceVideoId: value['source'] as String?,
        storageRevision: storageRevision,
      );
}

class MediaLink {
  const MediaLink(this.url, this.release);
  final String url;
  final void Function() release;
}

class VideoProblem {
  const VideoProblem(this.id, {this.draft = false, this.storageReference});
  final String? id;
  final bool draft;
  // Opaque handle from the catalog, including storage keys with no display ID.
  final Object? storageReference;
}

class VideoCatalog {
  const VideoCatalog(this.entries, this.problems);
  final List<VideoEntry> entries;
  final List<VideoProblem> problems;
}

class VideoChange {
  const VideoChange(this.id, this.revision, this.credit);
  final String id, revision;
  final VideoCredit? credit;

  bool sameReceipt(VideoChange other) {
    if (id != other.id || revision != other.revision) return false;
    final value = credit, latest = other.credit;
    if (value == null || latest == null) return value == latest;
    return value.at.isAtSameMomentAs(latest.at) &&
        value.playerId == latest.playerId &&
        value.clip == latest.clip;
  }
}

FlipData applyVideoCredits(FlipData data, List<VideoChange> changes) {
  if (changes.isEmpty) return data;
  final credits = {for (final row in data.journal.videos) row.id: row};
  final players = data.players.map((row) => row.id).toSet();
  var changed = false;
  for (final change in changes) {
    final credit = change.credit;
    if (credit == null) {
      changed |= credits.remove(change.id) != null;
    } else {
      final owner = players.contains(credit.playerId) ? credit.playerId : null;
      final current = credits[change.id];
      if (current?.at.isAtSameMomentAs(credit.at) != true ||
          current?.playerId != owner ||
          current?.clip != credit.clip) {
        credits[change.id] = VideoCredit(
          change.id,
          credit.at,
          owner,
          credit.clip,
        );
        changed = true;
      }
    }
  }
  return changed
      ? data.copyWith(journal: data.journal.copyWith(videos: credits.values))
      : data;
}

abstract interface class VideoLibrary {
  bool get supported;
  Future<VideoCatalog> inspect();
  Future<void> downloadRecovery(VideoProblem problem);
  Future<void> deleteDamaged(VideoProblem problem);
  Future<({List<VideoChange> changes, int damaged})> pendingChanges();
  Future<MediaLink> play(String id);
  Future<void> download(String id);
  bool get canCut;
  Future<VideoEntry> cut(String id, String newId, int startMs, int endMs);
  Future<void> favorite(String id, bool value);
  Future<void> delete(String id, {String? expectedRevision});
}

abstract interface class CameraPort {
  CaptureIssue? get unavailable;
  bool get isOpen;
  bool get hasFrame;
  String? get deviceLabel;
  CameraQuality? get requestedQuality;
  bool get recording;
  bool get recordingActive;
  bool get hasPendingVideo;
  bool get supportsOverlay;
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
  Future<bool> cameraPermissionGranted();
  Future<void> open(CameraOptions options);

  /// Releases live tracks and keeps a stopped recording available for saving.
  Future<void> suspend();
  Future<void> close({bool discardRecording = false});
  Future<void> setQuality(CameraQuality? quality);
  Future<void> zoom(double value);
  Future<String?> scanBarcode();
  CameraFrame? frame(int ms);
  Future<void> beginRecording({
    required bool microphone,
    required String mime,
    RecordingOverlay Function()? overlay,
  });
  Future<void> downloadPendingVideo();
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

class BleNotificationBudget {
  int _second = -1;
  int _packets = 0, _samples = 0;

  bool acceptPacket(int elapsedMs) {
    final second = elapsedMs ~/ 1000;
    if (second != _second) {
      _second = second;
      _packets = _samples = 0;
    }
    return _packets++ < 240;
  }

  bool acceptSample() => _samples++ < 480;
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
