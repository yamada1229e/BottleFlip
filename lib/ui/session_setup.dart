import 'package:material_ui/material_ui.dart';

import '../domain/competition.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';

extension SessionLabels on BuildContext {
  String capturePreference(CapturePreference value) => switch (value) {
    CapturePreference.automatic => t('自動選択', 'Auto select'),
    CapturePreference.camera => mode(CaptureMode.camera),
    CapturePreference.ble => mode(CaptureMode.ble),
    CapturePreference.hybrid => mode(CaptureMode.hybrid),
  };

  String sessionKind(SessionKind value) => switch (value) {
    SessionKind.free => t('フリー練習', 'Free practice'),
    SessionKind.attempts => t('回数指定', 'Attempt target'),
    SessionKind.time => t('時間指定', 'Time target'),
    SessionKind.successes => t('成功数指定', 'Success target'),
    SessionKind.streak => t('連続成功', 'Streak challenge'),
    SessionKind.versus => t('対戦', 'Local versus'),
    SessionKind.custom => t('カスタム', 'Custom practice'),
  };

  String matchRule(MatchRule value) => switch (value) {
    MatchRule.attempts => t('回数勝負', 'Attempt rounds'),
    MatchRule.timeAttack => t('タイムアタック', 'Time attack'),
    MatchRule.timeLimit => t('時間制限', 'Timed turns'),
    MatchRule.streak => t('連続成功', 'Best streak'),
    MatchRule.cap => t('キャップ限定', 'Cap only'),
    MatchRule.points => t('ポイント対戦', 'Points'),
    MatchRule.custom => t('カスタム対戦', 'Custom match'),
  };
}

typedef SessionDraft = ({SessionPlan plan, List<Competitor> roster});

Future<SessionDraft?> editSession(
  BuildContext context,
  FlipController controller,
  SessionDraft initial,
) => showDialog<SessionDraft>(
  context: context,
  builder: (_) => _SessionEditor(controller, initial),
);

class _SessionEditor extends StatefulWidget {
  const _SessionEditor(this.controller, this.initial);
  final FlipController controller;
  final SessionDraft initial;

  @override
  State<_SessionEditor> createState() => _SessionEditorState();
}

class _SessionEditorState extends State<_SessionEditor> {
  final _form = GlobalKey<FormState>();
  late final _roster = widget.initial.roster.toList();
  late var _kind = widget.initial.plan.kind;
  late var _rule = widget.initial.plan.rule;
  late var _attempts = widget.initial.plan.attempts;
  late var _seconds = widget.initial.plan.seconds;
  late var _successes = widget.initial.plan.successes;
  late var _streak = widget.initial.plan.streak;
  late var _regular = widget.initial.plan.uprightPoints;
  late var _cap = widget.initial.plan.capPoints;
  late var _pointsGoal = widget.initial.plan.pointGoal;

  Widget _number(
    String title,
    int value,
    int low,
    int high,
    void Function(int) save,
  ) => TextFormField(
    key: ValueKey(title),
    initialValue: value.toString(),
    decoration: InputDecoration(labelText: title),
    keyboardType: TextInputType.number,
    validator: (text) {
      final input = int.tryParse(text ?? '');
      return input != null && input >= low && input <= high
          ? null
          : context.t('$low〜$high の数を入力', 'Enter a value from $low to $high');
    },
    onSaved: (text) => save(int.parse(text!)),
  );

  Future<void> _member() async {
    final used = _roster.map((member) => member.playerId).nonNulls.toSet();
    final member = await showDialog<Competitor>(
      context: context,
      builder: (_) => _MemberEditor(
        widget.controller.players
            .where((player) => !used.contains(player.id))
            .toList(),
        _roster.map((item) => item.color).toSet(),
      ),
    );
    if (mounted && member != null) setState(() => _roster.add(member));
  }

  void _submit() {
    if (!_form.currentState!.validate()) return;
    if (_kind == SessionKind.versus && _roster.length < 2) {
      message(
        context,
        context.t('2人以上を追加してください', 'Add at least two participants'),
      );
      return;
    }
    _form.currentState!.save();
    Navigator.pop(context, (
      plan: SessionPlan(
        kind: _kind,
        rule: _rule,
        attempts: _attempts,
        seconds: _seconds,
        successes: _successes,
        streak: _streak,
        uprightPoints: _regular,
        capPoints: _cap,
        pointGoal: _pointsGoal,
      ),
      roster: _kind == SessionKind.versus ? _roster.toList() : <Competitor>[],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final match = _kind == SessionKind.versus;
    final timed =
        match &&
        (_rule == MatchRule.timeAttack || _rule == MatchRule.timeLimit);
    final custom = _kind == SessionKind.custom;
    return AlertDialog(
      title: Text(context.t('セッション設定', 'Session setup')),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<SessionKind>(
                  isExpanded: true,
                  initialValue: _kind,
                  decoration: InputDecoration(
                    labelText: context.t('種目', 'Session type'),
                  ),
                  items: [
                    for (final kind in SessionKind.values)
                      DropdownMenuItem(
                        value: kind,
                        child: Text(context.sessionKind(kind)),
                      ),
                  ],
                  onChanged: (value) => setState(() => _kind = value!),
                ),
                if (match) ...[
                  DropdownButtonFormField<MatchRule>(
                    isExpanded: true,
                    initialValue: _rule,
                    decoration: InputDecoration(
                      labelText: context.t('対戦ルール', 'Match rule'),
                    ),
                    items: [
                      for (final rule in MatchRule.values)
                        DropdownMenuItem(
                          value: rule,
                          child: Text(context.matchRule(rule)),
                        ),
                    ],
                    onChanged: (value) => setState(() => _rule = value!),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    timed
                        ? context.t(
                            '各プレイヤーに同じ制限時間を割り当てます。',
                            'Everyone gets the same time limit.',
                          )
                        : context.t(
                            '有効試行のたびに交代し、全員が同じ回数に挑みます。',
                            'Players alternate after each valid attempt with equal attempts.',
                          ),
                  ),
                  for (final (index, member) in _roster.indexed)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: competitorColor(member.color),
                        radius: 10,
                      ),
                      title: Text(context.competitorName(member)),
                      subtitle: member.playerId == null
                          ? Text(context.t('ゲスト', 'Guest'))
                          : null,
                      trailing: IconButton(
                        onPressed: () =>
                            setState(() => _roster.removeAt(index)),
                        tooltip: context.t('外す', 'Remove participant'),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                  if (_roster.length < 8)
                    TextButton.icon(
                      onPressed: _member,
                      icon: const Icon(Icons.person_add_outlined),
                      label: Text(context.t('参加者を追加', 'Add participant')),
                    ),
                ],
                if (custom || _kind == SessionKind.attempts || match && !timed)
                  _number(
                    context.t('試行回数', 'Attempt count'),
                    _attempts,
                    1,
                    500,
                    (v) => _attempts = v,
                  ),
                if (custom || _kind == SessionKind.time || timed)
                  _number(
                    context.t('制限時間（秒）', 'Time limit (seconds)'),
                    _seconds,
                    5,
                    3600,
                    (v) => _seconds = v,
                  ),
                if (custom ||
                    _kind == SessionKind.successes ||
                    match && _rule == MatchRule.timeAttack)
                  _number(
                    context.t('成功目標', 'Success target'),
                    _successes,
                    1,
                    500,
                    (v) => _successes = v,
                  ),
                if (custom || _kind == SessionKind.streak)
                  _number(
                    context.t('連続成功目標', 'Streak target'),
                    _streak,
                    1,
                    500,
                    (v) => _streak = v,
                  ),
                if (match && _rule == MatchRule.custom)
                  _number(
                    context.t('目標得点', 'Target points'),
                    _pointsGoal,
                    1,
                    50000,
                    (v) => _pointsGoal = v,
                  ),
                if (match &&
                    (_rule == MatchRule.points ||
                        _rule == MatchRule.custom)) ...[
                  _number(
                    context.t('通常成功の点数', 'Upright points'),
                    _regular,
                    0,
                    100,
                    (v) => _regular = v,
                  ),
                  _number(
                    context.t('キャップ成功の点数', 'Cap points'),
                    _cap,
                    0,
                    100,
                    (v) => _cap = v,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('キャンセル', 'Cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(context.t('適用', 'Apply'))),
      ],
    );
  }
}

const _competitorColors = [
  Color(0xffff5481),
  Color(0xffa4ff00),
  Color(0xff00d9ef),
  Color(0xffffbb47),
  Color(0xffa899ff),
  Color(0xff64a2ff),
  Color(0xffff7b36),
  Color(0xff42dd9a),
];
Color competitorColor(int index) =>
    _competitorColors[index % _competitorColors.length];

class _MemberEditor extends StatefulWidget {
  const _MemberEditor(this.available, this.usedColors);
  final List<Player> available;
  final Set<int> usedColors;

  @override
  State<_MemberEditor> createState() => _MemberEditorState();
}

class _MemberEditorState extends State<_MemberEditor> {
  final _name = TextEditingController();
  Player? _player;
  late int _color = List.generate(
    8,
    (index) => index,
  ).firstWhere((index) => !widget.usedColors.contains(index), orElse: () => 0);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('参加者を追加', 'Add participant')),
    content: SizedBox(
      width: 350,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<Player>(
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.t('参加者', 'Participant'),
              ),
              items: [
                DropdownMenuItem(child: Text(context.t('ゲスト', 'Guest'))),
                for (final player in widget.available)
                  DropdownMenuItem(value: player, child: Text(player.name)),
              ],
              onChanged: (value) => setState(() => _player = value),
            ),
            if (_player == null)
              TextField(
                controller: _name,
                maxLength: 32,
                decoration: InputDecoration(
                  labelText: context.t('表示名', 'Display name'),
                ),
              ),
            Wrap(
              spacing: 4,
              children: [
                for (var i = 0; i < _competitorColors.length; i++)
                  IconButton(
                    tooltip: context.t('識別色 ${i + 1}', 'Color ${i + 1}'),
                    onPressed: widget.usedColors.contains(i)
                        ? null
                        : () => setState(() => _color = i),
                    icon: Icon(
                      i == _color ? Icons.check_circle : Icons.circle,
                      color: widget.usedColors.contains(i)
                          ? context.muted
                          : competitorColor(i),
                    ),
                  ),
              ],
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
        onPressed: () {
          final name = _player?.name ?? _name.text.trim();
          if (name.isEmpty) {
            message(context, context.t('表示名を入力してください', 'Enter a display name'));
            return;
          }
          Navigator.pop(
            context,
            Competitor('member-$_color', name, _color, playerId: _player?.id),
          );
        },
        child: Text(context.t('追加', 'Add')),
      ),
    ],
  );
}

class MatchScores extends StatelessWidget {
  const MatchScores(this.match, this.records, {this.current, super.key});
  final SessionLog match;
  final Iterable<FlipRecord> records;
  final Competitor? current;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final row in matchStandings(match, records))
        ListTile(
          contentPadding: EdgeInsets.zero,
          selected: row.member.id == current?.id,
          leading: CircleAvatar(
            backgroundColor: competitorColor(row.member.color),
            foregroundColor: Colors.black,
            child: Text(row.rank?.toString() ?? '–'),
          ),
          title: Text(context.competitorName(row.member)),
          subtitle: Text(
            row.rank == null
                ? context.t('途中離脱', 'Withdrew')
                : context.t(
                    '${row.stats.attempts}回 · 成功 ${row.stats.successes}',
                    '${row.stats.attempts} attempts · ${row.stats.successes} successes',
                  ),
          ),
          trailing: Text(
            row.finishMs == null
                ? row.points.toString()
                : '${(row.finishMs! / 1000).toStringAsFixed(2)} s',
          ),
        ),
    ],
  );
}
