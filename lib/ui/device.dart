import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';
import 'graphics.dart';

void openDevice(BuildContext context, FlipController controller) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => _DevicePage(controller)));

class _DevicePage extends StatefulWidget {
  const _DevicePage(this.controller);
  final FlipController controller;

  @override
  State<_DevicePage> createState() => _DevicePageState();
}

class _DevicePageState extends State<_DevicePage> {
  bool busy = false;
  int? _lastSyncCount;

  Future<void> _run(
    Future<void> Function() operation, {
    String? feedback,
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final success = await perform(context, operation);
      if (success && feedback != null && mounted) message(context, feedback);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final connected = controller.status.connected;
        final settings = controller.preferences;
        final pending = controller.data.pending.length;
        return Scaffold(
          appBar: AppBar(title: Text(context.t('デバイス管理', 'Manage device'))),
          body: PageBody(
            storageKey: 'device',
            children: [
              PageHeading(context.t('センサー', 'Sensor')),
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeading(
                      context.t('デモセンサー', 'Demo sensor'),
                      trailing: StatusPill(
                        connected
                            ? context.t('デモ接続中', 'Demo connected')
                            : context.t('未接続', 'Disconnected'),
                        color: connected ? uprightColor : playerColors[3],
                        icon: Icons.bluetooth_rounded,
                      ),
                    ),
                    Text(
                      context.t(
                        '実機は未接続です。デモセンサーは疑似データを生成します。',
                        'Hardware is disconnected. The demo sensor produces synthetic data.',
                      ),
                      style: TextStyle(color: context.muted, height: 1.45),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.t('デモモード', 'Demo mode')),
                      value: settings.demoEnabled,
                      onChanged: busy
                          ? null
                          : (value) => _run(
                              () => controller.setPreferences(
                                (p) => p.copyWith(demoEnabled: value),
                              ),
                            ),
                    ),
                    if (settings.demoEnabled) ...[
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 7,
                        runSpacing: 7,
                        children: [
                          StatusPill(controller.deviceName, color: capColor),
                          StatusPill(
                            controller.deviceId,
                            color: playerColors[3],
                          ),
                          if (controller.status.battery case final battery?)
                            StatusPill(
                              '$battery%',
                              color: battery <= 20
                                  ? attemptsColor
                                  : uprightColor,
                              icon: Icons.battery_std_rounded,
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: busy
                                ? null
                                : () => _run(
                                    connected
                                        ? controller.disconnect
                                        : controller.connect,
                                  ),
                            icon: Icon(
                              connected
                                  ? Icons.bluetooth_disabled_rounded
                                  : Icons.bluetooth_connected_rounded,
                            ),
                            label: Text(
                              connected
                                  ? context.t('切断', 'Disconnect')
                                  : context.t('デモに接続', 'Connect demo'),
                            ),
                          ),
                          if (connected) ...[
                            OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => _run(
                                      controller.calibrate,
                                      feedback: context.t(
                                        'デモセンサーをキャリブレーションしました',
                                        'Demo sensor calibrated',
                                      ),
                                    ),
                              icon: const Icon(
                                Icons.center_focus_strong_rounded,
                              ),
                              label: Text(context.t('キャリブレーション', 'Calibrate')),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy ? null : controller.previewMotion,
                              icon: const Icon(Icons.sensors_rounded),
                              label: Text(
                                context.t(
                                  '疑似センサーを動かす',
                                  'Preview sensor motion',
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: busy ? null : controller.simulateDrop,
                              child: Text(
                                context.t(
                                  '接続切断をシミュレート',
                                  'Simulate connection loss',
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Surface(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionHeading(context.t('接続と同期', 'Connection & sync')),
                    Text(
                      context.t('$pending 件の同期待ち', '$pending awaiting sync'),
                      style: TextStyle(color: context.muted),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.t('自動再接続', 'Auto reconnect')),
                      value: settings.autoReconnect,
                      onChanged: busy
                          ? null
                          : (value) => _run(
                              () => controller.setPreferences(
                                (p) => p.copyWith(autoReconnect: value),
                              ),
                            ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.t('自動同期', 'Auto sync')),
                      value: settings.autoSync,
                      onChanged: busy
                          ? null
                          : (value) => _run(
                              () => controller.setPreferences(
                                (p) => p.copyWith(autoSync: value),
                              ),
                            ),
                    ),
                    OutlinedButton.icon(
                      onPressed: !connected || busy
                          ? null
                          : () => _run(() async {
                              setState(() => _lastSyncCount = null);
                              final count = await controller.sync(
                                notify: false,
                              );
                              if (mounted) {
                                setState(() => _lastSyncCount = count);
                              }
                            }),
                      icon: const Icon(Icons.sync_rounded),
                      label: Text(context.t('手動同期', 'Sync now')),
                    ),
                    if (_lastSyncCount case final count?)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          count == 0
                              ? context.t('新しい記録はありません', 'No new records')
                              : context.t(
                                  '$count 件を同期しました',
                                  'Synced $count records',
                                ),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.muted),
                        ),
                      ),
                  ],
                ),
              ),
              if (connected) ...[
                const SizedBox(height: 14),
                _LiveGraphs(controller.liveFrames),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _LiveGraphs extends StatefulWidget {
  const _LiveGraphs(this.stream);
  final Stream<SensorFrame> stream;

  @override
  State<_LiveGraphs> createState() => _LiveGraphsState();
}

class _LiveGraphsState extends State<_LiveGraphs> {
  final _frames = <SensorFrame>[];
  late final StreamSubscription<SensorFrame> _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = widget.stream.listen((frame) {
      if (mounted) {
        setState(() {
          if (_frames.length >= 48) _frames.removeAt(0);
          _frames.add(frame);
        });
      }
    });
  }

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(context.t('リアルタイム加速度 (g)', 'Live acceleration (g)')),
        const _AxisLegend(),
        LineGraph(
          symmetric: true,
          colors: const [attemptsColor, uprightColor, capColor],
          series: [
            [for (final frame in _frames) frame.ax],
            [for (final frame in _frames) frame.ay],
            [for (final frame in _frames) frame.az],
          ],
        ),
        const SizedBox(height: 20),
        SectionHeading(context.t('リアルタイムジャイロ (°/秒)', 'Live gyroscope (°/s)')),
        const _AxisLegend(),
        LineGraph(
          symmetric: true,
          colors: const [attemptsColor, uprightColor, capColor],
          series: [
            [for (final frame in _frames) frame.gx],
            [for (final frame in _frames) frame.gy],
            [for (final frame in _frames) frame.gz],
          ],
        ),
      ],
    ),
  );
}

class _AxisLegend extends StatelessWidget {
  const _AxisLegend();

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final (label, color) in const [
        ('X', attemptsColor),
        ('Y', uprightColor),
        ('Z', capColor),
      ])
        StatusPill(label, color: color),
    ],
  );
}
