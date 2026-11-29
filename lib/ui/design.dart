import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/analytics.dart';
import '../domain/models.dart';
import '../services/controller.dart';
import '../services/storage.dart';

const flightLime = Color(0xffc6ff37);
const attemptsColor = Color(0xffff375f);
const uprightColor = Color(0xffa4ff00);
const capColor = Color(0xff00d9ef);
const playerColors = [
  uprightColor,
  capColor,
  attemptsColor,
  Color(0xffbba2ff),
  Color(0xffffaf53),
  Color(0xff88aaff),
];
const playerIcons = [
  Icons.person_rounded,
  Icons.bolt_rounded,
  Icons.nightlight_round,
  Icons.rocket_launch_rounded,
  Icons.local_fire_department_rounded,
  Icons.sports_esports_rounded,
];

extension DesignContext on BuildContext {
  String t(String ja, String en) =>
      Localizations.localeOf(this).languageCode == 'ja' ? ja : en;
  bool get dark => Theme.of(this).brightness == Brightness.dark;
  Color get surface => dark ? const Color(0xff1c1c1e) : Colors.white;
  Color get border => dark ? const Color(0xff343438) : const Color(0xffdddddf);
  Color get muted => dark ? const Color(0xffaaaab2) : const Color(0xff55555f);
  Color get ink => dark ? const Color(0xfff5f5f5) : const Color(0xff17171b);
  Color get signal => dark ? uprightColor : const Color(0xff416c00);

  Color readable(Color color) {
    if (dark) return color;
    final hsl = HSLColor.fromColor(color);
    return hsl.withLightness(math.min(hsl.lightness, 0.25)).toColor();
  }

  String competitorName(Competitor member) =>
      member.anonymous ? t('削除済みプレイヤー', 'Deleted player') : member.name;

  String outcome(Outcome result) => switch (result) {
    Outcome.upright => t('通常成功', 'Upright'),
    Outcome.cap => t('キャップ成功', 'Cap landing'),
    Outcome.miss => t('失敗', 'Miss'),
    Outcome.excluded => t('フリップなし', 'No flip'),
    Outcome.review => t('要確認', 'Needs review'),
  };

  String mode(CaptureMode value, {bool demo = false}) => switch (value) {
    CaptureMode.manual => t('手動計測', 'Manual'),
    CaptureMode.automatic when demo => t('自動計測（デモ）', 'Automatic (demo)'),
    CaptureMode.offline when demo => t('オフライン計測（デモ）', 'Offline (demo)'),
    CaptureMode.automatic => t('自動計測', 'Automatic'),
    CaptureMode.offline => t('オフライン計測', 'Offline capture'),
    CaptureMode.camera => t('AIカメラ計測', 'AI camera'),
    CaptureMode.ble => t('BLEセンサー計測', 'BLE sensor'),
    CaptureMode.hybrid => t('ハイブリッド計測', 'Hybrid measurement'),
  };

  String notice(Notice value) => switch (value) {
    Notice.achievement => t('実績解除', 'Achievement unlocked'),
    Notice.lowBattery => t('バッテリー低下', 'Low battery'),
    Notice.disconnected => t('センサー接続切断', 'Sensor disconnected'),
    Notice.goal => t('目標を達成しました', 'Goal reached'),
    Notice.schedule => t('練習予定の時間です', 'Scheduled practice'),
    Notice.match => t('対戦が終了しました', 'Match finished'),
    Notice.synced => t('同期完了', 'Sync complete'),
  };

  String period(Period value) => switch (value) {
    Period.day => t('今日', 'Day'),
    Period.week => t('今週', 'Week'),
    Period.month => t('今月', 'Month'),
    Period.year => t('今年', 'Year'),
    Period.all => t('全期間', 'All time'),
  };

  String date(DateTime at) =>
      MaterialLocalizations.of(this).formatMediumDate(at.toLocal());

  String dateTime(DateTime at) {
    final time = MaterialLocalizations.of(this).formatTimeOfDay(
      TimeOfDay.fromDateTime(at.toLocal()),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(this),
    );
    return '${date(at)} · $time';
  }

  String condition(BadgeDefinition badge) {
    final goal = badge.goal;
    return switch (badge.metric) {
      AchievementMetric.successes => t(
        '累計 $goal 回成功',
        '$goal total successful flips',
      ),
      AchievementMetric.streak => t(
        '$goal 回連続成功',
        '$goal successful flips in a row',
      ),
      AchievementMetric.caps => t(
        'キャップ累計 $goal 回成功',
        '$goal total cap landings',
      ),
      AchievementMetric.capStreak => t(
        'キャップ $goal 回連続成功',
        '$goal cap landings in a row',
      ),
      AchievementMetric.upright => t('通常着地 $goal 回', '$goal upright landings'),
      AchievementMetric.attempts => t('累計 $goal 回挑戦', '$goal total attempts'),
      AchievementMetric.practiceDays => t(
        '$goal 日練習する',
        'Practise on $goal days',
      ),
      AchievementMetric.practiceChain => t(
        '$goal 日連続で練習',
        'Practise $goal days in a row',
      ),
      AchievementMetric.completedSessions => t(
        '$goal セッションを完了',
        'Complete $goal sessions',
      ),
      AchievementMetric.matchesPlayed => t(
        '$goal 対戦を完了',
        'Complete $goal matches',
      ),
      AchievementMetric.matchWins => t(
        '$goal 対戦で単独優勝',
        'Win $goal matches outright',
      ),
      AchievementMetric.distinctBottles => t(
        '$goal 種類のボトルで計測',
        'Measure with $goal different bottles',
      ),
      AchievementMetric.waterVolumes => t(
        '$goal 種類の水量で計測',
        'Measure with $goal different water amounts',
      ),
      AchievementMetric.videos => t('$goal 件録画を保存', 'Save $goal recordings'),
      AchievementMetric.clips => t('$goal 件の成功場面を保存', 'Save $goal clips'),
    };
  }
}

Color outcomeColor(Outcome outcome) => switch (outcome) {
  Outcome.upright => uprightColor,
  Outcome.cap => capColor,
  Outcome.miss => attemptsColor,
  Outcome.excluded || Outcome.review => const Color(0xff9898a3),
};

IconData outcomeIcon(Outcome outcome) => switch (outcome) {
  Outcome.upright => Icons.check_rounded,
  Outcome.cap => Icons.north_rounded,
  Outcome.miss => Icons.close_rounded,
  Outcome.excluded => Icons.remove_rounded,
  Outcome.review => Icons.help_outline_rounded,
};

ThemeData bottleTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final background = dark ? Colors.black : const Color(0xfff1f1f3);
  final surface = dark ? const Color(0xff1c1c1e) : Colors.white;
  final ink = dark ? const Color(0xfff5f5f5) : const Color(0xff17171b);
  final muted = dark ? const Color(0xffaaaab2) : const Color(0xff55555f);
  return ThemeData(
    brightness: brightness,
    fontFamily: 'Roboto',
    scaffoldBackgroundColor: background,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: uprightColor,
          brightness: brightness,
        ).copyWith(
          primary: dark ? uprightColor : const Color(0xff416c00),
          surface: surface,
          onSurface: ink,
          onSurfaceVariant: muted,
          error: dark ? attemptsColor : const Color(0xffb72042),
        ),
    textTheme: TextTheme(
      displaySmall: TextStyle(
        color: ink,
        fontSize: 42,
        fontWeight: FontWeight.w900,
        letterSpacing: -1.4,
        height: 1.13,
      ),
      headlineSmall: TextStyle(
        color: ink,
        fontSize: 24,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.4,
      ),
      titleMedium: TextStyle(
        color: ink,
        fontSize: 16,
        fontWeight: FontWeight.w700,
      ),
      labelLarge: const TextStyle(fontWeight: FontWeight.w700),
    ),
    dividerColor: dark ? const Color(0xff343438) : const Color(0xffdddddf),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: uprightColor,
        foregroundColor: const Color(0xff182300),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: surface,
      contentTextStyle: TextStyle(color: ink),
      shape: RoundedRectangleBorder(
        side: BorderSide(color: muted.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(16),
      ),
    ),
  );
}

class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.children,
    required this.storageKey,
    this.slivers = const [],
  });
  final List<Widget> children, slivers;
  final String storageKey;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: LayoutBuilder(
      builder: (context, bounds) {
        final gutter = math.max(
          bounds.maxWidth < 360 ? 12.0 : 18.0,
          (bounds.maxWidth - 1100) / 2,
        );
        return CustomScrollView(
          key: PageStorageKey(storageKey),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(gutter, 23, gutter, 32),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverList.list(children: children),
                  ...slivers,
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: context.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(23),
      side: BorderSide(color: context.border),
    ),
    child: Padding(padding: padding, child: child),
  );
}

class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.displaySmall),
      if (subtitle != null) ...[
        const SizedBox(height: 8),
        Text(subtitle!, style: TextStyle(color: context.muted, height: 1.45)),
      ],
      const SizedBox(height: 23),
    ],
  );
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 9),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        ?trailing,
      ],
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, required this.color, this.icon});
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(30),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon case final symbol?) ...[
            Icon(symbol, size: 14, color: context.readable(color)),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: context.readable(color),
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class PlayerAvatar extends StatelessWidget {
  const PlayerAvatar(this.player, {super.key, this.size = 36});
  final Player? player;
  final double size;

  @override
  Widget build(BuildContext context) {
    final value = player;
    final color = value == null ? context.muted : playerColors[value.color];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        shape: BoxShape.circle,
      ),
      child: Icon(
        value == null
            ? Icons.person_outline_rounded
            : playerIcons[value.avatar],
        size: size * 0.56,
        color: context.readable(color),
      ),
    );
  }
}

enum PlayerChoice { all, unassigned }

class PlayerFilter extends StatelessWidget {
  const PlayerFilter({
    super.key,
    required this.players,
    required this.value,
    required this.onChanged,
    this.allowAll = true,
    this.allowUnassigned = false,
  });

  final List<Player> players;
  final Object value;
  final bool allowAll, allowUnassigned;
  final ValueChanged<Object> onChanged;

  @override
  Widget build(BuildContext context) {
    final entries = <DropdownMenuItem<Object>>[
      if (allowAll)
        DropdownMenuItem(
          value: PlayerChoice.all,
          child: Text(context.t('すべてのユーザー', 'All players')),
        ),
      if (allowUnassigned)
        DropdownMenuItem(
          value: PlayerChoice.unassigned,
          child: Text(context.t('未割り当て', 'Unassigned')),
        ),
      for (final player in players)
        DropdownMenuItem(
          value: player.id,
          child: Text(player.name, overflow: TextOverflow.ellipsis),
        ),
    ];
    final current = entries.any((item) => item.value == value)
        ? value
        : entries.first.value;
    return DropdownButtonFormField<Object>(
      key: ValueKey(current),
      initialValue: current,
      isExpanded: true,
      items: entries,
      decoration: InputDecoration(labelText: context.t('ユーザー', 'Player')),
      onChanged: (value) {
        if (value != null) onChanged(value);
      },
    );
  }
}

Iterable<FlipRecord> filterPlayer(
  Iterable<FlipRecord> records,
  Object filter,
) => switch (filter) {
  PlayerChoice.all => records,
  PlayerChoice.unassigned => records.where((record) => record.playerId == null),
  _ => records.where((record) => record.playerId == filter),
};

Future<bool> confirm(
  BuildContext context,
  String title,
  String message, {
  String? action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.t('キャンセル', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action ?? context.t('削除', 'Delete')),
          ),
        ],
      ),
    ) ??
    false;

void message(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<bool> perform(
  BuildContext context,
  Future<void> Function() operation,
) async {
  try {
    await operation();
    return true;
  } on SnapshotConflict {
    if (context.mounted) {
      message(
        context,
        context.t(
          '別のタブでデータが更新されました。最新の内容を確認してから再試行してください。',
          'Data changed in another tab. Review the latest data and try again.',
        ),
      );
    }
    return false;
  } on LocalSnapshotUnavailable {
    if (context.mounted) {
      message(
        context,
        context.t(
          '保存領域を読み込めません。現在の記録をJSONに書き出して保管してください。',
          'Local storage is unavailable. Export a JSON backup to preserve the records still open here.',
        ),
      );
    }
    return false;
  } catch (_) {
    if (context.mounted) {
      message(
        context,
        context.t(
          '操作を完了できませんでした。保存領域や接続状態を確認してください。',
          'Could not complete the action. Check local storage or the device connection.',
        ),
      );
    }
    return false;
  }
}

Future<bool> chooseSessionPlayer(
  BuildContext context,
  FlipController controller,
  String id,
  String? assigned,
) async {
  Object selection = assigned ?? PlayerChoice.unassigned;
  final selected = await showDialog<Object>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.t('セッションの割り当て', 'Assign session')),
      content: SizedBox(
        width: 360,
        child: PlayerFilter(
          players: controller.players,
          value: selection,
          allowAll: false,
          allowUnassigned: true,
          onChanged: (value) => selection = value,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.t('キャンセル', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, selection),
          child: Text(context.t('保存', 'Save')),
        ),
      ],
    ),
  );
  if (selected == null || !context.mounted) return false;
  return perform(
    context,
    () => controller.assignSession(id, selected is String ? selected : null),
  );
}
