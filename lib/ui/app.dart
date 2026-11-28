import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/app_features.dart' as platform;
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

class BottleFlipApp extends StatefulWidget {
  const BottleFlipApp(this.controller, {super.key});
  final FlipController controller;

  @override
  State<BottleFlipApp> createState() => _BottleFlipAppState();
}

class _BottleFlipAppState extends State<BottleFlipApp> {
  late final _lightTheme = bottleTheme(Brightness.light);
  late final _darkTheme = bottleTheme(Brightness.dark);
  late Object _lastState;

  Object get _shellState {
    final c = widget.controller;
    return (c.data, c.session, c.currentMode, c.status.name,
      c.status.connected, c.status.battery, c.canUndoRestore);
  }

  void _sync() {
    final state = _shellState;
    if (state != _lastState) setState(() => _lastState = state);
  }

  @override
  void initState() {
    super.initState();
    _lastState = _shellState;
    widget.controller.addListener(_sync);
  }

  @override
  void didUpdateWidget(BottleFlipApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_sync);
    _lastState = _shellState;
    widget.controller.addListener(_sync);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return MaterialApp(
      title: 'BottleFlip',
      debugShowCheckedModeBanner: false,
      supportedLocales: const [Locale('ja'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      locale: Locale(controller.preferences.language),
      darkTheme: _darkTheme,
      theme: _lightTheme,
      themeMode: controller.preferences.dark ? ThemeMode.dark : ThemeMode.light,
      home: _Shell(controller, key: ObjectKey(controller)),
    );
  }
}

class _Shell extends StatefulWidget {
  const _Shell(this.controller, {super.key});
  final FlipController controller;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> with WidgetsBindingObserver {
  final _pages = PageStorageBucket();
  late final StreamSubscription<AppEvent> _events;
  Timer? _clock;
  late DateTime _displayDay;
  late final StreamSubscription<void> _pwa;
  bool _updateShown = false;
  int _badgeCount = 0;
  int _tab = 0;
  bool _unassigned = false;
  bool _syncNoticeQueued = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _displayDay = DateUtils.dateOnly(widget.controller.now);
    _events = widget.controller.events.listen(_showEvent);
    platform.enableSound(widget.controller.preferences.sounds.isNotEmpty);
    platform.setAppBadge(0);
    _pwa = platform.pwaChanges().listen((_) => _showUpdate());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showUpdate();
      if (mounted) unawaited(widget.controller.checkPracticeReminders());
    });
    _startClock();
  }

  void _checkTime() {
    final day = DateUtils.dateOnly(widget.controller.now);
    final hasSchedule = widget.controller.data.journal.schedules.isNotEmpty;
    if (day != _displayDay || _tab == 0 && hasSchedule) {
      setState(() => _displayDay = day);
    }
    if (hasSchedule) unawaited(widget.controller.checkPracticeReminders());
  }

  void _startClock() {
    _clock ??= Timer.periodic(const Duration(seconds: 30), (_) => _checkTime());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startClock();
      _checkTime();
    } else if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _clock?.cancel();
      _clock = null;
    }
  }

  @override
  void dispose() {
    _events.cancel();
    _clock?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _pwa.cancel();
    super.dispose();
  }

  void _showUpdate() {
    if (!mounted || _updateShown || !platform.pwaInfo().updateReady) return;
    _updateShown = true;
    message(
      context,
      context.t(
        '新しいバージョンの準備ができました。作業を保存してから開き直してください。',
        'An update is ready. Save your work before reopening BottleFlip.',
      ),
    );
  }

  void _showEvent(AppEvent event) {
    if (!mounted) return;
    if (event.sound case final sound?) platform.playSound(sound);
    if ({
      Notice.achievement,
      Notice.goal,
      Notice.schedule,
      Notice.match,
    }.contains(event.notice)) {
      _badgeCount = (_badgeCount + 1).clamp(0, 99);
      platform.setAppBadge(_badgeCount);
    }
    if (event.modeChanged) {
      final mode = event.activeMode;
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      message(
        context,
        mode == null
            ? context.t(
                '計測を一時停止しました。計測元を確認してください。',
                'Measurement paused. Check the available inputs.',
              )
            : context.t(
                '計測方式を${context.mode(mode)}に変更しました',
                'Switched to ${context.mode(mode)}.',
              ),
      );
      return;
    }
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
        final summary = context.notice(notice);
        message(
          context,
          event.detail == null ? summary : '$summary · ${event.detail}',
        );
      }
      return;
    }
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
    if (tab == 0 || tab == 3) {
      _badgeCount = 0;
      platform.setAppBadge(0);
    }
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
