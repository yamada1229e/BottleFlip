import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/capture_ports.dart';
import '../services/controller.dart';
import 'capture_labels.dart';
import 'design.dart';
import 'graphics.dart';

Future<void> openDevice(BuildContext context, FlipController controller) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => _DevicePage(controller)));

class _DevicePage extends StatefulWidget {
  const _DevicePage(this.controller);
  final FlipController controller;

  @override
  State<_DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<_DevicePage> {
  bool _busy = false;
  late final Timer _refresh;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (widget.controller.status.ready) setState(() {});
    });
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  Future<void> _run(FutureOr<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on CaptureException catch (error) {
      if (mounted) message(context, captureMessage(context, error.issue));
    } catch (_) {
      if (mounted) {
        message(
          context,
          context.t('操作に失敗しました', 'Could not complete the action'),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final status = controller.status;
        final unavailable = controller.ble.unavailable;
        return Scaffold(
          appBar: AppBar(title: Text(context.t('BLE デバイス', 'BLE device'))),
          body: PageBody(
            storageKey: 'ble-device',
            children: [
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      status.name ?? context.t('デバイス未選択', 'No device selected'),
                    ),
                    const SizedBox(height: 6),
                    StatusPill(
                      status.connected
                          ? context.t('接続中', 'Connected')
                          : context.t('未接続', 'Disconnected'),
                      color: status.connected ? uprightColor : attemptsColor,
                      icon: Icons.bluetooth,
                    ),
                    if (status.ready)
                      Text(
                        controller.receivingMotion
                            ? context.t('計測データを受信中', 'Receiving sensor data')
                            : context.t(
                                'データ受信を待っています',
                                'Waiting for sensor data',
                              ),
                      ),
                    if (status.battery case final battery?)
                      Text(context.t('バッテリー $battery%', 'Battery $battery%')),
                    if (unavailable ?? status.issue case final issue?)
                      Text(captureMessage(context, issue)),
                    if (_busy) const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton(
                          onPressed:
                              _busy || unavailable != null || status.connected
                              ? null
                              : () => _run(controller.ble.select),
                          child: Text(context.t('デバイスを探す', 'Find a device')),
                        ),
                        OutlinedButton(
                          onPressed:
                              _busy ||
                                  unavailable != null ||
                                  status.connected ||
                                  status.name == null
                              ? null
                              : () => _run(controller.ble.reconnect),
                          child: Text(context.t('再接続', 'Reconnect')),
                        ),
                        OutlinedButton(
                          onPressed: _busy || !status.connected
                              ? null
                              : () => _run(controller.disconnectBle),
                          child: Text(context.t('切断', 'Disconnect')),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: controller.preferences.autoReconnect,
                      title: Text(
                        context.t(
                          '切断後に再接続を試す',
                          'Try to reconnect after a drop',
                        ),
                      ),
                      onChanged: _busy
                          ? null
                          : (value) => _run(
                              () => controller.setPreferences(
                                (settings) =>
                                    settings.copyWith(autoReconnect: value),
                              ),
                            ),
                    ),
                    if (status.ready)
                      OutlinedButton(
                        onPressed: _busy || !controller.receivingMotion
                            ? null
                            : () => _run(controller.calibrate),
                        child: Text(
                          controller.calibrated
                              ? context.t('再校正', 'Recalibrate')
                              : context.t('直立状態で校正', 'Calibrate upright'),
                        ),
                      ),
                  ],
                ),
              ),
              if (status.ready) _LiveSamples(controller.ble.samples),
              if (controller.data.pending.isNotEmpty)
                Surface(
                  child: ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(
                      context.t(
                        '旧版の保留記録を確定',
                        'Import pending records from older versions',
                      ),
                    ),
                    onTap: _busy
                        ? null
                        : () => _run(controller.publishLegacyPending),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _LiveSamples extends StatefulWidget {
  const _LiveSamples(this.samples);
  final Stream<MotionSample> samples;

  @override
  State<_LiveSamples> createState() => _LiveSamplesState();
}

class _LiveSamplesState extends State<_LiveSamples> {
  final _frames = <MotionSample>[];
  late final StreamSubscription<MotionSample> _subscription;
  Timer? _redraw;

  @override
  void initState() {
    super.initState();
    _subscription = widget.samples.listen((sample) {
      _frames.add(sample);
      if (_frames.length > 100) _frames.removeAt(0);
      _redraw ??= Timer(const Duration(milliseconds: 100), () {
        _redraw = null;
        if (mounted) setState(() {});
      });
    });
  }

  @override
  void dispose() {
    _redraw?.cancel();
    unawaited(_subscription.cancel());
    super.dispose();
  }

  Widget _plot(List<List<double>> values) => LineGraph(
    symmetric: true,
    colors: const [attemptsColor, uprightColor, capColor],
    series: values,
  );

  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(context.t('加速度 (g)', 'Acceleration (g)')),
        _plot([
          [for (final sample in _frames) sample.ax],
          [for (final sample in _frames) sample.ay],
          [for (final sample in _frames) sample.az],
        ]),
        if (_frames.any((sample) => sample.gx != null)) ...[
          SectionHeading(context.t('角速度 (°/秒)', 'Angular velocity (°/s)')),
          _plot([
            _frames.map((sample) => sample.gx).whereType<double>().toList(),
            _frames.map((sample) => sample.gy).whereType<double>().toList(),
            _frames.map((sample) => sample.gz).whereType<double>().toList(),
          ]),
        ],
      ],
    ),
  );
}
