import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/controller.dart';
import 'achievements.dart';
import 'capture_labels.dart';
import 'design.dart';
import 'device.dart';
import 'graphics.dart';
import 'history.dart';
import 'home.dart';
import 'settings.dart';
import 'statistics.dart';

class BottleFlipApp extends StatelessWidget {
  const BottleFlipApp(this.controller, {super.key});
  final FlipController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => MaterialApp(
      title: 'BottleFlip',
      debugShowCheckedModeBanner: false,
      supportedLocales: const [Locale('ja'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      locale: Locale(controller.preferences.language),
      darkTheme: bottleTheme(Brightness.dark),
      theme: bottleTheme(Brightness.light),
      themeMode: controller.preferences.dark ? ThemeMode.dark : ThemeMode.light,
      home: _Shell(controller),
    ),
  );
}

class _Shell extends StatefulWidget {
  const _Shell(this.controller);
  final FlipController controller;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final _pages = PageStorageBucket();
  late final StreamSubscription<AppEvent> _events;
  late final Timer _clock;
  int _tab = 0;
  bool _unassigned = false;
  bool _syncNoticeQueued = false;

  @override
  void initState() {
    super.initState();
    _events = widget.controller.events.listen(_showEvent);
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _events.cancel();
    _clock.cancel();
    super.dispose();
  }

  void _showEvent(AppEvent event) {
    if (!mounted) return;
    if (event.interruption case final issue?) {
      message(context, captureMessage(context, issue));
      return;
    }
    if (event.error != null) {
      message(
        context,
        context.t('記録の保存または同期に失敗しました。', 'Could not save or sync the flip.'),
      );
      return;
    }
    if (event.notice == Notice.synced) {
      if (_tab == 0 || _syncNoticeQueued) return;
      _syncNoticeQueued = true;
      final banner = ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.notice(Notice.synced)),
          duration: const Duration(seconds: 2),
          showCloseIcon: true,
        ),
      );
      unawaited(banner.closed.then((_) => _syncNoticeQueued = false));
      return;
    }
    if (event.notice != Notice.achievement) {
      if (event.notice case final notice?) {
        message(context, context.notice(notice));
      }
      return;
    }
    if (_tab == 0 && widget.controller.session != null) return;
    final badges = event.badges;
    final first = badges.first;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 4),
        content: Row(
          children: [
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 550),
              curve: Curves.easeOutBack,
              builder: (_, value, child) =>
                  Transform.scale(scale: value, child: child),
              child: Medal(first, size: 43),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${context.notice(Notice.achievement)}\n${badges.map((badge) => badge.badge.name).join(' · ')}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _navigate(int tab, {bool unassigned = false}) => setState(() {
    _tab = tab;
    _unassigned = unassigned;
  });

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final destinations = [
      (context.t('ホーム', 'Home'), Icons.home_outlined, Icons.home_rounded),
      (
        context.t('履歴', 'History'),
        Icons.history_rounded,
        Icons.history_rounded,
      ),
      (
        context.t('統計', 'Stats'),
        Icons.bar_chart_outlined,
        Icons.bar_chart_rounded,
      ),
      (
        context.t('実績', 'Badges'),
        Icons.emoji_events_outlined,
        Icons.emoji_events_rounded,
      ),
      (
        context.t('設定', 'Settings'),
        Icons.settings_outlined,
        Icons.settings_rounded,
      ),
    ];
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _TopBar(controller),
            Expanded(
              child: PageStorage(
                bucket: _pages,
                child: switch (_tab) {
                  0 => HomePage(
                    controller: controller,
                    onUnassigned: () => _navigate(1, unassigned: true),
                    onAchievements: () => _navigate(3),
                    onDevice: () => openDevice(context, controller),
                  ),
                  1 => HistoryPage(
                    key: ValueKey(_unassigned),
                    controller: controller,
                    unassignedOnly: _unassigned,
                  ),
                  2 => StatisticsPage(controller),
                  3 => AchievementsPage(controller),
                  _ => SettingsPage(controller),
                },
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: context.dark ? const Color(0xff101110) : Colors.white,
          border: Border(top: BorderSide(color: context.border)),
        ),
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: NavigationBar(
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                height: 65,
                selectedIndex: _tab,
                onDestinationSelected: _navigate,
                indicatorColor: flightLime.withValues(
                  alpha: context.dark ? 0.14 : 0.26,
                ),
                destinations: [
                  for (final (label, icon, selectedIcon) in destinations)
                    NavigationDestination(
                      label: label,
                      icon: Icon(icon, size: 22, color: context.muted),
                      selectedIcon: Icon(
                        selectedIcon,
                        size: 22,
                        color: context.signal,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar(this.controller);
  final FlipController controller;

  @override
  Widget build(BuildContext context) {
    final japanese = controller.preferences.language == 'ja';
    final connected = controller.status.connected;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.border)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1136),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: Image.asset(
                    'assets/images/bottleflip-mark.png',
                    width: 37,
                    height: 37,
                    excludeFromSemantics: true,
                  ),
                ),
                const SizedBox(width: 11),
                const Expanded(
                  child: Text(
                    'BottleFlip',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -1.18,
                    ),
                  ),
                ),
                if (connected) ...[
                  const StatusPill(
                    'BLE',
                    color: uprightColor,
                    icon: Icons.bluetooth_connected_rounded,
                  ),
                  const SizedBox(width: 8),
                ],
                IconButton(
                  tooltip: japanese ? 'Switch to English' : '日本語に切り替え',
                  onPressed: () => perform(
                    context,
                    () => controller.setPreferences(
                      (p) => p.copyWith(
                        language: p.language == 'ja' ? 'en' : 'ja',
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.language_rounded, size: 22),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
