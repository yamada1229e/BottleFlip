import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'design.dart';
import 'feedback.dart';
import 'graphics.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({
    super.key,
    required this.controller,
    required this.unassignedOnly,
    this.relatedSession,
    this.day,
    this.initialPlayer,
  });
  final FlipController controller;
  final bool unassignedOnly;
  final String? relatedSession, initialPlayer;
  final DateTime? day;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  Object player = PlayerChoice.all;
  Outcome? outcome;
  Period period = Period.all;
  int limit = 40;
  Object? _filter;
  List<FlipRecord> _results = const [];

  @override
  void initState() {
    super.initState();
    if (widget.unassignedOnly) {
      player = PlayerChoice.unassigned;
    } else if (widget.initialPlayer != null) {
      player = widget.initialPlayer!;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final selection =
        player is String && controller.player(player as String) == null
        ? PlayerChoice.all
        : player;
    final filter = (
      controller.data.records,
      selection,
      widget.relatedSession,
      widget.day,
      outcome,
      period,
      period == Period.all ? null : dayOf(controller.now),
    );
    if (_filter != filter) {
      final scoped = forPeriod(
        filterPlayer(
          controller.data.records.where(
            (record) =>
                (widget.relatedSession == null ||
                    record.sessionId == widget.relatedSession) &&
                (widget.day == null ||
                    dayOf(record.at) == dayOf(widget.day!)) &&
                (outcome == null || record.outcome == outcome),
          ),
          selection,
        ),
        period,
        controller.now,
      );
      _results = ordered(scoped);
      _filter = filter;
    }
    final records = _results;
    return PageBody(
      storageKey: 'history',
      slivers: [
        if (records.isNotEmpty)
          SliverList.builder(
            itemCount: records.length.clamp(0, limit),
            itemBuilder: (context, index) => Material(
              color: context.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: index == 0 ? const Radius.circular(16) : Radius.zero,
                  bottom: index + 1 == records.length || index + 1 == limit
                      ? const Radius.circular(16)
                      : Radius.zero,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: _HistoryRow(
                records[records.length - 1 - index],
                controller,
              ),
            ),
          ),
        if (records.length > limit)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 14),
              child: OutlinedButton(
                onPressed: () => setState(() => limit += 40),
                child: Text(context.t('さらに表示', 'Show more')),
              ),
            ),
          ),
      ],
      children: [
        PageHeading(
          context.t('履歴', 'History'),
          subtitle: context.t(
            '判定の確認・修正とユーザーの割り当て',
            'Review results, correct calls and assign players.',
          ),
        ),
        _Filters(
          children: [
            PlayerFilter(
              players: controller.players,
              value: selection,
              allowUnassigned: true,
              onChanged: (value) => setState(() {
                player = value;
                limit = 40;
              }),
            ),
            DropdownButtonFormField<Outcome>(
              initialValue: outcome,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.t('判定', 'Result')),
              items: [
                DropdownMenuItem(
                  child: Text(context.t('すべての判定', 'All results')),
                ),
                for (final value in Outcome.values)
                  DropdownMenuItem(
                    value: value,
                    child: Text(context.outcome(value)),
                  ),
              ],
              onChanged: (value) => setState(() {
                outcome = value;
                limit = 40;
              }),
            ),
            DropdownButtonFormField<Period>(
              initialValue: period,
              isExpanded: true,
              decoration: InputDecoration(labelText: context.t('期間', 'Period')),
              items: [
                for (final value in Period.values)
                  DropdownMenuItem(
                    value: value,
                    child: Text(context.period(value)),
                  ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() {
                    period = value;
                    limit = 40;
                  });
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 20),
        SectionHeading(
          context.t('${records.length} 件の記録', '${records.length} records'),
        ),
        if (records.isEmpty)
          Surface(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 22),
              child: Center(
                child: Text(
                  context.t('該当する記録はありません', 'No matching records'),
                  style: TextStyle(color: context.muted),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final fieldWidth = MediaQuery.textScalerOf(context).scale(165);
      final count = (constraints.maxWidth / fieldWidth).floor().clamp(
        1,
        children.length,
      );
      final width = (constraints.maxWidth - (count - 1) * 10) / count;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow(this.record, this.controller);
  final FlipRecord record;
  final FlipController controller;

  @override
  Widget build(BuildContext context) {
    final player = controller.player(record.playerId);
    final color = outcomeColor(record.outcome);
    final trace = record.trace;
    return ListTile(
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(
          outcomeIcon(record.outcome),
          color: context.readable(color),
        ),
      ),
      title: Text(
        context.outcome(record.outcome),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        [
          context.dateTime(record.at),
          if (controller.participant(record) case final member?)
            context.competitorName(member)
          else
            player?.name ?? context.t('未割り当て', 'Unassigned'),
          if (trace != null)
            '${trace.peakG.toStringAsFixed(1)} g · ${trace.airtimeMs} ms · ${trace.rotations.toStringAsFixed(2)}×',
        ].join('  /  '),
        style: TextStyle(color: context.muted, height: 1.45),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.help_outline),
        tooltip: context.t('判定を確認', 'Review judgment'),
        onPressed: () => showJudgmentFeedback(context, controller, record),
      ),
      onTap: () => showDialog<void>(
        context: context,
        builder: (_) => _RecordDialog(controller, record),
      ),
    );
  }
}

class _RecordDialog extends StatefulWidget {
  const _RecordDialog(this.controller, this.record);
  final FlipController controller;
  final FlipRecord record;

  @override
  State<_RecordDialog> createState() => _RecordDialogState();
}

class _RecordDialogState extends State<_RecordDialog> {
  late Outcome outcome = widget.record.outcome;
  late Object player = widget.record.playerId ?? PlayerChoice.unassigned;
  bool busy = false;

  Future<void> _apply(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    final completed = await perform(context, operation);
    if (!mounted) return;
    if (completed) {
      Navigator.pop(context);
    } else {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final controller = widget.controller;
    final trace = record.trace;
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(context.t('記録の詳細', 'Flip details')),
        content: SizedBox(
          width: 490,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.dateTime(record.at),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  context.mode(record.mode, demo: trace?.isDemo ?? false),
                  style: TextStyle(color: context.muted),
                ),
                if (record.bottleName case final name?) Text(name),
                if (record.waterMl case final water?)
                  Text(context.t('水量 $water mL', 'Water $water mL')),
                if (record.evidence case final evidence?)
                  for (final reading in evidence.readings)
                    Text(_readingLabel(context, reading)),
                const SizedBox(height: 13),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    StatusPill(
                      context.t(
                        '元の判定 ${context.outcome(record.original)}',
                        'Original: ${context.outcome(record.original)}',
                      ),
                      color: outcomeColor(record.original),
                      icon: outcomeIcon(record.original),
                    ),
                    if (record.engineVersion != null)
                      StatusPill(
                        '${context.t('判定エンジン', 'Engine')} ${record.engineVersion}',
                        color: playerColors[3],
                      ),
                  ],
                ),
                const SizedBox(height: 15),
                if (trace != null) ...[
                  Text(
                    context.t(
                      '最大加速度 ${trace.peakG.toStringAsFixed(2)} g',
                      'Peak acceleration ${trace.peakG.toStringAsFixed(2)} g',
                    ),
                  ),
                  Text(
                    context.t(
                      '滞空時間 ${trace.airtimeMs} ms',
                      'Airtime ${trace.airtimeMs} ms',
                    ),
                  ),
                  Text(
                    context.t(
                      '回転数 ${trace.rotations.toStringAsFixed(2)} 回',
                      'Rotations ${trace.rotations.toStringAsFixed(2)}',
                    ),
                  ),
                  if (trace.frames.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: LineGraph(
                        series: [
                          [for (final frame in trace.frames) frame.az],
                        ],
                        colors: const [capColor],
                        height: 65,
                        symmetric: true,
                      ),
                    ),
                  const SizedBox(height: 12),
                ],
                DropdownButtonFormField<Outcome>(
                  isExpanded: true,
                  initialValue: outcome,
                  decoration: InputDecoration(
                    labelText: context.t('判定を修正', 'Correct result'),
                  ),
                  items: [
                    for (final value in Outcome.values)
                      DropdownMenuItem(
                        value: value,
                        child: Text(context.outcome(value)),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) {
                          if (value != null) outcome = value;
                        },
                ),
                const SizedBox(height: 12),
                if (controller.participant(record) case final member?)
                  Text(
                    context.t(
                      '対戦参加者 ${context.competitorName(member)}',
                      'Match participant ${context.competitorName(member)}',
                    ),
                  )
                else
                  PlayerFilter(
                    players: controller.players,
                    value: player,
                    allowAll: false,
                    allowUnassigned: true,
                    onChanged: (value) => player = value,
                  ),
                if (record.corrections.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  SectionHeading(context.t('修正履歴', 'Correction history')),
                  for (final correction in record.corrections.reversed)
                    Text(
                      '${context.outcome(correction.outcome)} · ${context.dateTime(correction.at)}',
                      style: TextStyle(color: context.muted, height: 1.6),
                    ),
                ],
                const SizedBox(height: 14),
                if (record.competitorId == null)
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            final saved = await chooseSessionPlayer(
                              context,
                              controller,
                              record.sessionId,
                              record.playerId,
                            );
                            if (saved && context.mounted) {
                              Navigator.pop(context);
                            }
                          },
                    icon: const Icon(Icons.group_outlined),
                    label: Text(
                      context.t('セッションを一括で割り当て', 'Assign entire session'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    final accepted = await confirm(
                      context,
                      context.t('記録を削除', 'Delete flip'),
                      context.t(
                        'この記録を削除すると、統計と実績が更新されます。',
                        'Deleting this flip updates statistics and achievements.',
                      ),
                    );
                    if (accepted && mounted) {
                      await _apply(() => controller.deleteRecord(record.id));
                    }
                  },
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(context.t('削除', 'Delete')),
          ),
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(context.t('閉じる', 'Close')),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () => _apply(
                    () => controller.edit(
                      record.id,
                      outcome,
                      player is String ? player as String : null,
                    ),
                  ),
            child: Text(context.t('保存', 'Save')),
          ),
        ],
      ),
    );
  }
}

String _readingLabel(BuildContext context, SourceReading reading) {
  final source = reading.source == MeasurementSource.camera
      ? context.t('カメラ', 'Camera')
      : 'BLE';
  final percent = (reading.confidence * 100).toStringAsFixed(0);
  return '$source · ${context.outcome(reading.outcome)} · $percent%';
}
