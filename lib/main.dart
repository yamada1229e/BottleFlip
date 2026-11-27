import 'package:material_ui/material_ui.dart';

import 'domain/models.dart';
import 'services/controller.dart';
import 'services/platform.dart' as platform;
import 'services/sensor.dart';
import 'services/storage.dart';
import 'ui/app.dart';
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
  final _store = LocalFlipStore();
  late Future<FlipController> _load = _create();
  FlipController? _controller;
  bool _recovering = false;

  Future<FlipController> _create() async {
    final data = await _store.load();
    return _controller = FlipController(
      store: _store,
      data: data,
      sensor: DemoSensor(),
      engine: const DemoJudgment(),
    );
  }

  Future<void> _recover(BuildContext context) async {
    if (_recovering) return;
    setState(() => _recovering = true);
    try {
      final source = await platform.pickBackup();
      if (source == null || !context.mounted) return;
      final data = FlipData.decode(source);
      final accepted = await confirm(
        context,
        'バックアップを復元 / Restore backup',
        '保存データを置き換えます。\nReplace the locally saved data.',
        action: '復元 / Restore',
      );
      if (!accepted || !mounted) return;
      await _store.save(data);
      if (mounted) setState(() => _load = _create());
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
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: snapshot.hasError
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          '保存データを読み込めませんでした。\nCould not read local data.',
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
                                : () => _recover(context),
                            child: const Text('バックアップを復元 / Restore backup'),
                          ),
                        ),
                      ],
                    )
                  : const CircularProgressIndicator(color: Color(0xffa4ff00)),
            ),
          ),
        ),
      );
    },
  );
}
