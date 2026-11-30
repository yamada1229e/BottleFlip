import 'capture_ports.dart';

const _error = CaptureException(CaptureIssue.unavailable);

CameraPort createCamera() => _NativeCamera();
BlePort createBle({List<BleProfile> profiles = const []}) => _NativeBle();
VideoLibrary createVideoLibrary() => _NativeVideos();

class _NativeCamera implements CameraPort {
  @override
  CaptureIssue get unavailable => CaptureIssue.unavailable;
  @override
  bool get isOpen => false;
  @override
  bool get hasFrame => false;
  @override
  String? get deviceLabel => null;
  @override
  CameraQuality? get requestedQuality => null;
  @override
  bool get recording => false;
  @override
  bool get recordingActive => false;
  @override
  bool get hasPendingVideo => false;
  @override
  bool get supportsOverlay => false;
  @override
  bool get supportsBarcode => false;
  @override
  bool get supportsVideo => false;
  @override
  String? get previewView => null;
  @override
  MediaSettings? get actualSettings => null;
  @override
  void attachPreview(Object element) {}
  @override
  List<CameraQuality> get qualityOptions => const [];
  @override
  List<String> get videoTypes => const [];
  @override
  (double, double)? get zoomRange => null;
  @override
  Stream<CaptureIssue> get faults => const Stream.empty();
  @override
  Future<List<CameraChoice>> devices() async => [];
  @override
  Future<bool> cameraPermissionGranted() async => false;
  @override
  Future<void> open(CameraOptions options) async => throw _error;
  @override
  Future<void> suspend() async {}
  @override
  Future<void> close({bool discardRecording = false}) async {}
  @override
  Future<void> setQuality(CameraQuality? quality) async => throw _error;
  @override
  Future<void> zoom(double value) async => throw _error;
  @override
  Future<String?> scanBarcode() async => throw _error;
  @override
  CameraFrame? frame(int ms) => null;
  @override
  Future<void> beginRecording({
    required bool microphone,
    required String mime,
    RecordingOverlay Function()? overlay,
  }) async => throw _error;
  @override
  Future<void> downloadPendingVideo() async => throw _error;
  @override
  Future<VideoEntry> endRecording({
    required String id,
    String? playerId,
    String? bottleId,
    String? sessionId,
  }) async => throw _error;
  @override
  void dispose() {}
}

class _NativeBle implements BlePort {
  @override
  CaptureIssue get unavailable => CaptureIssue.unavailable;
  @override
  BleStatus get status => const BleStatus(issue: CaptureIssue.unavailable);
  @override
  Stream<BleStatus> get changes => const Stream.empty();
  @override
  Stream<MotionSample> get samples => const Stream.empty();
  @override
  Future<void> select() async => throw _error;
  @override
  Future<void> reconnect() async => throw _error;
  @override
  Future<void> disconnect() async {}
  @override
  void dispose() {}
}

class _NativeVideos implements VideoLibrary {
  @override
  bool get supported => false;
  @override
  Future<VideoCatalog> inspect() async => const VideoCatalog([], []);
  @override
  Future<void> downloadRecovery(VideoProblem problem) async => throw _error;
  @override
  Future<void> deleteDamaged(VideoProblem problem) async => throw _error;
  @override
  Future<({List<VideoChange> changes, int damaged})> pendingChanges() async =>
      (changes: const <VideoChange>[], damaged: 0);
  @override
  Future<MediaLink> play(String id) async => throw _error;
  @override
  Future<void> download(String id) async => throw _error;
  @override
  bool get canCut => false;
  @override
  Future<VideoEntry> cut(
    String id,
    String newId,
    int startMs,
    int endMs,
  ) async => throw _error;
  @override
  Future<void> favorite(String id, bool value) async => throw _error;
  @override
  Future<void> delete(String id, {String? expectedRevision}) async =>
      throw _error;
}
