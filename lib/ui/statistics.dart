import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'competition_pages.dart';
import 'design.dart';
import 'insights_panel.dart';
import 'graphics.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage(this.controller, {super.key});
  final FlipController controller;

  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  Object player = PlayerChoice.all;
  late Period period =
      Period.values
          .where(
            (value) =>
                value.name == widget.controller.preferences.statisticsPeriod,
          )
          .firstOrNull ??
      Period.week;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final selection =
        player is String && controller.player(player as String) == null
        ? PlayerChoice.all
        : player;
    final selectedAll = filterPlayer(controller.data.records, selection);
    final selected = forPeriod(selectedAll, period, controller.now);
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
                  onSelected: (_) async {
                    final saved = await perform(
                      context,
                      () => controller.setPreferences(
                        (p) => p.copyWith(statisticsPeriod: value.name),
                      ),
                    );
                    if (saved && mounted) setState(() => period = value);
                  },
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
            final minimum = MediaQuery.textScalerOf(context).scale(133);
            final columns = ((constraints.maxWidth + 10) / (minimum + 10)).floor().clamp(1, 3);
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
                    '${stats.upright} · ${(stats.uprightRate * 100).round()}%',
                    uprightColor,
                    Icons.check_circle_outline,
                  ),
                  (
                    context.outcome(Outcome.cap),
                    '${stats.caps} · ${(stats.capRate * 100).round()}%',
                    capColor,
                    Icons.north_rounded,
                  ),
                  (
                    context.outcome(Outcome.miss),
                    '${stats.misses}',
                    attemptsColor,
                    Icons.close_rounded,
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
        InsightsPanel(controller, selectedAll, period, selection),
        Surface(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.leaderboard_outlined),
            title: Text(context.t('ユーザーランキング', 'Player rankings')),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => openRankings(context, controller),
          ),
        ),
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
    Period.year ||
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
