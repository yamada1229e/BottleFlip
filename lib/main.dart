import 'dart:async';

import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:material_ui/material_ui.dart';

import 'domain/backup_limits.dart';
import 'domain/models.dart';
import 'services/backups.dart';
import 'services/controller.dart';
import 'services/platform.dart' as platform;
import 'services/storage.dart';
import 'services/snapshot.dart';
import 'ui/app.dart';
import 'ui/backup_dialog.dart';
import 'ui/design.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _Bootstrap());
}

class _Bootstrap extends StatefulWidget {
  const _Bootstrap();

  @override
  State<_Bootstrap> createState() => _BootstrapState();
}

class _BootstrapState extends State<_Bootstrap> {
  final _store = createLocalFlipStore();
  late Future<FlipController> _load = _create();
  FlipController? _controller;
  bool _recovering = false;
  bool _fullFontReady = false, _loadingFont = false;
  DateTime? _retryFontAfter;
  FlipData? _checkedTextData;
  bool _extendedNames = false;
  static final _extendedText = RegExp(r'[^\x20-\x7e]');

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_editing);
  }

  void _editing() {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus?.findAncestorWidgetOfExactType<EditableText>() != null) {
      unawaited(_loadFullFont());
    }
  }

  void _considerStoredText() {
    if (_fullFontReady || _loadingFont) return;
    final c = _controller;
    if (c == null) return;
    final data = c.data;
    if (!identical(data, _checkedTextData)) {
      _checkedTextData = data;
      _extendedNames =
          data.players.any((item) => _extendedText.hasMatch(item.name)) ||
          data.bottles.any(
            (item) =>
                _extendedText.hasMatch(item.name) ||
                _extendedText.hasMatch(item.maker),
          ) ||
          data.journal.schedules.any(
            (item) => _extendedText.hasMatch(item.title),
          ) ||
          data.sessions.any(
            (session) => session.competitors.any(
              (item) => _extendedText.hasMatch(item.name),
            ),
          ) ||
          data.records.any(
            (item) => _extendedText.hasMatch(item.bottleName ?? ''),
          ) ||
          data.pending.any(
            (item) => _extendedText.hasMatch(item.bottleName ?? ''),
          );
    }
    if (_extendedNames ||
        _extendedText.hasMatch(c.camera.deviceLabel ?? '') ||
        _extendedText.hasMatch(c.status.name ?? '')) {
      unawaited(_loadFullFont());
    }
  }

  Future<void> _loadFullFont() async {
    if (_fullFontReady ||
        _loadingFont ||
        (_retryFontAfter?.isAfter(DateTime.now()) ?? false)) {
      return;
    }
    _loadingFont = true;
    try {
      final loader = FontLoader('Roboto')
        ..addFont(rootBundle.load('assets/fonts/NotoSansCJKjp-Regular.otf'));
      await loader.load();
      _fullFontReady = true;
      _checkedTextData = null;
    } catch (_) {
      // Avoid repeated network work while the full font is unavailable offline.
      _retryFontAfter = DateTime.now().add(const Duration(seconds: 30));
    } finally {
      _loadingFont = false;
    }
  }

  Future<FlipController> _create() async {
    final data = await _store.load();
    final controller = FlipController(store: _store, data: data);
    if (!mounted) {
      controller.dispose();
      return controller;
    }
    _controller = controller;
    unawaited(controller.reconcileVideoCredits());
    controller.addListener(_considerStoredText);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _considerStoredText();
    });
    return controller;
  }

  Future<void> _recover(
    BuildContext context,
    SnapshotWrite kind, {
    bool clipboard = false,
  }) async {
    if (_recovering) return;
    setState(() => _recovering = true);
    try {
      final (data, title, body) = switch (kind) {
        SnapshotWrite.restore => (
          await readBackup(
            clipboard: clipboard,
            confirmLargeFile: (bytes) => confirmLargeBackup(context, bytes),
          ),
          'バックアップを復元 / Restore backup',
          '保存データを置き換えます。\nReplace the locally saved data.',
        ),
        SnapshotWrite.undoRestore => (
          await _store.loadPrevious(),
          '復元を取り消す / Undo restore',
          '前回の復元前に戻します。\nReturn to the data before the last restore.',
        ),
        SnapshotWrite.erase => (
          FlipData(),
          '空の状態で開始 / Start empty',
          '空の保存データを作成します。\nCreate an empty local snapshot.',
        ),
        SnapshotWrite.save => throw StateError('Invalid recovery operation'),
      };
      if (data == null || !context.mounted) return;
      final accepted = await confirm(
        context,
        title,
        body,
        action: '続行 / Continue',
      );
      if (!accepted || !mounted) return;
      await _store.save(data, kind: kind);
      if (mounted) setState(() => _load = _create());
    } on BackupLimitException {
      if (context.mounted) {
        message(
          context,
          'バックアップが上限を超えています。 / Backup exceeds the import limits.',
        );
      }
    } catch (_) {
      if (context.mounted) {
        message(context, 'バックアップを復元できませんでした。 / Could not restore the backup.');
      }
    } finally {
      if (mounted) setState(() => _recovering = false);
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_editing);
    _controller?.removeListener(_considerStoredText);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FlipController>(
    future: _load,
    builder: (context, snapshot) {
      if (snapshot.data case final controller?) {
        return BottleFlipApp(controller);
      }
      return MaterialApp(
        title: 'BottleFlip',
        debugShowCheckedModeBanner: false,
        theme: bottleTheme(Brightness.dark),
        home: Scaffold(
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: snapshot.hasError
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            snapshot.error is LocalStorageUpgradeBlocked
                                ? '古いBottleFlipのタブを閉じてから再試行してください。\nClose older BottleFlip tabs, then retry.'
                                : '保存データを読み込めませんでした。\nCould not read local data.',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton(
                            onPressed: _recovering
                                ? null
                                : () => setState(() => _load = _create()),
                            child: const Text('再試行 / Retry'),
                          ),
                          Builder(
                            builder: (context) => TextButton(
                              onPressed: _recovering
                                  ? null
                                  : () => _recover(
                                      context,
                                      SnapshotWrite.restore,
                                    ),
                              child: const Text('バックアップを復元 / Restore backup'),
                            ),
                          ),
                          if (platform.supportsBackupClipboard)
                            Builder(
                              builder: (context) => TextButton(
                                onPressed: _recovering
                                    ? null
                                    : () => _recover(
                                        context,
                                        SnapshotWrite.restore,
                                        clipboard: true,
                                      ),
                                child: const Text(
                                  'コピーしたJSONから復元 / Restore from clipboard',
                                ),
                              ),
                            ),
                          if (_store.hasPrevious)
                            Builder(
                              builder: (context) => TextButton(
                                onPressed: _recovering
                                    ? null
                                    : () => _recover(
                                        context,
                                        SnapshotWrite.undoRestore,
                                      ),
                                child: const Text('復元を取り消す / Undo restore'),
                              ),
                            ),
                          if (snapshot.error case LocalSnapshotUnavailable(
                            missing: true,
                          ))
                            Builder(
                              builder: (context) => TextButton(
                                onPressed: _recovering
                                    ? null
                                    : () => _recover(
                                        context,
                                        SnapshotWrite.erase,
                                      ),
                                child: const Text('空の状態で開始 / Start empty'),
                              ),
                            ),
                        ],
                      )
                    : const CircularProgressIndicator(color: Color(0xffa4ff00)),
              ),
            ),
          ),
        ),
      );
    },
  );
}
