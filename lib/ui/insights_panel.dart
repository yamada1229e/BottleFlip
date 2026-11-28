import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/competition.dart';
import '../domain/insights.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'competition_pages.dart';
import 'design.dart';
import 'session_setup.dart';

String insightText(BuildContext context, PracticeInsight insight) =>
    switch (insight) {
      PracticeInsight.insufficient => context.t(
        'この期間はデータが不足しています。20回以上の挑戦から分析します。',
        'Analysis needs at least 20 attempts in this period.',
      ),
      PracticeInsight.steadierCap => context.t(
        '通常成功と比べてキャップ成功が少ないため、キャップ着地に絞った練習を試せます。',
        'Cap landings are infrequent. You could try a session focused on cap landings.',
      ),
      PracticeInsight.regularLanding => context.t(
        '成功率が30%未満です。通常着地を狙う短い練習から変化を確認できます。',
        'Success is below 30%. Compare results after a short practice focused on upright landings.',
      ),
      PracticeInsight.practiceVolume => context.t(
        '前期間より挑戦が少なめです。期間の進み具合も確認してから比較してください。',
        'There are fewer attempts than last period. Consider how much of each period has elapsed.',
      ),
      PracticeInsight.maintain => context.t(
        '同じ条件で続けると、期間ごとの変化を比較しやすくなります。',
        'Practising under similar conditions makes changes easier to compare.',
      ),
    };

class InsightsPanel extends StatefulWidget {
  const InsightsPanel(
    this.controller,
    this.rows,
    this.period,
    this.selection, {
    super.key,
  });
  final FlipController controller;
  final Iterable<FlipRecord> rows;
  final Period period;
  final Object selection;
  @override
  State<InsightsPanel> createState() => _InsightsPanelState();
}

class _InsightsPanelState extends State<InsightsPanel> {
  AnalysisDimension _dimension = AnalysisDimension.bottles;
  bool _expanded = false;

  String _dimensionLabel(BuildContext context, AnalysisDimension dimension) =>
      switch (dimension) {
        AnalysisDimension.bottles => context.t('ボトル', 'Bottle'),
        AnalysisDimension.water => context.t('水量', 'Water amount'),
        AnalysisDimension.time => context.t('時間帯', 'Time of day'),
        AnalysisDimension.mode => context.t('計測方式', 'Capture mode'),
        AnalysisDimension.session => context.t('セッション', 'Session'),
      };

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final all = widget.rows;
    final now = controller.now;
    final comparison = comparePeriods(all, widget.period, now);
    final current = comparison.current, previous = comparison.previous;
    final visible = forPeriod(all, widget.period, now);
    final data = controller.data;
    final sessions = {for (final item in data.sessions) item.id: item};
    final bottles = {for (final item in data.bottles) item.id: item.name};
    final unknown = context.t('未設定', 'Unspecified');

    String cluster(FlipRecord record) => switch (_dimension) {
      AnalysisDimension.bottles => record.bottleId ?? '',
      AnalysisDimension.water => record.waterMl?.toString() ?? '',
      AnalysisDimension.time => (record.at.toLocal().hour ~/ 6 * 6).toString(),
      AnalysisDimension.mode => record.mode.name,
      AnalysisDimension.session => record.sessionId,
    };

    final groups = breakdown(visible, cluster).entries.toList();
    final historyNames = <String, String>{};
    if (_dimension == AnalysisDimension.bottles) {
      for (final item in visible) {
        if (item.bottleId != null && item.bottleName != null) {
          historyNames[item.bottleId!] = item.bottleName!;
        }
      }
    }
    String groupName(String key) {
      if (key.isEmpty) return unknown;
      return switch (_dimension) {
        AnalysisDimension.bottles =>
          bottles[key] ?? historyNames[key] ?? unknown,
        AnalysisDimension.water => '$key mL',
        AnalysisDimension.time =>
          '${key.padLeft(2, '0')}:00 – ${(int.parse(key) + 6).toString().padLeft(2, '0')}:00',
        AnalysisDimension.mode => context.mode(CaptureMode.values.byName(key)),
        AnalysisDimension.session =>
          sessions[key] != null
              ? '${context.dateTime(sessions[key]!.started)} · ${context.sessionKind(sessions[key]!.plan.kind)}'
              : context.t('旧セッション', 'Earlier session'),
      };
    }

    final matches = data.sessions.where((item) {
      if (!item.plan.competitive || item.end != SessionEnd.completed) {
        return false;
      }
      final end = item.ended!;
      final startOfRange = comparison.start, endOfRange = comparison.end;
      if (startOfRange != null &&
          (end.isBefore(startOfRange) || !end.isBefore(endOfRange!))) {
        return false;
      }
      final player = widget.selection;
      if (player == PlayerChoice.all) return true;
      return item.competitors.any(
        (member) =>
            !item.forfeits.contains(member.id) &&
            member.playerId == (player is String ? player : null),
      );
    }).toList();
    final recordsByMatch = <String, List<FlipRecord>>{};
    for (final row in data.records.where(
      (record) => record.competitorId != null,
    )) {
      recordsByMatch.putIfAbsent(row.sessionId, () => []).add(row);
    }
    final wins = matches.where((item) {
      final victor = winnerOf(item, recordsByMatch[item.id] ?? const []);
      final player = widget.selection;
      return victor != null &&
          (player == PlayerChoice.all ||
              victor.playerId == (player is String ? player : null));
    }).length;
    final range = comparison.start == null
        ? context.period(Period.all)
        : '${context.date(comparison.start!)} – ${context.date(offsetDay(comparison.end!, -1))}';
    final change =
        previous == null || previous.attempts == 0 || current.attempts == 0
        ? null
        : (current.rate - previous.rate) * 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionHeading(
                context.t('期間比較と練習アドバイス', 'Comparison and practice insights'),
              ),
              const SizedBox(height: 8),
              Text(
                '$range · ${context.t('${current.attempts}回挑戦', '${current.attempts} attempts')}',
              ),
              if (previous != null)
                Text(
                  context.t(
                    '前期間 ${previous.attempts}回 · 成功率 ${(previous.rate * 100).toStringAsFixed(1)}%',
                    'Previous period ${previous.attempts} attempts · ${(previous.rate * 100).toStringAsFixed(1)}% success',
                  ),
                ),
              if (change != null)
                Text(
                  context.t(
                    '成功率の差 ${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}ポイント',
                    'Success-rate change ${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)} points',
                  ),
                ),
              const SizedBox(height: 8),
              Text(insightText(context, practiceInsight(comparison))),
            ],
          ),
        ),
        Surface(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<AnalysisDimension>(
                isExpanded: true,
                initialValue: _dimension,
                decoration: InputDecoration(
                  labelText: context.t('内訳', 'Break down by'),
                ),
                items: [
                  for (final value in AnalysisDimension.values)
                    DropdownMenuItem(
                      value: value,
                      child: Text(_dimensionLabel(context, value)),
                    ),
                ],
                onChanged: (value) => setState(() {
                  _dimension = value!;
                  _expanded = false;
                }),
              ),
              if (groups.isEmpty)
                Text(context.t('この期間の対象データがありません', 'No data for this period')),
              for (final item in _expanded ? groups : groups.take(8))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(groupName(item.key)),
                  subtitle: Text(
                    context.t(
                      '${item.value.attempts}回 · 通常 ${item.value.upright} · キャップ ${item.value.caps}',
                      '${item.value.attempts} attempts · ${item.value.upright} upright · ${item.value.caps} cap',
                    ),
                  ),
                  trailing: Text(
                    '${(item.value.rate * 100).toStringAsFixed(1)}%',
                  ),
                ),
              if (groups.length > 8)
                TextButton(
                  onPressed: () => setState(() => _expanded = !_expanded),
                  child: Text(
                    _expanded
                        ? context.t('一部を表示', 'Show fewer')
                        : context.t('すべて表示', 'Show all'),
                  ),
                ),
            ],
          ),
        ),
        Surface(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.emoji_events_outlined),
            title: Text(context.t('対戦成績', 'Match results')),
            subtitle: Text(
              context.t(
                '${matches.length}戦 · $wins 勝',
                '${matches.length} matches · $wins wins',
              ),
            ),
            onTap: () => openTraining(context, controller, versus: true),
          ),
        ),
      ],
    );
  }
}
