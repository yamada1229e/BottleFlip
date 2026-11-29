import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/competition.dart';
import '../domain/goals.dart';
import '../domain/insights.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'bottle_thumbnail.dart';
import 'bottles.dart';
import 'competition_pages.dart';
import 'design.dart';
import 'goals_page.dart';
import 'home_layout.dart';
import 'insights_panel.dart';
import 'planner.dart';
import 'statistics.dart';
import 'session_setup.dart';
import 'videos.dart';
import 'capture.dart';
import 'graphics.dart';

class HomePage extends StatefulWidget {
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
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String? _player;
  FlipController get controller => widget.controller;

  Future<void> _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final data = controller.data;
    final player = controller.player(_player)?.id;
    final records = data.records.where(
      (record) => player == null || record.playerId == player,
    );
    late final today = goalStatus(
      data,
      player,
      GoalPeriod.daily,
      controller.now,
    );
    late final current = FlipStats.from(records);
    late final badges = profileAchievements(data, player: player);
    late final latest = badges.where((badge) => badge.unlocked).toList()
      ..sort((a, b) => b.unlockedAt!.compareTo(a.unlockedAt!));
    late final target = nextBadge(badges);
    final layout = data.journal.layoutFor(player);
    final cards = layout.order
        .where((item) => !layout.hidden.contains(item))
        .toList();
    final active = controller.currentMode;
    final now = controller.now;

    Widget tile(
      HomeCard item,
      String caption,
      IconData icon,
      VoidCallback? tap, {
      Widget? detail,
    }) => Surface(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: _TileIcon(icon: icon, color: context.signal),
        title: Text(
          homeCardLabel(context, item),
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [Text(caption), ?detail],
        ),
        trailing: tap == null ? null : const Icon(Icons.chevron_right),
        onTap: tap,
      ),
    );

    Widget card(HomeCard item) {
      void stats() => _push(
        Scaffold(
          appBar: AppBar(title: Text(context.t('詳細統計', 'Detailed statistics'))),
          body: StatisticsPage(controller),
        ),
      );
      switch (item) {
        case HomeCard.rings:
          return _ActivityCard(
            today.stats,
            current,
            today.rule?.targets,
            () => openGoals(context, controller, player: player),
          );
        case HomeCard.attempts:
          return tile(item, '${today.stats.attempts}', Icons.repeat, stats);
        case HomeCard.upright:
          return tile(
            item,
            '${today.stats.upright} · ${(today.stats.uprightRate * 100).round()}%',
            Icons.check_circle_outline,
            stats,
          );
        case HomeCard.caps:
          return tile(
            item,
            '${today.stats.caps} · ${(today.stats.capRate * 100).round()}%',
            Icons.north,
            stats,
          );
        case HomeCard.matches:
          final match = data.sessions.reversed
              .where(
                (item) =>
                    item.plan.competitive &&
                    (player == null ||
                        item.competitors.any(
                          (person) => person.playerId == player,
                        )),
              )
              .firstOrNull;
          final winner = match == null ? null : winnerOf(match, data.records);
          return tile(
            item,
            match == null
                ? context.t('対戦履歴はありません', 'No matches yet')
                : winner == null
                ? context.dateTime(match.started)
                : context.t(
                    '${context.competitorName(winner)} の勝利',
                    '${context.competitorName(winner)} wins',
                  ),
            Icons.emoji_events_outlined,
            () => openTraining(context, controller, versus: true),
          );
        case HomeCard.videos:
          final last = data.journal.videos.reversed
              .where((item) => player == null || item.playerId == player)
              .firstOrNull;
          return tile(
            item,
            last == null
                ? context.t('ライブラリを開いて確認', 'Open library')
                : context.dateTime(last.at),
            Icons.video_library_outlined,
            controller.videos.supported
                ? () => _push(VideosPage(controller, player: player))
                : null,
          );
        case HomeCard.bottles:
          final favorites = controller.bottles
              .where((item) => item.favorite)
              .take(3)
              .toList();
          return tile(
            item,
            favorites.isEmpty
                ? context.t('お気に入りがありません', 'No favorites')
                : favorites.map((item) => item.name).join(' · '),
            Icons.water_drop_outlined,
            () => _push(BottlesPage(controller)),
            detail: favorites.isEmpty
                ? null
                : Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Wrap(
                      spacing: 6,
                      children: [
                        for (final bottle in favorites) BottleThumbnail(bottle),
                      ],
                    ),
                  ),
          );
        case HomeCard.nextBadge:
          return tile(
            item,
            target == null
                ? context.t('表示中の実績を達成済み', 'Visible badges completed')
                : '${target.badge.name} · ${target.value}/${target.badge.goal}',
            Icons.stars_outlined,
            widget.onAchievements,
          );
        case HomeCard.ranking:
          final first = rankings(
            data,
            Period.week,
            RankingMetric.attempts,
            now,
          ).firstOrNull;
          return tile(
            item,
            first == null
                ? context.t('集計対象の記録がありません', 'No ranked attempts')
                : '${first.player.name} · ${first.value}',
            Icons.leaderboard_outlined,
            () => openRankings(context, controller),
          );
        case HomeCard.schedule:
          final upcoming = [
            for (final item in data.journal.schedules)
              if (player == null ||
                  item.playerId == null ||
                  item.playerId == player)
                if (upcomingPractice(item, now) case final date?) (item, date),
          ]..sort((a, b) => a.$2.compareTo(b.$2));
          final next = upcoming.firstOrNull;
          return tile(
            item,
            next == null
                ? context.t('予定はありません', 'No scheduled practices')
                : '${next.$1.title} · ${context.dateTime(next.$2)}',
            Icons.event_outlined,
            () => openPlanner(context, controller, player: player),
          );
        case HomeCard.analysis:
          return tile(
            item,
            insightText(
              context,
              practiceInsight(comparePeriods(records, Period.week, now)),
            ),
            Icons.query_stats,
            stats,
          );
      }
    }

    return PageBody(
      storageKey: 'home',
      slivers: [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.crossAxisExtent >= 720 ? 2 : 1;
            final cardWidth =
                (constraints.crossAxisExtent - 12 * (columns - 1)) / columns;
            final rows = (cards.length / columns).ceil();
            return SliverList.builder(
              itemCount: rows + 1,
              itemBuilder: (context, row) {
                if (row == rows) {
                  return _OverviewCard(
                    controller: controller,
                    unassigned: records
                        .where(
                          (record) =>
                              record.playerId == null &&
                              record.competitorId == null,
                        )
                        .length,
                    badge: latest.firstOrNull,
                    onUnassigned: widget.onUnassigned,
                    onAchievements: widget.onAchievements,
                    onDevice: widget.onDevice,
                  );
                }
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(
                    spacing: 12,
                    children: [
                      for (final item
                          in cards.skip(row * columns).take(columns))
                        SizedBox(width: cardWidth, child: card(item)),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ],
      children: [
        Surface(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _TileIcon(icon: Icons.sensors, color: uprightColor),
            title: Text(context.t('計測と録画', 'Measurement & recording')),
            subtitle: Text(
              active != null
                  ? context.mode(active)
                  : controller.session != null
                  ? context.t('一時停止', 'Paused')
                  : context.capturePreference(
                      controller.preferences.capturePreference,
                    ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openCapture(context, controller),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ActionChip(
              avatar: const Icon(Icons.groups_outlined),
              label: Text(context.t('対戦', 'Matches')),
              onPressed: () => openTraining(context, controller, versus: true),
            ),
            ActionChip(
              avatar: const Icon(Icons.event_outlined),
              label: Text(context.t('カレンダー', 'Calendar')),
              onPressed: () => openPlanner(context, controller, player: player),
            ),
            ActionChip(
              avatar: const Icon(Icons.leaderboard_outlined),
              label: Text(context.t('ランキング', 'Rankings')),
              onPressed: () => openRankings(context, controller),
            ),
            ActionChip(
              avatar: const Icon(Icons.tune),
              label: Text(context.t('ホームの表示', 'Customize home')),
              onPressed: () => editHomeLayout(context, controller, player),
            ),
          ],
        ),
        const SizedBox(height: 18),
        PlayerFilter(
          players: controller.players,
          value: player ?? PlayerChoice.all,
          onChanged: (value) =>
              setState(() => _player = value is String ? value : null),
        ),
        const SizedBox(height: 12),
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
  const _ActivityCard(this.today, this.current, this.targets, this.onGoals);
  final FlipStats today, current;
  final GoalTargets? targets;
  final VoidCallback onGoals;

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
            if (constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(280)) {
              return Column(
                children: [
                  ActivityRings(today, targets: targets),
                  metrics,
                ],
              );
            }
            return Row(
              children: [
                SizedBox(
                  width: (constraints.maxWidth * 0.43).clamp(100, 178),
                  height: 153,
                  child: FittedBox(
                    fit: BoxFit.contain,
                    child: ActivityRings(today, targets: targets),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: metrics),
              ],
            );
          },
        ),
        TextButton.icon(
          onPressed: onGoals,
          icon: const Icon(Icons.track_changes),
          label: Text(context.t('目標', 'Goals')),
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
