import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/competition.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import 'capture.dart';
import 'design.dart';
import 'history.dart';
import 'session_setup.dart';
import 'videos.dart';

Future<void> openRankings(BuildContext context, FlipController controller) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => RankingPage(controller)));

Future<void> openTraining(
  BuildContext context,
  FlipController controller, {
  bool versus = false,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => TrainingHistoryPage(controller, versus: versus),
  ),
);

extension RankingLabel on BuildContext {
  String rankingMetric(RankingMetric metric) => switch (metric) {
    RankingMetric.attempts => t('挑戦回数', 'Attempts'),
    RankingMetric.upright => t('通常成功数', 'Upright landings'),
    RankingMetric.rate => t('総合成功率', 'Overall success rate'),
    RankingMetric.caps => t('キャップ成功数', 'Cap landings'),
    RankingMetric.capRate => t('キャップ成功率', 'Cap landing rate'),
    RankingMetric.streak => t('最高連続成功', 'Best streak'),
    RankingMetric.capStreak => t('最高キャップ連続', 'Best cap streak'),
    RankingMetric.victories => t('対戦勝利数', 'Match wins'),
  };

  String sessionEnd(SessionEnd? end) => switch (end) {
    SessionEnd.completed => t('完了', 'Completed'),
    SessionEnd.stopped => t('途中終了', 'Ended early'),
    SessionEnd.interrupted || null => t('中断', 'Interrupted'),
  };
}

class RankingPage extends StatefulWidget {
  const RankingPage(this.controller, {super.key});
  final FlipController controller;

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  Period _period = Period.week;
  RankingMetric _metric = RankingMetric.attempts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final entries = rankings(
        controller.data,
        _period,
        _metric,
        controller.now,
      );
      final rate =
          _metric == RankingMetric.rate || _metric == RankingMetric.capRate;
      return Scaffold(
        appBar: AppBar(title: Text(context.t('ランキング', 'Rankings'))),
        body: PageBody(
          storageKey: 'rankings',
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final period in [
                  Period.week,
                  Period.month,
                  Period.year,
                  Period.all,
                ])
                  ChoiceChip(
                    selected: period == _period,
                    label: Text(context.period(period)),
                    onSelected: (_) => setState(() => _period = period),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<RankingMetric>(
              isExpanded: true,
              initialValue: _metric,
              decoration: InputDecoration(labelText: context.t('指標', 'Metric')),
              items: [
                for (final metric in RankingMetric.values)
                  DropdownMenuItem(
                    value: metric,
                    child: Text(context.rankingMetric(metric)),
                  ),
              ],
              onChanged: (value) => setState(() => _metric = value!),
            ),
            if (rate)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  context.t(
                    'この期間に $minRankedAttempts 回以上挑戦した登録ユーザーが対象です。',
                    'Players need $minRankedAttempts attempts in this period to qualify.',
                  ),
                ),
              ),
            Surface(
              child: entries.isEmpty
                  ? Text(context.t('対象となる記録がありません', 'No qualifying results'))
                  : Column(
                      children: [
                        for (final entry in entries)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: PlayerAvatar(entry.player),
                            title: Text('${entry.rank}. ${entry.player.name}'),
                            subtitle: Text(
                              context.t(
                                '${entry.stats.attempts}回挑戦',
                                '${entry.stats.attempts} attempts',
                              ),
                            ),
                            trailing: Text(
                              rate
                                  ? '${(entry.value * 100).toStringAsFixed(1)}%'
                                  : '${entry.value}',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(color: context.signal),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      );
    },
  );
}

class TrainingHistoryPage extends StatelessWidget {
  const TrainingHistoryPage(this.controller, {this.versus = false, super.key});
  final FlipController controller;
  final bool versus;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final sessions = controller.data.sessions
          .where((item) => !versus || item.plan.competitive)
          .toList()
          .reversed
          .toList();
      return Scaffold(
        appBar: AppBar(
          title: Text(
            versus
                ? context.t('ローカル対戦', 'Local matches')
                : context.t('セッション履歴', 'Session history'),
          ),
        ),
        body: PageBody(
          storageKey: versus ? 'matches' : 'sessions',
          children: [
            FilledButton.icon(
              onPressed: () => openCapture(
                context,
                controller,
                initial: (
                  plan: SessionPlan(
                    kind: versus ? SessionKind.versus : SessionKind.free,
                  ),
                  roster: <Competitor>[],
                ),
              ),
              icon: Icon(versus ? Icons.groups_outlined : Icons.play_arrow),
              label: Text(
                versus
                    ? context.t('新しい対戦', 'New match')
                    : context.t('新しいセッション', 'New session'),
              ),
            ),
            if (sessions.isEmpty)
              Text(context.t('履歴がありません', 'No sessions yet')),
            for (final session in sessions)
              Surface(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    session.plan.competitive
                        ? Icons.emoji_events_outlined
                        : Icons.sensors,
                  ),
                  title: Text(
                    session.plan.competitive
                        ? context.matchRule(session.plan.rule)
                        : context.sessionKind(session.plan.kind),
                  ),
                  subtitle: Text(
                    '${context.dateTime(session.started)} · ${context.sessionEnd(session.end)}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      openSessionResult(context, controller, session.id),
                ),
              ),
          ],
        ),
      );
    },
  );
}

Future<void> openSessionResult(
  BuildContext context,
  FlipController controller,
  String id,
) => Navigator.of(context).push(
  MaterialPageRoute<void>(builder: (_) => SessionResultPage(controller, id)),
);

class SessionResultPage extends StatelessWidget {
  const SessionResultPage(this.controller, this.id, {super.key});
  final FlipController controller;
  final String id;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final session = controller.data.sessions
          .where((item) => item.id == id)
          .firstOrNull;
      final records = controller.data.records.where(
        (item) => item.sessionId == id,
      );
      final winner = session == null ? null : winnerOf(session, records);
      final standings = session?.plan.competitive == true
          ? matchStandings(session!, records)
          : const <MatchStanding>[];
      final tied =
          session?.end == SessionEnd.completed &&
          standings.where((row) => row.rank == 1).length > 1;
      final stats = FlipStats.from(records);
      return Scaffold(
        appBar: AppBar(title: Text(context.t('セッション結果', 'Session result'))),
        body: PageBody(
          storageKey: 'session-result',
          children: [
            if (session == null)
              Text(context.t('記録を利用できません', 'Session unavailable'))
            else ...[
              PageHeading(
                context.sessionKind(session.plan.kind),
                subtitle:
                    '${context.dateTime(session.started)} · ${context.sessionEnd(session.end)}',
              ),
              if (winner != null)
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: .85, end: 1),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 480),
                  curve: Curves.easeOutBack,
                  builder: (_, scale, child) =>
                      Transform.scale(scale: scale, child: child),
                  child: Surface(
                    child: ListTile(
                      leading: const Icon(
                        Icons.emoji_events,
                        color: uprightColor,
                      ),
                      title: Text(
                        context.t(
                          '${context.competitorName(winner)} の勝利',
                          '${context.competitorName(winner)} wins',
                        ),
                      ),
                    ),
                  ),
                )
              else if (tied)
                Surface(child: Text(context.t('同点', 'Tie'))),
              Surface(
                child: session.plan.competitive
                    ? MatchScores(session, records)
                    : Text(
                        context.t(
                          '${stats.attempts}回挑戦・${stats.successes}回成功',
                          '${stats.attempts} attempts · ${stats.successes} successes',
                        ),
                      ),
              ),
              if (session.changes.isNotEmpty)
                Surface(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionHeading(
                        context.t('計測方式の履歴', 'Measurement mode history'),
                      ),
                      for (final change in session.changes)
                        Text(
                          '${context.dateTime(change.at)} · ${change.mode == null ? context.t('一時停止', 'Paused') : context.mode(change.mode!)}',
                        ),
                    ],
                  ),
                ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => ListenableBuilder(
                          listenable: controller,
                          builder: (context, _) => Scaffold(
                            appBar: AppBar(
                              title: Text(context.t('関連する計測', 'Related flips')),
                            ),
                            body: HistoryPage(
                              controller: controller,
                              unassignedOnly: false,
                              relatedSession: id,
                            ),
                          ),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.history),
                    label: Text(context.t('記録を見る', 'View flips')),
                  ),
                  if (controller.videos.supported)
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              VideosPage(controller, relatedSession: id),
                        ),
                      ),
                      icon: const Icon(Icons.video_library_outlined),
                      label: Text(context.t('動画を見る', 'View videos')),
                    ),
                  if (session.plan.competitive)
                    FilledButton.icon(
                      onPressed: controller.session != null
                          ? null
                          : () => openCapture(
                              context,
                              controller,
                              replay: session,
                              initial: (
                                plan: session.plan,
                                roster: [
                                  for (final member in session.competitors)
                                    Competitor(
                                      member.id,
                                      member.name,
                                      member.color,
                                      anonymous: member.anonymous,
                                      playerId: controller
                                          .player(member.playerId)
                                          ?.id,
                                    ),
                                ],
                              ),
                            ),
                      icon: const Icon(Icons.replay),
                      label: Text(context.t('再戦', 'Play again')),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    },
  );
}
