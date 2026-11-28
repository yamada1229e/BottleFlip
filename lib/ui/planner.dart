import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/goals.dart';
import '../domain/insights.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'competition_pages.dart';
import 'design.dart';
import 'goals_page.dart';
import 'graphics.dart';
import 'history.dart';
import 'session_setup.dart';
import 'videos.dart';

Future<void> openPlanner(
  BuildContext context,
  FlipController controller, {
  String? player,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => PlannerPage(controller, player: player),
  ),
);

class PlannerPage extends StatefulWidget {
  const PlannerPage(this.controller, {this.player, super.key});
  final FlipController controller;
  final String? player;
  @override
  State<PlannerPage> createState() => _PlannerPageState();
}

class _PlannerPageState extends State<PlannerPage> {
  late DateTime _selected = dayOf(widget.controller.now);
  late DateTime _month = DateTime(_selected.year, _selected.month);
  late String? _player = widget.player;
  FlipController get controller => widget.controller;

  Future<void> _edit([ScheduledPractice? event]) => showDialog<void>(
    context: context,
    builder: (_) => _PracticeEditor(controller, _selected, _player, event),
  );

  void _changeMonth(int amount) {
    final desired = DateTime(_month.year, _month.month + amount);
    setState(() {
      _month = desired;
      _selected = desired;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final owner = controller.player(_player)?.id;
      final records = controller.data.records.where(
        (item) => owner == null || item.playerId == owner,
      );
      final first = offsetDay(_month, 1 - _month.weekday);
      final next = DateTime(_month.year, _month.month + 1);
      final byDay = <DateTime, FlipStats>{};
      for (final row in records) {
        if (!row.at.isBefore(_month) && row.at.isBefore(next)) {
          byDay.putIfAbsent(dayOf(row.at), FlipStats.new).add(row.outcome);
        }
      }
      final current = byDay[_selected] ?? FlipStats();
      final journal = controller.data.journal;
      final plan = journal.schedules
          .where(
            (item) =>
                owner == null ||
                item.playerId == null ||
                item.playerId == owner,
          )
          .toList();
      final scheduled = [
        for (final item in plan)
          if (practiceOn(item, _selected) case final at?) (item, at),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
      final upcoming = [
        for (final item in plan)
          if (upcomingPractice(item, controller.now) case final at?) (item, at),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
      final daysMatches = controller.data.sessions.where(
        (session) =>
            session.plan.competitive &&
            dayOf(session.ended ?? session.started) == _selected &&
            (owner == null ||
                session.competitors.any((item) => item.playerId == owner)),
      );
      final badges = profileAchievements(controller.data, player: owner).where(
        (item) =>
            item.unlockedAt != null && dayOf(item.unlockedAt!) == _selected,
      );
      final hits = journal.hits.where(
        (item) => item.playerId == owner && dayOf(item.reachedAt) == _selected,
      );
      final videoCount = journal.videos
          .where(
            (item) =>
                dayOf(item.at) == _selected &&
                (owner == null || item.playerId == owner),
          )
          .length;
      final weekday = MaterialLocalizations.of(context).narrowWeekdays;
      return Scaffold(
        appBar: AppBar(title: Text(context.t('練習カレンダー', 'Practice calendar'))),
        body: PageBody(
          storageKey: 'planner',
          children: [
            PlayerFilter(
              players: controller.players,
              value: owner ?? PlayerChoice.all,
              onChanged: (choice) =>
                  setState(() => _player = choice is String ? choice : null),
            ),
            Surface(
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => _changeMonth(-1),
                        icon: const Icon(Icons.chevron_left),
                        tooltip: context.t('前月', 'Previous month'),
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            MaterialLocalizations.of(context)
                                .formatMonthYear(_month),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => _changeMonth(1),
                        icon: const Icon(Icons.chevron_right),
                        tooltip: context.t('翌月', 'Next month'),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      for (var i = 1; i <= 7; i++)
                        Expanded(child: Center(child: Text(weekday[i % 7]))),
                    ],
                  ),
                  const SizedBox(height: 4),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 7,
                          mainAxisExtent: MediaQuery.textScalerOf(context).scale(14) + 34,
                          mainAxisSpacing: 3,
                          crossAxisSpacing: 3,
                        ),
                    itemCount: 42,
                    itemBuilder: (context, index) {
                      final day = offsetDay(first, index);
                      if (day.month != _month.month) {
                        return const SizedBox.shrink();
                      }
                      final stats = byDay[day] ?? FlipStats();
                      final target = goalRuleAt(
                        journal.goals,
                        owner,
                        GoalPeriod.daily,
                        day,
                      )?.targets;
                      final selected = _selected == day;
                      return Tooltip(
                        message: context.date(day),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () => setState(() => _selected = day),
                          child: Semantics(
                            selected: selected,
                            button: true,
                            label: context.t(
                              '${context.date(day)}、${stats.attempts}回挑戦',
                              '${context.date(day)}, ${stats.attempts} attempts',
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: selected
                                      ? context.signal
                                      : Colors.transparent,
                                ),
                              ),
                              child: Column(
                                children: [
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text('${day.day}', style: const TextStyle(fontSize: 12)),
                                  ),
                                  Expanded(
                                    child: FittedBox(
                                      fit: BoxFit.contain,
                                      child: ActivityRings(
                                        stats,
                                        targets: target,
                                        showCenter: false,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            SectionHeading(context.date(_selected)),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.t(
                      '${current.attempts}回挑戦 · 通常 ${current.upright} · キャップ ${current.caps}',
                      '${current.attempts} attempts · ${current.upright} upright · ${current.caps} cap',
                    ),
                  ),
                  Text(
                    context.t(
                      '練習継続 ${practiceStreak(records, _selected)} 日',
                      '${practiceStreak(records, _selected)}-day practice streak',
                    ),
                  ),
                  if (current.attempts > 0)
                    TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ListenableBuilder(
                            listenable: controller,
                            builder: (context, _) => Scaffold(
                              appBar: AppBar(
                                title: Text(context.date(_selected)),
                              ),
                              body: HistoryPage(
                                controller: controller,
                                unassignedOnly: false,
                                day: _selected,
                                initialPlayer: owner,
                              ),
                            ),
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.history),
                      label: Text(context.t('日別記録', 'Day records')),
                    ),
                  if (controller.videos.supported)
                    TextButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => VideosPage(
                            controller,
                            day: _selected,
                            player: owner,
                          ),
                        ),
                      ),
                      icon: const Icon(Icons.video_library_outlined),
                      label: Text(
                        context.t(
                          'この日の動画 ($videoCount)',
                          'Videos on this day ($videoCount)',
                        ),
                      ),
                    ),
                  for (final match in daysMatches)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.emoji_events_outlined),
                      title: Text(context.matchRule(match.plan.rule)),
                      onTap: () =>
                          openSessionResult(context, controller, match.id),
                    ),
                  for (final badge in badges)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.star_outline),
                      title: Text(badge.badge.name),
                    ),
                  for (final hit in hits)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.check_rounded,
                        color: uprightColor,
                      ),
                      title: Text(
                        '${goalPeriodLabel(context, hit.period)} · ${context.notice(Notice.goal)}',
                      ),
                    ),
                ],
              ),
            ),
            SectionHeading(context.t('練習予定', 'Scheduled practice')),
            FilledButton.icon(
              onPressed: _edit,
              icon: const Icon(Icons.event_available),
              label: Text(
                context.t('この日に予定を追加', 'Add a practice on this date'),
              ),
            ),
            for (final (item, at) in scheduled) _event(context, item, at),
            if (scheduled.isEmpty)
              Text(
                context.t('この日の予定はありません', 'No practice scheduled for this day'),
              ),
            if (upcoming.isNotEmpty)
              SectionHeading(context.t('これからの予定', 'Upcoming practices')),
            for (final (item, at) in upcoming.take(8))
              _event(context, item, at),
          ],
        ),
      );
    },
  );

  Widget _event(
    BuildContext context,
    ScheduledPractice item,
    DateTime at,
  ) => Surface(
    child: ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.event_note_outlined),
      title: Text(item.title),
      subtitle: Text(
        '${context.dateTime(at)} · ${controller.player(item.playerId)?.name ?? context.t('全員', 'Everyone')}',
      ),
      onTap: () => _edit(item),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline),
        tooltip: context.t('予定を削除', 'Delete practice'),
        onPressed: () async {
          if (await confirm(
                context,
                context.t('予定を削除', 'Delete practice'),
                context.t(
                  '繰り返し分も削除します。',
                  'Remove this schedule and its repetitions.',
                ),
              ) &&
              context.mounted) {
            await perform(context, () => controller.deletePractice(item.id));
          }
        },
      ),
    ),
  );
}

class _PracticeEditor extends StatefulWidget {
  const _PracticeEditor(
    this.controller,
    this.selected,
    this.player,
    this.existing,
  );
  final FlipController controller;
  final DateTime selected;
  final String? player;
  final ScheduledPractice? existing;
  @override
  State<_PracticeEditor> createState() => _PracticeEditorState();
}

class _PracticeEditorState extends State<_PracticeEditor> {
  late final _name = TextEditingController(text: widget.existing?.title);
  late DateTime _date = dayOf(widget.existing?.at ?? widget.selected);
  late TimeOfDay _time = TimeOfDay.fromDateTime(
    widget.existing?.at.toLocal() ??
        DateTime(_date.year, _date.month, _date.day, 18),
  );
  late String? _owner = widget.existing?.playerId ?? widget.player;
  late ScheduleRepeat _repeat = widget.existing?.repeat ?? ScheduleRepeat.once;
  late int? _lead = widget.existing?.remindMinutes;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _name.text.trim();
    if (title.isEmpty) {
      message(context, context.t('予定名を入力してください', 'Enter a practice name'));
      return;
    }
    setState(() => _saving = true);
    final ok = await perform(
      context,
      () => widget.controller.savePractice(
        id: widget.existing?.id,
        player: _owner,
        title: title,
        at: DateTime(
          _date.year,
          _date.month,
          _date.day,
          _time.hour,
          _time.minute,
        ),
        repeat: _repeat,
        remindMinutes: _lead,
      ),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('練習予定', 'Practice schedule')),
    content: SizedBox(
      width: 410,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _name,
              maxLength: 80,
              enabled: !_saving,
              decoration: InputDecoration(labelText: context.t('予定名', 'Name')),
            ),
            PlayerFilter(
              players: widget.controller.players,
              value: widget.controller.player(_owner)?.id ?? PlayerChoice.all,
              onChanged: (choice) =>
                  setState(() => _owner = choice is String ? choice : null),
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _saving
                      ? null
                      : () async {
                          final first = DateTime(1900),
                              last = DateTime(2100, 12, 31);
                          final result = await showDatePicker(
                            context: context,
                            initialDate:
                                _date.isBefore(first) || _date.isAfter(last)
                                ? DateTime.now()
                                : _date,
                            firstDate: first,
                            lastDate: last,
                          );
                          if (mounted && result != null) {
                            setState(() => _date = result);
                          }
                        },
                  child: Text(context.date(_date)),
                ),
                OutlinedButton(
                  onPressed: _saving
                      ? null
                      : () async {
                          final result = await showTimePicker(
                            context: context,
                            initialTime: _time,
                          );
                          if (mounted && result != null) {
                            setState(() => _time = result);
                          }
                        },
                  child: Text(_time.format(context)),
                ),
              ],
            ),
            DropdownButtonFormField<ScheduleRepeat>(
              isExpanded: true,
              initialValue: _repeat,
              decoration: InputDecoration(
                labelText: context.t('繰り返し', 'Repeat'),
              ),
              items: [
                for (final item in ScheduleRepeat.values)
                  DropdownMenuItem(
                    value: item,
                    child: Text(switch (item) {
                      ScheduleRepeat.once => context.t('1回', 'Once'),
                      ScheduleRepeat.daily => context.t('毎日', 'Daily'),
                      ScheduleRepeat.weekly => context.t('毎週', 'Weekly'),
                      ScheduleRepeat.monthly => context.t('毎月', 'Monthly'),
                    }),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _repeat = value!),
            ),
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: _lead,
              decoration: InputDecoration(
                labelText: context.t('リマインダー', 'Reminder'),
              ),
              items: [
                DropdownMenuItem(child: Text(context.t('なし', 'Off'))),
                DropdownMenuItem(
                  value: 0,
                  child: Text(context.t('予定時刻', 'At start')),
                ),
                for (final value in [5, 15, 30, 60])
                  DropdownMenuItem(
                    value: value,
                    child: Text(
                      context.t('$value 分前', '$value minutes before'),
                    ),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _lead = value),
            ),
            if (_lead != null)
              Text(
                context.t(
                  '通知設定を有効にしてアプリを開いているときにお知らせします。',
                  'Reminders appear while the app is open with schedule notifications enabled.',
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: Text(context.t('キャンセル', 'Cancel')),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(context.t('保存', 'Save')),
      ),
    ],
  );
}
