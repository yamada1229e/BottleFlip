import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../services/controller.dart';
import 'design.dart';
import 'graphics.dart';

class AchievementsPage extends StatefulWidget {
  const AchievementsPage(this.controller, {super.key});
  final FlipController controller;

  @override
  State<AchievementsPage> createState() => _AchievementsPageState();
}

class _AchievementsPageState extends State<AchievementsPage> {
  Object player = PlayerChoice.all;
  BadgeCategory? category;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final selection =
        player is String && controller.player(player as String) == null
        ? PlayerChoice.all
        : player;
    final badges = profileAchievements(
      controller.data,
      player: selection is String ? selection : null,
    );
    final suggestion = nextBadge(badges);
    final unlocked = badges.where((badge) => badge.unlocked).length;
    return PageBody(
      storageKey: 'achievements',
      slivers: [
        SliverLayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.crossAxisExtent;
            final minimum = MediaQuery.textScalerOf(context).scale(152);
            final columns = ((width + 10) / (minimum + 10)).floor().clamp(1, 4);
            final cellWidth = (width - (columns - 1) * 10) / columns;
            final visible = badges.where(
              (item) => category == null || item.badge.category == category,
            ).toList(growable: false);
            return SliverList.builder(
              itemCount: (visible.length / columns).ceil(),
              itemBuilder: (_, row) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Wrap(
                  spacing: 10,
                  children: [
                    for (final badge in visible.skip(row * columns).take(columns))
                      SizedBox(width: cellWidth, child: _BadgeCard(badge)),
                  ],
                ),
              ),
            );
          },
        ),
      ],
      children: [
        PageHeading(
          context.t('実績', 'Achievements'),
          subtitle: context.t(
            '$unlocked / ${badges.length} 個のバッジを解除',
            '$unlocked of ${badges.length} badges unlocked',
          ),
        ),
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
        if (suggestion != null)
          Surface(
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.stars_outlined),
              title: Text(
                context.t(
                  '次の実績 ${suggestion.badge.name}',
                  'Up next · ${suggestion.badge.name}',
                ),
              ),
              subtitle: Text(context.condition(suggestion.badge)),
              trailing: Text('${suggestion.value}/${suggestion.badge.goal}'),
            ),
          ),
        DropdownButtonFormField<BadgeCategory>(
          isExpanded: true,
          decoration: InputDecoration(
            labelText: context.t('カテゴリー', 'Category'),
          ),
          initialValue: category,
          items: [
            DropdownMenuItem(value: null, child: Text(context.t('すべて', 'All'))),
            for (final item in BadgeCategory.values)
              DropdownMenuItem(
                value: item,
                child: Text(_category(context, item)),
              ),
          ],
          onChanged: (value) => setState(() => category = value),
        ),
        const SizedBox(height: 18),
      ],
    );
  }
}

class _BadgeCard extends StatelessWidget {
  const _BadgeCard(this.progress);
  final BadgeProgress progress;

  @override
  Widget build(BuildContext context) {
    if (progress.badge.secret && !progress.unlocked) {
      return Surface(
        child: Column(
          children: [
            const SizedBox(height: 20),
            const Icon(Icons.lock_outline, size: 42),
            const SizedBox(height: 12),
            Text(context.t('シークレット実績', 'Secret badge')),
          ],
        ),
      );
    }
    return Surface(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 360),
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: Medal(progress, key: ValueKey(progress.unlocked)),
          ),
          const SizedBox(height: 5),
          Text(
            progress.badge.name,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 13,
              letterSpacing: 0.35,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            context.condition(progress.badge),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.muted, fontSize: 11, height: 1.2),
          ),
          const SizedBox(height: 10),
          TweenAnimationBuilder<double>(
            tween: Tween(end: progress.value / progress.badge.goal),
            duration: const Duration(milliseconds: 420),
            builder: (context, value, _) => LinearProgressIndicator(
              value: value,
              minHeight: 4,
              color: progress.unlocked ? context.signal : context.muted,
              backgroundColor: context.border,
              borderRadius: BorderRadius.circular(9),
              semanticsLabel: context.t('達成進捗', 'Progress'),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            progress.unlocked
                ? context.dateTime(progress.unlockedAt!)
                : '${progress.value} / ${progress.badge.goal}',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: progress.unlocked ? context.signal : context.muted,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }
}

String _category(BuildContext context, BadgeCategory value) => switch (value) {
  BadgeCategory.landing => context.t('成功', 'Landings'),
  BadgeCategory.cap => context.t('キャップ', 'Cap landings'),
  BadgeCategory.streak => context.t('連続成功', 'Streaks'),
  BadgeCategory.practice => context.t('練習・継続', 'Practice'),
  BadgeCategory.versus => context.t('対戦', 'Matches'),
  BadgeCategory.bottle => context.t('ボトル・水量', 'Bottle and water'),
  BadgeCategory.video => context.t('動画', 'Video'),
  BadgeCategory.secret => context.t('シークレット', 'Secret'),
};
