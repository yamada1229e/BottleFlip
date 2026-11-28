import 'dart:async';
import 'dart:math' as math;

import 'package:bottleflip/domain/models.dart';
import 'package:bottleflip/services/capture_ports.dart';
import 'package:bottleflip/services/controller.dart';
import 'package:bottleflip/services/judgment.dart';
import 'package:bottleflip/services/vision.dart';
import 'package:flutter_test/flutter_test.dart';

import 'controller_test.dart' show MemoryStore;

class _Camera implements CameraPort {
  bool _open = false;
  CaptureIssue? problem;
  int openRequests = 0;
  bool granted = false;
  @override
  Future<bool> cameraPermissionGranted() async => granted;

  @override
  CaptureIssue? get unavailable => null;
  @override
  bool get isOpen => _open;
  @override
  bool get hasFrame => _open;
  @override
  bool get recording => false;
  @override
  Stream<CaptureIssue> get faults => const Stream.empty();
  @override
  CameraFrame? frame(int ms) => null;

  @override
  Future<void> open(CameraOptions options) async {
    openRequests++;
    if (problem case final issue?) throw CaptureException(issue);
    _open = true;
  }

  @override
  Future<void> close({bool discardRecording = false}) async => _open = false;
  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Ble implements BlePort {
  @override
  BleStatus status = const BleStatus();
  final _status = StreamController<BleStatus>.broadcast();
  final _samples = StreamController<MotionSample>.broadcast();

  @override
  CaptureIssue? get unavailable => null;
  @override
  Stream<BleStatus> get changes => _status.stream;
  @override
  Stream<MotionSample> get samples => _samples.stream;

  void connect({required bool compatible}) {
    status = BleStatus(connected: true, ready: compatible);
    _status.add(status);
    if (compatible) {
      for (var i = 0; i < 35; i++) {
        _samples.add(MotionSample(20 * i, 0, 0, 1, gx: 0, gy: 0, gz: 0));
      }
    }
  }

  @override
  Future<void> disconnect() async {
    status = const BleStatus();
    _status.add(status);
  }

  @override
  void dispose() {
    unawaited(_status.close());
    unawaited(_samples.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Inference implements BottleInference, PreparableInference {
  bool fails = false;
  @override
  Future<void> prepare() async {
    if (fails) throw StateError('Test preparation failure');
  }

  @override
  Future<List<TrackedBottle>> detect(CameraFrame frame) async => [];
  @override
  Future<void> dispose() async {}
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  late FlipController controller;
  late MemoryStore store;
  late _Camera camera;
  late _Ble ble;
  late _Inference model;

  setUp(() {
    store = MemoryStore();
    camera = _Camera();
    ble = _Ble();
    model = _Inference();
    controller = FlipController(
      store: store,
      data: store.data,
      camera: camera,
      ble: ble,
      inference: model,
    );
  });

  tearDown(() => controller.dispose());

  test(
    'automatic starts camera without BLE and switches only after BLE is ready',
    () async {
      await controller.startSelected(CapturePreference.automatic, null);
      expect(controller.currentMode, CaptureMode.camera);
      ble.connect(compatible: false);
      await _settle();
      expect(controller.currentMode, CaptureMode.camera);
      ble.connect(compatible: true);
      await _settle();
      expect(controller.currentMode, CaptureMode.camera);
      controller.calibrate();
      await _settle();
      expect(controller.currentMode, CaptureMode.hybrid);
      await ble.disconnect();
      await _settle();
      expect(controller.currentMode, CaptureMode.camera);
      await camera.close();
      await _settle();
      expect(controller.currentMode, isNull);
      final elapsed = controller.sessionElapsedMs;
      await _settle();
      expect(controller.sessionElapsedMs, elapsed);
      await controller.openCamera(const CameraOptions());
      await _settle();
      await controller.finish();
      expect(store.data.sessions.single.changes.map((row) => row.mode), [
        CaptureMode.camera,
        CaptureMode.hybrid,
        CaptureMode.camera,
        null,
        CaptureMode.camera,
      ]);
      expect(store.data.sessions.single.end, SessionEnd.stopped);
    },
  );

  test(
    'explicit BLE never requests camera and does not switch on disconnect',
    () async {
      ble.connect(compatible: true);
      await _settle();
      controller.calibrate();
      await controller.startSelected(CapturePreference.ble, null);
      expect(camera.openRequests, 0);
      expect(controller.currentMode, CaptureMode.ble);
      await controller.openCamera(const CameraOptions());
      await ble.disconnect();
      await _settle();
      expect(controller.currentMode, isNull);
      await controller.finish();
      expect(store.data.sessions.single.changes.map((row) => row.mode), [
        CaptureMode.ble,
        null,
      ]);
    },
  );

  test(
    'handles permission and model failure, respecting explicit mode',
    () async {
      camera.problem = CaptureIssue.permission;
      await expectLater(
        controller.startSelected(CapturePreference.automatic, null),
        throwsA(
          isA<CaptureException>().having(
            (e) => e.issue,
            'issue',
            CaptureIssue.permission,
          ),
        ),
      );
      expect(store.data.sessions, isEmpty);
      camera.problem = null;
      model.fails = true;
      await expectLater(
        controller.startSelected(CapturePreference.camera, null),
        throwsA(
          isA<CaptureException>().having(
            (e) => e.issue,
            'issue',
            CaptureIssue.modelFailed,
          ),
        ),
      );
      expect(camera.isOpen, isFalse);

      ble.connect(compatible: true);
      await _settle();
      controller.calibrate();
      await controller.startSelected(CapturePreference.automatic, null);
      expect(controller.currentMode, CaptureMode.ble);
      await controller.finish();
    },
  );

  test(
    'automatic keeps a ready BLE connection without a camera permission prompt',
    () async {
      ble.connect(compatible: true);
      await _settle();
      controller.calibrate();
      await controller.startSelected(CapturePreference.automatic, null);
      expect(controller.currentMode, CaptureMode.ble);
      expect(camera.openRequests, 0);
      await controller.finish();
      camera.granted = true;
      await controller.startSelected(CapturePreference.automatic, null);
      expect(controller.currentMode, CaptureMode.hybrid);
      expect(camera.openRequests, 1);
      await controller.finish();
    },
  );

  test('lost source turns partial and matched evidence into one review', () {
    final fusion = MeasurementFusion(
      CaptureMode.hybrid,
      MeasurementRules.defaults,
    );
    const camera = SourceReading(
      id: 'camera',
      source: MeasurementSource.camera,
      startMs: 100,
      endMs: 900,
      outcome: Outcome.cap,
      confidence: .96,
      stableMs: 700,
    );
    const partial = SourceReading(
      id: 'sensor',
      source: MeasurementSource.ble,
      startMs: 110,
      endMs: 840,
      outcome: Outcome.review,
      confidence: 0,
    );
    expect(fusion.add(camera, 900), isEmpty);
    final review = fusion.interrupt([partial]).single;
    expect(review.outcome, Outcome.review);
    expect(review.evidence.reason, ReviewReason.interrupted);
    expect(review.evidence.readings.length, 2);
    expect(fusion.awaitingPair, isFalse);
  });

  test('visual tracking classifies controlled pose traces and leaves gaps as review', () {
    Outcome? track(double rotation, {bool lose = false}) {
      final tracker = VisionTracker(MeasurementRules.defaults);
      TrackedBottle at(double y, double angle) => TrackedBottle(
        x: .43,
        y: y,
        width: .10,
        height: .20,
        confidence: .93,
        neckDirectionX: math.cos(angle),
        neckDirectionY: math.sin(angle),
        axisY: math.sin(angle).abs(),
      );
      for (var ms = 0; ms <= 500; ms += 100) {
        tracker.update([at(.56, -math.pi / 2)], ms);
      }
      const flight = [.46, .40, .37, .40, .44, .50, .56];
      for (final (index, y) in flight.indexed) {
        tracker.update([
          at(y, -math.pi / 2 + rotation * (index + 1) / flight.length),
        ], 600 + index * 100);
        if (lose && index == 2) return tracker.update([], 1400)?.outcome;
      }
      for (var ms = 1300; ms <= 2000; ms += 100) {
        final found = tracker.update([at(.56, rotation - math.pi / 2)], ms);
        if (found != null) return found.outcome;
      }
      return null;
    }

    expect(track(2 * math.pi), Outcome.upright);
    expect(track(3 * math.pi), Outcome.cap);
    expect(track(2.5 * math.pi), Outcome.miss);
    expect(track(0), Outcome.excluded);
    expect(track(2 * math.pi, lose: true), Outcome.review);
  });
}
