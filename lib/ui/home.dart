import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';
import 'capture.dart';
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
        Surface(
          child: ListTile(
            leading: const Icon(Icons.sensors),
            title: Text(context.t('計測と録画', 'Measurement & recording')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openCapture(context, controller),
          ),
        ),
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
        ? controller.status.name ?? 'BLE'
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
