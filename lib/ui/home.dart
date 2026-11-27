import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';
import 'feedback.dart';
import 'graphics.dart';

class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    required this.controller,
    required this.onUnassigned,
    required this.onAchievements,
    required this.onDevice,
  });
  final FlipController controller;
  final VoidCallback onUnassigned, onAchievements, onDevice;

  @override
  Widget build(BuildContext context) {
    final records = controller.data.records;
    final today = FlipStats.from(
      forPeriod(records, Period.day, controller.now),
    );
    final current = FlipStats.from(records);
    final latest =
        achievements(records).where((badge) => badge.unlocked).toList()
          ..sort((a, b) => b.unlockedAt!.compareTo(a.unlockedAt!));
    final support = _OverviewCard(
      controller: controller,
      unassigned: records.where((r) => r.playerId == null).length,
      badge: latest.firstOrNull,
      onUnassigned: onUnassigned,
      onAchievements: onAchievements,
      onDevice: onDevice,
    );
    return PageBody(
      storageKey: 'home',
      children: [
        _CaptureCard(controller),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final activity = _ActivityCard(today, current);
            if (constraints.maxWidth < 750) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [activity, const SizedBox(height: 16), support],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: activity),
                const SizedBox(width: 16),
                Expanded(flex: 4, child: support),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.controller,
    required this.unassigned,
    required this.badge,
    required this.onUnassigned,
    required this.onAchievements,
    required this.onDevice,
  });

  final FlipController controller;
  final int unassigned;
  final BadgeProgress? badge;
  final VoidCallback onUnassigned, onAchievements, onDevice;

  @override
  Widget build(BuildContext context) {
    final pending = controller.data.pending.length;
    final battery = controller.status.battery;
    final achievement = badge;
    final sensorStatus = controller.status.connected
        ? controller.isDemoDevice
              ? context.t('デモ接続中', 'Demo connected')
              : controller.deviceName
        : context.t('未接続', 'Disconnected');

    Widget title(String caption) =>
        Text(caption, style: const TextStyle(fontWeight: FontWeight.w800));
    return Surface(
      padding: const EdgeInsets.only(top: 15, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: SectionHeading(context.t('センサーと記録', 'Device & records')),
          ),
          ListTile(
            dense: true,
            leading: _TileIcon(icon: Icons.bluetooth_rounded, color: capColor),
            title: title(context.t('センサー', 'Sensor')),
            subtitle: Text(sensorStatus),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (battery != null)
                  Text(
                    '$battery%',
                    style: TextStyle(
                      color: context.readable(
                        battery <= 20 ? attemptsColor : uprightColor,
                      ),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                const Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
            onTap: onDevice,
          ),
          Divider(height: 1, indent: 69, color: context.border),
          ListTile(
            dense: true,
            leading: _TileIcon(
              icon: Icons.assignment_ind_outlined,
              color: playerColors[3],
            ),
            title: title(context.t('未割り当て記録', 'Unassigned records')),
            subtitle: pending == 0
                ? null
                : Text(context.t('$pending 件の同期待ち', '$pending awaiting sync')),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$unassigned'),
                const Icon(Icons.chevron_right_rounded, size: 18),
              ],
            ),
            onTap: onUnassigned,
          ),
          Divider(height: 1, indent: 69, color: context.border),
          ListTile(
            dense: true,
            leading: achievement == null
                ? _TileIcon(
                    icon: Icons.emoji_events_outlined,
                    color: playerColors[4],
                  )
                : Medal(achievement, size: 39),
            title: title(achievement?.badge.name ?? 'FIRST FLIP'),
            subtitle: Text(
              achievement == null
                  ? context.t('最初の成功で解除', 'Land your first flip to unlock')
                  : context.dateTime(achievement.unlockedAt!),
            ),
            trailing: const Icon(Icons.chevron_right_rounded, size: 18),
            onTap: onAchievements,
          ),
        ],
      ),
    );
  }
}

class _TileIcon extends StatelessWidget {
  const _TileIcon({required this.icon, required this.color});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 39,
    height: 39,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Icon(icon, color: context.readable(color), size: 21),
  );
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard(this.today, this.current);
  final FlipStats today, current;

  @override
  Widget build(BuildContext context) => Surface(
    padding: const EdgeInsets.fromLTRB(18, 15, 18, 15),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(
          context.t('今日の記録', 'Today’s activity'),
          trailing: StatusPill(
            context.t('${current.current} 連続', '${current.current} streak'),
            color: playerColors[4],
            icon: Icons.local_fire_department_rounded,
          ),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final metrics = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Count(
                  context.t('挑戦回数', 'Attempts'),
                  today.attempts,
                  attemptsColor,
                ),
                Divider(height: 1, color: context.border),
                _Count(
                  context.outcome(Outcome.upright),
                  today.upright,
                  uprightColor,
                ),
                Divider(height: 1, color: context.border),
                _Count(context.outcome(Outcome.cap), today.caps, capColor),
              ],
            );
            if (constraints.maxWidth < 232) {
              return Column(children: [ActivityRings(today), metrics]);
            }
            return Row(
              children: [
                SizedBox(
                  width: (constraints.maxWidth * 0.43).clamp(100, 178),
                  height: 153,
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: ActivityRings(today),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: metrics),
              ],
            );
          },
        ),
      ],
    ),
  );
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.count, this.color);
  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Container(
          width: 3,
          height: 15,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              color: context.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          '$count',
          style: TextStyle(
            color: context.readable(color),
            fontSize: 27,
            fontWeight: FontWeight.w900,
            letterSpacing: -1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _CaptureCard extends StatefulWidget {
  const _CaptureCard(this.controller);
  final FlipController controller;

  @override
  State<_CaptureCard> createState() => _CaptureCardState();
}

class _CaptureCardState extends State<_CaptureCard>
    with SingleTickerProviderStateMixin {
  late final _flight = AnimationController(vsync: this, value: 1);
  bool _busy = false;
  bool _saving = false;
  bool _saveFailed = false;
  FlipRecord? _captured;
  double _departureAngle = 0;

  FlipController get controller => widget.controller;

  @override
  void dispose() {
    _flight.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() operation) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await perform(context, operation);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _animate(FlipRecord record) async {
    final duration = record.outcome == Outcome.excluded
        ? 220
        : (record.trace?.airtimeMs ?? 520).clamp(420, 700);
    if (MediaQuery.disableAnimationsOf(context)) {
      _flight.value = 1;
      return;
    }
    try {
      await _flight
          .animateTo(1, duration: Duration(milliseconds: duration))
          .orCancel;
    } on TickerCanceled {
      // The page can be closed while the local write finishes.
    }
  }

  Future<void> _capture() => _run(() async {
    final last = _captured;
    final previous = last == null
        ? null
        : controller.record(last.id)?.outcome ?? last.outcome;
    final departure = previous == null
        ? 0.0
        : bottleLandingAngle(previous, _departureAngle);
    setState(() {
      _saving = true;
      _saveFailed = false;
    });
    Future<void>? flight;
    var saved = false;
    try {
      await controller.simulate(
        onCaptured: (record) {
          if (!mounted) return;
          setState(() {
            _departureAngle = departure;
            _captured = record;
            _flight.value = 0;
          });
          flight = _animate(record);
        },
      );
      saved = true;
    } finally {
      await flight;
      if (mounted) {
        setState(() {
          _saving = false;
          _saveFailed = !saved;
        });
      }
    }
  });

  Future<void> _start() async {
    final choice = await showDialog<(CaptureMode, String?)>(
      context: context,
      builder: (_) => _StartDialog(controller),
    );
    if (choice == null || !mounted) return;
    await _run(() async {
      setState(() {
        _captured = null;
        _departureAngle = 0;
        _saveFailed = false;
        _flight.value = 1;
      });
      await controller.start(choice.$1, choice.$2);
    });
  }

  Future<void> _finish() async {
    await _run(() async {
      final previous = await controller.finish();
      if (previous == null || !mounted) return;
      final hasRecords = [
        ...controller.data.records,
        ...controller.data.pending,
      ].any((r) => r.sessionId == previous.id);
      if (hasRecords && controller.players.isNotEmpty) {
        await chooseSessionPlayer(
          context,
          controller,
          previous.id,
          previous.playerId,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = controller.session;
    final active = session != null;
    final demo = active && controller.isDemoDevice;
    final captured = _captured;
    final result = captured == null ? null : controller.record(captured.id);
    final outcome = _saving || _saveFailed
        ? captured?.outcome
        : result?.outcome;
    final landing = outcome == null
        ? 0.0
        : bottleLandingAngle(outcome, _departureAngle);
    final pending =
        result != null &&
        controller.data.pending.any((item) => item.id == result.id);
    final player = controller.player(session?.playerId);
    final scene = active
        ? BottleFlight(
            progress: _flight,
            departure: _departureAngle,
            landing: landing,
            outcome: outcome,
          )
        : const BottleIllustration();
    final reconnect =
        demo &&
        session.mode == CaptureMode.automatic &&
        !controller.status.connected;
    final action = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: flightLime,
        foregroundColor: const Color(0xff141c08),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        minimumSize: const Size(0, 50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
      onPressed: _busy
          ? null
          : !active
          ? _start
          : reconnect
          ? () => _run(controller.connect)
          : demo
          ? _capture
          : null,
      icon: Icon(
        !active
            ? Icons.play_arrow_rounded
            : reconnect
            ? Icons.bluetooth_connected_rounded
            : Icons.bolt_rounded,
        size: 21,
      ),
      label: Text(
        !active
            ? context.t('計測を開始', 'Start session')
            : reconnect
            ? context.t('デモに再接続', 'Reconnect demo')
            : context.t('疑似フリップを生成', 'Generate demo flip'),
      ),
    );
    final receipt = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: _saving || _saveFailed || result != null
          ? _CaptureResult(
              saving: _saving,
              saveFailed: _saveFailed,
              result: result,
              pending: pending,
              onReview: result == null
                  ? null
                  : () => showJudgmentFeedback(context, controller, result),
            )
          : const SizedBox.shrink(),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(27),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: const Color(0xff101310),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xff141814), Color(0xff101412), Color(0xff101b19)],
            stops: [0, 0.5, 1],
          ),
          borderRadius: BorderRadius.circular(27),
          border: Border.all(color: const Color(0xff363e32)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 710;
            final compact = constraints.maxWidth < 405;
            final display = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: flightLime,
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        active
                            ? context.mode(session.mode, demo: demo)
                            : context.date(controller.now),
                        style: const TextStyle(
                          color: Color(0xffc6d2bc),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (active)
                      TextButton.icon(
                        onPressed: _busy ? null : _finish,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xffe3ecd9),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        icon: const Icon(Icons.stop_rounded, size: 15),
                        label: Text(context.t('計測を終了', 'End session')),
                      ),
                  ],
                ),
                SizedBox(height: active ? 2 : 15),
                Text(
                  active
                      ? context.t('計測中', 'Recording')
                      : context.t('今日のフリップ', 'Today’s flips'),
                  style: TextStyle(
                    color: const Color(0xfff5f7ee),
                    fontSize: wide
                        ? 58
                        : compact
                        ? 35
                        : 44,
                    height: 1.07,
                    letterSpacing: wide ? -3.4 : -1.9,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (wide || active) ...[
                  const SizedBox(height: 11),
                  Text(
                    active
                        ? player?.name ?? context.t('未割り当て', 'Unassigned')
                        : context.t(
                            'センサーの動きから着地を判定',
                            'Track landings from sensor motion',
                          ),
                    style: const TextStyle(
                      color: Color(0xffb5c6ac),
                      fontSize: 13,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            );
            final controls = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!active || demo) action,
                if (active) ...[const SizedBox(height: 10), receipt],
              ],
            );
            if (!wide) {
              return Padding(
                padding: EdgeInsets.all(compact ? 18 : 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    display,
                    SizedBox(height: active ? 170 : 222, child: scene),
                    controls,
                  ],
                ),
              );
            }
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 38, vertical: 22),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        display,
                        SizedBox(height: active ? 19 : 26),
                        controls,
                      ],
                    ),
                  ),
                  const SizedBox(width: 24),
                  Expanded(flex: 6, child: SizedBox(height: 314, child: scene)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CaptureResult extends StatelessWidget {
  const _CaptureResult({
    required this.saving,
    required this.saveFailed,
    required this.result,
    required this.pending,
    required this.onReview,
  });

  final bool saving, saveFailed, pending;
  final FlipRecord? result;
  final VoidCallback? onReview;

  @override
  Widget build(BuildContext context) {
    final outcome = result?.outcome;
    final hasResult = !saving && !saveFailed && outcome != null;
    final color = hasResult
        ? outcomeColor(outcome)
        : saveFailed
        ? attemptsColor
        : const Color(0xffe0ead4);
    final title = hasResult
        ? context.outcome(outcome)
        : saveFailed
        ? context.t('保存できませんでした', 'Could not save the flip')
        : context.t('判定中…', 'Scoring…');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.32)),
      ),
      child: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Row(
          children: [
            Icon(
              hasResult
                  ? outcomeIcon(outcome)
                  : saveFailed
                  ? Icons.error_outline_rounded
                  : Icons.sensors_rounded,
              size: 19,
              color: color,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (hasResult)
                        Text(
                          pending
                              ? context.t('同期待ち', 'Awaiting sync')
                              : context.t('記録済み', 'Saved'),
                          style: const TextStyle(
                            color: Color(0xffc8d7ae),
                            fontSize: 11,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (hasResult)
              IconButton(
                onPressed: onReview,
                color: const Color(0xffe0ead4),
                tooltip: context.t('判定を確認・修正', 'Review judgment'),
                icon: const Icon(Icons.help_outline_rounded),
              )
            else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

class _StartDialog extends StatefulWidget {
  const _StartDialog(this.controller);
  final FlipController controller;

  @override
  State<_StartDialog> createState() => _StartDialogState();
}

class _StartDialogState extends State<_StartDialog> {
  Object player = PlayerChoice.unassigned;
  CaptureMode mode = CaptureMode.automatic;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('新しい計測', 'New session')),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlayerFilter(
              players: widget.controller.players,
              value: player,
              allowAll: false,
              allowUnassigned: true,
              onChanged: (value) => player = value,
            ),
            const SizedBox(height: 14),
            RadioGroup<CaptureMode>(
              groupValue: mode,
              onChanged: (value) {
                if (value != null) setState(() => mode = value);
              },
              child: Column(
                children: [
                  for (final item in const [
                    CaptureMode.automatic,
                    CaptureMode.offline,
                  ])
                    RadioListTile<CaptureMode>(
                      title: Text(
                        context.mode(
                          item,
                          demo: widget.controller.isDemoDevice,
                        ),
                      ),
                      contentPadding: EdgeInsets.zero,
                      value: item,
                    ),
                ],
              ),
            ),
            if (widget.controller.isDemoDevice)
              Text(
                mode == CaptureMode.offline
                    ? context.t(
                        '疑似フリップをセンサー側の記録として保存し、デモ接続時に同期します。',
                        'Demo flips are queued as sensor records and sync when the demo connects.',
                      )
                    : context.t(
                        '疑似データから判定します。実物のセンサーには接続しません。',
                        'Synthetic data is used for scoring. No physical device is connected.',
                      ),
                style: TextStyle(color: context.muted),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.t('キャンセル', 'Cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (
          mode,
          player is String ? player as String : null,
        )),
        child: Text(context.t('開始', 'Start')),
      ),
    ],
  );
}
