import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/controller.dart';
import '../services/platform.dart' as platform;
import 'design.dart';

Future<void> showJudgmentFeedback(
  BuildContext context,
  FlipController controller,
  FlipRecord record,
) => showDialog<void>(
  context: context,
  builder: (_) => _JudgmentFeedback(controller, record),
);

class _JudgmentFeedback extends StatefulWidget {
  const _JudgmentFeedback(this.controller, this.record);

  final FlipController controller;
  final FlipRecord record;

  @override
  State<_JudgmentFeedback> createState() => _JudgmentFeedbackState();
}

class _JudgmentFeedbackState extends State<_JudgmentFeedback> {
  late Outcome _outcome = widget.record.outcome;
  bool _shareLog = false;
  bool _saving = false;

  Future<void> _save() async {
    setState(() => _saving = true);
    final controller = widget.controller;
    final record = widget.record;
    final result = _outcome;
    final saved = await perform(context, () async {
      final current = controller.record(record.id);
      if (current == null) throw StateError('Record was removed');
      if (current.outcome != result) {
        await controller.edit(current.id, result, current.playerId);
      }
    });
    if (!mounted) return;
    if (!saved) {
      setState(() => _saving = false);
      return;
    }
    if (_shareLog) {
      final trace = record.trace?.toJson()?..remove('deviceId');
      try {
        await platform.exportJson(
          const JsonEncoder.withIndent('  ').convert({
            'format': 'bottleflip-judgment-feedback',
            'version': 1,
            'engineVersion': record.engineVersion,
            'mode': record.mode.name,
            'originalOutcome': record.original.name,
            'confirmedOutcome': result.name,
            'sensorData': trace,
            'evidence': record.evidence?.toJson(),
          }),
          'bottleflip-feedback.json',
        );
      } catch (_) {
        if (!mounted) return;
        message(
          context,
          context.t(
            '判定を保存しました。ログを書き出せませんでした。',
            'Judgment saved. The log could not be exported.',
          ),
        );
        setState(() => _saving = false);
        return;
      }
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.t('この判定は合っていましたか？', 'Was this judgment correct?')),
    content: SingleChildScrollView(
      child: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.t(
                '自動判定 ${context.outcome(widget.record.original)}',
                'Automatic judgment · ${context.outcome(widget.record.original)}',
              ),
            ),
            const SizedBox(height: 8),
            Text(
              context.t(
                '違っていたら、実際の結果を選んでください。',
                'If it was wrong, choose what actually happened.',
              ),
            ),
            RadioGroup<Outcome>(
              groupValue: _outcome,
              onChanged: (value) {
                if (!_saving && value != null) setState(() => _outcome = value);
              },
              child: Column(
                children: [
                  for (final value in Outcome.values)
                    RadioListTile<Outcome>(
                      value: value,
                      enabled: !_saving,
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.outcome(value)),
                    ),
                ],
              ),
            ),
            const Divider(),
            CheckboxListTile(
              value: _shareLog,
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _shareLog = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                context.t(
                  '開発者に判定ログを共有してもいいですか？',
                  'May we share this judgment log with the developers?',
                ),
              ),
              subtitle: Text(
                platform.supportsBackupFiles
                    ? context.t(
                        '判定改善用のセンサーデータをJSONで保存し、共有する相手は自分で選べます。',
                        'Save sensor data as JSON for improving detection and choose who to share it with.',
                      )
                    : context.t(
                        '判定改善用のセンサーデータをJSONでコピーし、共有する相手は自分で選べます。',
                        'Copy sensor data as JSON for improving detection and choose who to share it with.',
                      ),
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
        child: Text(
          _shareLog
              ? context.t('保存してログを書き出す', 'Save and export log')
              : context.t('結果を保存', 'Save judgment'),
        ),
      ),
    ],
  );
}
