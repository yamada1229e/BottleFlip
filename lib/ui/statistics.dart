import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';
import 'graphics.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage(this.controller, {super.key});
  final FlipController controller;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  Object player = PlayerChoice.all;
  Period period = Period.week;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final selection =
        player is String && controller.player(player as String) == null
        ? PlayerChoice.all
        : player;
    final allRecords = forPeriod(
      controller.data.records,
      period,
      controller.now,
    );
    final selected = filterPlayer(allRecords, selection);
    final stats = FlipStats.from(selected);
    final points = trend(selected, period, controller.now);
    return PageBody(
      storageKey: 'statistics',
      children: [
        PageHeading(
          context.t('統計', 'Statistics'),
          subtitle: context.t(
            '期間ごとの推移とユーザー別の成績',
            'Track progress and compare player results.',
          ),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 7,
            children: [
              for (final value in Period.values)
                ChoiceChip(
                  label: Text(context.period(value)),
                  selected: period == value,
                  onSelected: (_) => setState(() => period = value),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 310),
            child: PlayerFilter(
              players: controller.players,
              value: selection,
              onChanged: (value) => setState(() => player = value),
            ),
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 730 ? 3 : 2;
            final width = (constraints.maxWidth - (columns - 1) * 10) / columns;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (label, value, color, icon) in [
                  (
                    context.t('挑戦回数', 'Attempts'),
                    '${stats.attempts}',
                    attemptsColor,
                    Icons.repeat_rounded,
                  ),
                  (
                    context.t('成功率', 'Success rate'),
                    '${(stats.rate * 100).round()}%',
                    uprightColor,
                    Icons.track_changes_outlined,
                  ),
                  (
                    context.outcome(Outcome.upright),
                    '${stats.upright}',
                    uprightColor,
                    Icons.check_circle_outline,
                  ),
                  (
                    context.outcome(Outcome.cap),
                    '${stats.caps}',
                    capColor,
                    Icons.north_rounded,
                  ),
                  (
                    context.t('最高連続成功', 'Best streak'),
                    '${stats.best}',
                    playerColors[4],
                    Icons.local_fire_department_outlined,
                  ),
                  (
                    context.t('最高キャップ連続', 'Best cap streak'),
                    '${stats.bestCap}',
                    capColor,
                    Icons.bolt_rounded,
                  ),
                ])
                  SizedBox(
                    width: width,
                    child: _Metric(label, value, color, icon),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
        _TrendCard(points, period),
        const SizedBox(height: 22),
        _Ranking(controller.players, allRecords),
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value, this.color, this.icon);
  final String label, value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Surface(
    padding: const EdgeInsets.all(15),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: context.readable(color)),
        const SizedBox(height: 5),
        Text(
          value,
          style: const TextStyle(
            fontSize: 27,
            letterSpacing: -0.8,
            fontWeight: FontWeight.w900,
          ),
        ),
        Text(label, style: TextStyle(color: context.muted, fontSize: 12)),
      ],
    ),
  );
}

class _TrendCard extends StatelessWidget {
  const _TrendCard(this.points, this.period);
  final List<TrendPoint> points;
  final Period period;

  String _label(BuildContext context, DateTime date) => switch (period) {
    Period.day => '${date.hour.toString().padLeft(2, '0')}:00',
    Period.week ||
    Period.month => MaterialLocalizations.of(context).formatShortDate(date),
    Period.all => MaterialLocalizations.of(context).formatMonthYear(date),
  };

  @override
  Widget build(BuildContext context) => Surface(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(context.t('アクティビティの推移', 'Activity over time')),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            StatusPill(
              context.t('挑戦回数', 'Attempts'),
              color: attemptsColor,
              icon: Icons.circle,
            ),
            StatusPill(
              context.t('成功回数', 'Successful flips'),
              color: uprightColor,
              icon: Icons.circle,
            ),
          ],
        ),
        const SizedBox(height: 15),
        if (points.isEmpty || !points.any((point) => point.attempts > 0))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 42),
            child: Center(
              child: Text(
                context.t('この期間に挑戦の記録がありません', 'No attempts in this period'),
                style: TextStyle(color: context.muted),
              ),
            ),
          )
        else ...[
          Semantics(
            label: context.t(
              '期間別の挑戦と成功の推移',
              'Attempts and successes over time',
            ),
            child: LineGraph(
              series: [
                [for (final point in points) point.attempts.toDouble()],
                [for (final point in points) point.successes.toDouble()],
              ],
              colors: const [attemptsColor, uprightColor],
              height: 148,
            ),
          ),
          const SizedBox(height: 7),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _label(context, points.first.at),
                style: TextStyle(color: context.muted, fontSize: 11),
              ),
              if (points.length > 1)
                Text(
                  _label(context, points.last.at),
                  style: TextStyle(color: context.muted, fontSize: 11),
                ),
            ],
          ),
        ],
      ],
    ),
  );
}

class _Ranking extends StatelessWidget {
  const _Ranking(this.players, this.records);
  final List<Player> players;
  final Iterable<FlipRecord> records;

  @override
  Widget build(BuildContext context) {
    final ranking =
        [
          for (final player in players)
            (
              player,
              FlipStats.from(records.where((r) => r.playerId == player.id)),
            ),
        ]..sort((a, b) {
          final successes = b.$2.successes.compareTo(a.$2.successes);
          if (successes != 0) return successes;
          final rate = b.$2.rate.compareTo(a.$2.rate);
          return rate == 0 ? a.$1.name.compareTo(b.$1.name) : rate;
        });
    ranking.removeWhere((entry) => entry.$2.attempts == 0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeading(context.t('ユーザーランキング', 'Player rankings')),
        Surface(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: ranking.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(
                    context.t(
                      'この期間にユーザーへ割り当てられた挑戦はありません',
                      'No attempts assigned to players for this period',
                    ),
                    style: TextStyle(color: context.muted),
                  ),
                )
              : Column(
                  children: [
                    for (final (index, (player, stats)) in ranking.indexed)
                      ListTile(
                        leading: PlayerAvatar(player),
                        title: Text(
                          '${index + 1}.  ${player.name}',
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          context.t(
                            '${stats.attempts} 回挑戦 · ${(stats.rate * 100).round()}% 成功',
                            '${stats.attempts} attempts · ${(stats.rate * 100).round()}% success',
                          ),
                        ),
                        trailing: Text(
                          context.t(
                            '${stats.successes} 回成功',
                            '${stats.successes} landed',
                          ),
                          style: TextStyle(
                            color: context.signal,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
