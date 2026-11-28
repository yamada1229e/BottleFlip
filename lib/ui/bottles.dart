import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/bottle_photo.dart';
import '../services/capture_platform.dart';
import '../services/capture_ports.dart';
import '../services/controller.dart';
import 'bottle_thumbnail.dart';
import 'capture_labels.dart';
import 'design.dart';

class BottlesPage extends StatelessWidget {
  const BottlesPage(this.controller, {super.key});
  final FlipController controller;

  void _edit(BuildContext context, BottleProfile? bottle) => showDialog<void>(
    context: context,
    builder: (_) => _BottleForm(controller, bottle),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final bottles = controller.bottles.toList()
        ..sort(
          (a, b) => a.favorite == b.favorite
              ? a.name.compareTo(b.name)
              : a.favorite
              ? -1
              : 1,
        );
      return Scaffold(
        appBar: AppBar(title: Text(context.t('ボトル管理', 'Bottle profiles'))),
        body: PageBody(
          storageKey: 'bottles',
          children: [
            FilledButton.icon(
              onPressed: () => _edit(context, null),
              icon: const Icon(Icons.add),
              label: Text(context.t('ボトルを登録', 'Add bottle')),
            ),
            if (bottles.isEmpty)
              Text(
                context.t(
                  'バーコードがなくても商品を登録できます。',
                  'You can add a bottle without a barcode.',
                ),
              ),
            for (final bottle in bottles)
              Surface(
                child: ListTile(
                  leading: BottleThumbnail(bottle),
                  title: Text(bottle.name),
                  subtitle: Text(
                    [
                      if (bottle.maker.isNotEmpty) bottle.maker,
                      if (bottle.capacityMl case final capacity?)
                        '$capacity mL',
                      if (bottle.barcode != null) bottle.barcode!,
                    ].join(' · '),
                  ),
                  onTap: () => _edit(context, bottle),
                  trailing: IconButton(
                    tooltip: context.t('削除', 'Delete'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () async {
                      final accepted = await confirm(
                        context,
                        context.t('ボトルを削除', 'Delete bottle'),
                        context.t(
                          '過去の記録はそのまま保持します。',
                          'Existing flip records will be kept.',
                        ),
                      );
                      if (accepted && context.mounted) {
                        await perform(
                          context,
                          () => controller.deleteBottle(bottle.id),
                        );
                      }
                    },
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _BottleForm extends StatefulWidget {
  const _BottleForm(this.controller, this.bottle);
  final FlipController controller;
  final BottleProfile? bottle;

  @override
  State<_BottleForm> createState() => _BottleFormState();
}

class _BottleFormState extends State<_BottleForm> {
  late final _name = TextEditingController(text: widget.bottle?.name);
  late final _maker = TextEditingController(text: widget.bottle?.maker);
  late final _code = TextEditingController(text: widget.bottle?.barcode);
  late final _capacity = TextEditingController(
    text: widget.bottle?.capacityMl?.toString(),
  );
  late bool _favorite = widget.bottle?.favorite ?? false;
  late bool _tune = widget.bottle?.autoTune ?? false;
  late String? _photo = widget.bottle?.photo;
  final _form = GlobalKey<FormState>();
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _maker.dispose();
    _code.dispose();
    _capacity.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final ok = await perform(
      context,
      () => widget.controller.saveBottle(
        id: widget.bottle?.id,
        name: _name.text,
        maker: _maker.text,
        barcode: _code.text.trim().isEmpty ? null : _code.text.trim(),
        capacityMl: int.tryParse(_capacity.text.trim()),
        photo: _photo,
        removePhoto: _photo == null,
        favorite: _favorite,
        autoTune: _tune,
      ),
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottle = widget.controller.bottle(widget.bottle?.id);
    return AlertDialog(
      title: Text(context.t('ボトル情報', 'Bottle details')),
      content: SizedBox(
        width: 410,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: context.t('商品名', 'Product name'),
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? context.t('必須', 'Required')
                      : null,
                ),
                TextFormField(
                  controller: _maker,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: context.t('メーカー', 'Manufacturer'),
                  ),
                ),
                TextFormField(
                  controller: _capacity,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: context.t(
                      '容量 mL（任意）',
                      'Capacity in mL (optional)',
                    ),
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) return null;
                    final n = int.tryParse(value.trim());
                    return n != null && n > 0 && n <= 100000
                        ? null
                        : context.t('容量を確認してください', 'Check the capacity');
                  },
                ),
                TextFormField(
                  controller: _code,
                  maxLength: 13,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: context.t('JAN/EAN（任意）', 'JAN/EAN (optional)'),
                  ),
                  validator: (value) =>
                      value == null ||
                          value.trim().isEmpty ||
                          validBarcode(value.trim())
                      ? null
                      : context.t(
                          'JAN/EAN の桁数またはチェック桁を確認してください',
                          'Check the JAN/EAN length and check digit',
                        ),
                ),
                OutlinedButton.icon(
                  onPressed: _saving
                      ? null
                      : () async {
                          final code = await Navigator.of(context).push<String>(
                            MaterialPageRoute<String>(
                              builder: (_) => const _ScanPage(),
                            ),
                          );
                          if (mounted && code != null) _code.text = code;
                        },
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(context.t('カメラで読み取る', 'Scan with camera')),
                ),
                if (_photo case final photo?)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Image.memory(
                      base64Decode(photo),
                      height: 94,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.broken_image_outlined),
                    ),
                  ),
                if (supportsBottlePhotos)
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: _saving
                            ? null
                            : () async {
                                try {
                                  final photo = await pickBottlePhoto();
                                  if (photo != null && mounted) {
                                    setState(() => _photo = photo);
                                  }
                                } catch (_) {
                                  if (context.mounted) {
                                    message(
                                      context,
                                      context.t(
                                        '4 MiB以下のJPEG、PNG、WebPを選んでください',
                                        'Choose a JPEG, PNG or WebP up to 4 MiB',
                                      ),
                                    );
                                  }
                                }
                              },
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                        label: Text(
                          context.t(
                            '端末から商品画像を選ぶ',
                            'Choose a local product photo',
                          ),
                        ),
                      ),
                      if (_photo != null)
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => setState(() => _photo = null),
                          child: Text(context.t('画像を外す', 'Remove photo')),
                        ),
                    ],
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _favorite,
                  title: Text(context.t('お気に入り', 'Favorite')),
                  onChanged: (value) => setState(() => _favorite = value),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _tune,
                  title: Text(
                    context.t('修正履歴から自動調整', 'Tune from reviewed records'),
                  ),
                  onChanged: (value) => setState(() => _tune = value),
                ),
                if (bottle != null) ...[
                  Text(context.t('調整履歴', 'Tuning history')),
                  for (final update in bottle.changes.reversed)
                    Text('${context.dateTime(update.at)} · ${update.samples}'),
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () async {
                                await perform(
                                  context,
                                  () => widget.controller.changeBottleRules(
                                    bottle.id,
                                    undo: false,
                                  ),
                                );
                                if (mounted) setState(() {});
                              },
                        child: Text(context.t('初期設定へ', 'Reset rules')),
                      ),
                      TextButton(
                        onPressed: _saving || bottle.changes.isEmpty
                            ? null
                            : () async {
                                await perform(
                                  context,
                                  () => widget.controller.changeBottleRules(
                                    bottle.id,
                                    undo: true,
                                  ),
                                );
                                if (mounted) setState(() {});
                              },
                        child: Text(
                          context.t('前回の調整前へ', 'Restore previous rules'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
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
          child: Text(context.t('保存', 'Save')),
        ),
      ],
    );
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();
  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> with WidgetsBindingObserver {
  final _camera = createCamera();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _camera.suspend().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() => _busy = true);
    try {
      if (!_camera.isOpen) {
        await _camera.open(const CameraOptions(facing: 'environment'));
      } else {
        final code = await _camera.scanBarcode();
        if (!mounted) return;
        if (code == null) {
          message(
            context,
            context.t(
              'JAN/EAN が見つかりません。枠内に合わせてください。',
              'No JAN/EAN code found. Center it in the preview.',
            ),
          );
        } else {
          Navigator.pop(context, code);
        }
      }
    } on CaptureException catch (error) {
      if (mounted) message(context, captureMessage(context, error.issue));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.t('バーコードを読み取る', 'Scan a barcode'))),
    body: PageBody(
      storageKey: 'scan-bottle',
      children: [
        if (_camera.isOpen)
          AspectRatio(
            aspectRatio: 16 / 9,
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              onElementCreated: _camera.attachPreview,
            ),
          ),
        if (!_camera.supportsBarcode || _camera.unavailable != null)
          Text(
            context.t(
              'この環境ではカメラ読み取りを利用できません。手入力で登録できます。',
              'Scanning is unavailable here. Enter the barcode manually.',
            ),
          )
        else
          FilledButton(
            onPressed: _busy ? null : _scan,
            child: Text(
              _camera.isOpen
                  ? context.t('読み取る', 'Scan now')
                  : context.t('カメラを開く', 'Open camera'),
            ),
          ),
      ],
    ),
  );
}
