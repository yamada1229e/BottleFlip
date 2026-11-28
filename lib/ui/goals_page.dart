import 'package:material_ui/material_ui.dart';

import '../domain/goals.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';
import 'graphics.dart';

Future<void> openGoals(
  BuildContext context,
  FlipController controller, {
  String? player,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => GoalsPage(controller, player: player),
  ),
);

String goalPeriodLabel(BuildContext context, GoalPeriod period) =>
    switch (period) {
      GoalPeriod.daily => context.t('毎日', 'Daily'),
      GoalPeriod.weekly => context.t('週間', 'Weekly'),
      GoalPeriod.monthly => context.t('月間', 'Monthly'),
      GoalPeriod.yearly => context.t('年間', 'Yearly'),
    };

class GoalsPage extends StatefulWidget {
  const GoalsPage(this.controller, {this.player, super.key});
  final FlipController controller;
  final String? player;
  @override
  State<GoalsPage> createState() => _GoalsPageState();
}

class _GoalsPageState extends State<GoalsPage> {
  late String? _player = widget.player;
  GoalPeriod _period = GoalPeriod.daily;

  Future<void> _edit(GoalTargets? targets, {GoalTargets? suggestion}) =>
      showDialog<void>(
        context: context,
        builder: (_) => _GoalEditor(
          widget.controller,
          _player,
          _period,
          suggestion ?? targets,
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final data = controller.data, today = controller.now;
      final player = controller.player(_player)?.id;
      final state = goalStatus(data, player, _period, today);
      final target = state.rule?.targets;
      final suggestion = suggestedGoal(
        data.records.where((item) => player == null || item.playerId == player),
        _period,
        today,
      );
      final history =
          data.journal.hits
              .where((hit) => hit.playerId == player && hit.period == _period)
              .toList()
            ..sort((a, b) => b.start.compareTo(a.start));
      return Scaffold(
        appBar: AppBar(title: Text(context.t('目標', 'Goals'))),
        body: PageBody(
          storageKey: 'goals',
          children: [
            PlayerFilter(
              players: controller.players,
              value: player ?? PlayerChoice.all,
              onChanged: (choice) =>
                  setState(() => _player = choice is String ? choice : null),
            ),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final period in GoalPeriod.values)
                  ChoiceChip(
                    label: Text(goalPeriodLabel(context, period)),
                    selected: _period == period,
                    onSelected: (_) => setState(() => _period = period),
                  ),
              ],
            ),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SectionHeading(context.t('現在の進捗', 'Current progress')),
                  const SizedBox(height: 10),
                  if (target == null)
                    Text(
                      context.t('この期間の目標を設定できます', 'Set a goal for this period'),
                    )
                  else ...[
                    Center(child: ActivityRings(state.stats, targets: target)),
                    for (final (label, actual, goal) in [
                      (
                        context.t('挑戦回数', 'Attempts'),
                        state.stats.attempts,
                        target.attempts,
                      ),
                      (
                        context.outcome(Outcome.upright),
                        state.stats.upright,
                        target.upright,
                      ),
                      (
                        context.outcome(Outcome.cap),
                        state.stats.caps,
                        target.caps,
                      ),
                    ])
                      if (goal > 0)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          title: Text(label),
                          trailing: Text('$actual / $goal'),
                        ),
                  ],
                  if (state.hit != null)
                    StatusPill(
                      context.notice(Notice.goal),
                      color: uprightColor,
                      icon: Icons.check_circle,
                    ),
                  if (_period == GoalPeriod.daily)
                    Text(
                      context.t(
                        '連続達成 ${goalStreak(data.journal.hits, player, today)} 日',
                        '${goalStreak(data.journal.hits, player, today)}-day goal streak',
                      ),
                    ),
                  TextButton.icon(
                    onPressed: () => _edit(target),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(context.t('目標を設定', 'Set goal')),
                  ),
                ],
              ),
            ),
            if (suggestion != null)
              Surface(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.auto_graph),
                  title: Text(
                    context.t('過去の練習からの提案', 'Suggested from completed periods'),
                  ),
                  subtitle: Text(
                    context.t(
                      '挑戦 ${suggestion.attempts} · 通常 ${suggestion.upright} · キャップ ${suggestion.caps}',
                      '${suggestion.attempts} attempts · ${suggestion.upright} upright · ${suggestion.caps} cap',
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _edit(target, suggestion: suggestion),
                ),
              ),
            SectionHeading(context.t('達成履歴', 'Goal history')),
            if (history.isEmpty)
              Text(context.t('達成履歴がありません', 'No completed goals yet')),
            for (final hit in history)
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: Text(context.date(hit.start)),
                subtitle: Text(context.dateTime(hit.reachedAt)),
                trailing: Text(
                  '${hit.targets.attempts} · ${hit.targets.upright} · ${hit.targets.caps}',
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _GoalEditor extends StatefulWidget {
  const _GoalEditor(this.controller, this.player, this.period, this.targets);
  final FlipController controller;
  final String? player;
  final GoalPeriod period;
  final GoalTargets? targets;

  @override
  State<_GoalEditor> createState() => _GoalEditorState();
}

class _GoalEditorState extends State<_GoalEditor> {
  late final _values = [
    for (final value in [
      widget.targets?.attempts,
      widget.targets?.upright,
      widget.targets?.caps,
    ])
      TextEditingController(text: '${value ?? 0}'),
  ];
  int _weekday = 0;
  bool _saving = false;
  @override
  void dispose() {
    for (final item in _values) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final numbers = _values
        .map((item) => int.tryParse(item.text.trim()))
        .toList();
    if (numbers.any((value) => value == null || value < 0 || value > 1000000) ||
        numbers.every((value) => value == 0)) {
      message(
        context,
        context.t('1つ以上の有効な目標を入力してください', 'Enter at least one positive target'),
      );
      return;
    }
    setState(() => _saving = true);
    final saved = await perform(
      context,
      () => widget.controller.saveGoal(
        widget.player,
        widget.period,
        _weekday,
        GoalTargets(numbers[0]!, numbers[1]!, numbers[2]!),
      ),
    );
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final titles = [
      context.t('挑戦回数', 'Attempts'),
      context.outcome(Outcome.upright),
      context.outcome(Outcome.cap),
    ];
    final starts = nextGoalEffective(
      widget.controller.data.journal.goals,
      widget.player,
      widget.period,
      _weekday,
      widget.controller.now,
    );
    return AlertDialog(
      title: Text(goalPeriodLabel(context, widget.period)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.period == GoalPeriod.daily)
              DropdownButtonFormField<int>(
                isExpanded: true,
                initialValue: _weekday,
                decoration: InputDecoration(
                  labelText: context.t('曜日', 'Weekday'),
                ),
                items: [
                  DropdownMenuItem(
                    value: 0,
                    child: Text(context.t('すべての曜日', 'Every day')),
                  ),
                  for (var i = 1; i <= 7; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(
                        MaterialLocalizations.of(context).narrowWeekdays[i % 7],
                      ),
                    ),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _weekday = value!),
              ),
            for (final (index, title) in titles.indexed)
              TextField(
                controller: _values[index],
                enabled: !_saving,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: title),
              ),
            const SizedBox(height: 12),
            Text(
              context.t(
                '適用日 ${context.date(starts)}',
                'Effective ${context.date(starts)}',
              ),
            ),
            Text(context.t('0 の項目は達成条件から外れます。', 'A zero target is skipped.')),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(context.t('キャンセル', 'Cancel')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(context.t('目標を保存', 'Save goal')),
        ),
      ],
    );
  }
}
