import 'package:material_ui/material_ui.dart';

import '../domain/models.dart';
import '../services/controller.dart';
import '../services/platform.dart' as platform;
import 'design.dart';
import 'device.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.controller, {super.key});
  final FlipController controller;

  Future<void> _restore(BuildContext context) async {
    FlipData? backup;
    final valid = await perform(context, () async {
      final source = await platform.pickBackup();
      if (source == null || source.trim().isEmpty) return;
      try {
        backup = FlipData.decode(source);
      } catch (_) {
        if (context.mounted) {
          message(
            context,
            context.t(
              '対応するBottleFlipのJSONバックアップを選んでください。',
              'Choose a supported BottleFlip JSON backup.',
            ),
          );
        }
      }
    });
    final data = backup;
    if (!valid || data == null || !context.mounted) return;
    final accepted = await confirm(
      context,
      context.t('バックアップを復元', 'Restore backup'),
      context.t(
        '現在のデータを置き換えます。復元対象は記録 ${data.records.length} 件、ユーザー ${data.players.length} 人です。',
        'Replace the current data with ${data.records.length} records and ${data.players.length} players.',
      ),
      action: context.t('復元', 'Restore'),
    );
    if (!accepted || !context.mounted) return;
    final restored = await perform(context, () => controller.restore(data));
    if (restored && context.mounted) {
      message(context, context.t('バックアップを復元しました', 'Backup restored'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = controller.preferences;
    final players = controller.players;
    return PageBody(
      storageKey: 'settings',
      children: [
        PageHeading(context.t('設定', 'Settings')),
        SectionHeading(context.t('ユーザーとデバイス', 'Players & device')),
        _SettingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.group_outlined),
              title: Text(context.t('ユーザー管理', 'Manage players')),
              subtitle: Text(
                context.t(
                  '${players.length} 人のユーザー',
                  '${players.length} players',
                ),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => _PlayersPage(controller),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.bluetooth_rounded),
              title: Text(context.t('デバイス管理', 'Manage device')),
              subtitle: Text(
                settings.demoEnabled
                    ? context.t('デモモード', 'Demo mode')
                    : context.t('実機未接続', 'Hardware disconnected'),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openDevice(context, controller),
            ),
          ],
        ),
        const SizedBox(height: 22),
        SectionHeading(context.t('アプリの表示', 'App display')),
        _SettingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.language_rounded),
              title: Text(context.t('言語', 'Language')),
              trailing: DropdownButton<String>(
                value: settings.language,
                items: const [
                  DropdownMenuItem(value: 'ja', child: Text('日本語')),
                  DropdownMenuItem(value: 'en', child: Text('English')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    perform(
                      context,
                      () => controller.setPreferences(
                        (p) => p.copyWith(language: value),
                      ),
                    );
                  }
                },
              ),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.dark_mode_outlined),
              title: Text(context.t('ダークモード', 'Dark mode')),
              value: settings.dark,
              onChanged: (value) => perform(
                context,
                () => controller.setPreferences((p) => p.copyWith(dark: value)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),
        SectionHeading(context.t('通知', 'Notifications')),
        _SettingsGroup(
          children: [
            ExpansionTile(
              leading: const Icon(Icons.notifications_none_rounded),
              title: Text(context.t('アプリ内通知', 'In-app notifications')),
              children: [
                for (final notice in Notice.values)
                  SwitchListTile(
                    title: Text(context.notice(notice)),
                    value: settings.notices.contains(notice),
                    onChanged: (enabled) => perform(
                      context,
                      () => controller.setPreferences((p) {
                        final notices = {...p.notices};
                        enabled ? notices.add(notice) : notices.remove(notice);
                        return p.copyWith(notices: notices);
                      }),
                    ),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 22),
        SectionHeading(context.t('データ管理', 'Data management')),
        _SettingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: Text(
                platform.supportsBackupFiles
                    ? context.t('JSONバックアップを保存', 'Download JSON backup')
                    : context.t('JSONバックアップをコピー', 'Copy JSON backup'),
              ),
              subtitle: Text(
                context.t(
                  'バックアップ形式 v${FlipData.formatVersion}',
                  'Backup format v${FlipData.formatVersion}',
                ),
              ),
              onTap: () async {
                final saved = await perform(
                  context,
                  () => platform.exportJson(
                    controller.data.encode(pretty: true),
                    'bottleflip-backup-${controller.now.toIso8601String().split('T').first}.json',
                  ),
                );
                if (saved && context.mounted) {
                  message(
                    context,
                    platform.supportsBackupFiles
                        ? context.t('バックアップを書き出しました', 'Backup exported')
                        : context.t('バックアップをコピーしました', 'Backup copied'),
                  );
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.upload_rounded),
              title: Text(
                platform.supportsBackupFiles
                    ? context.t('JSONバックアップから復元', 'Restore from JSON backup')
                    : context.t('コピーしたJSONから復元', 'Restore from copied JSON'),
              ),
              onTap: () => _restore(context),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              textColor: Theme.of(context).colorScheme.error,
              iconColor: Theme.of(context).colorScheme.error,
              title: Text(context.t('全データを削除', 'Delete all data')),
              onTap: () async {
                final accepted = await confirm(
                  context,
                  context.t('全データを削除', 'Delete all data'),
                  context.t(
                    'この端末の記録、同期待ちデータ、ユーザー、設定を削除します。',
                    'Remove records, pending sync data, players and settings from this device.',
                  ),
                );
                if (accepted && context.mounted) {
                  await perform(context, controller.erase);
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 22),
        SectionHeading(context.t('アプリ情報', 'About')),
        _SettingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: const Text('BottleFlip 0.1.0'),
              subtitle: Text(
                context.t(
                  'アカウント不要 · データは端末に保存',
                  'No account required · data stays on this device',
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Surface(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      children: [
        for (final (index, child) in children.indexed) ...[
          if (index > 0) Divider(height: 1, indent: 55, color: context.border),
          child,
        ],
      ],
    ),
  );
}

class _PlayersPage extends StatelessWidget {
  const _PlayersPage(this.controller);
  final FlipController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Scaffold(
      appBar: AppBar(title: Text(context.t('ユーザー管理', 'Manage players'))),
      body: PageBody(
        storageKey: 'players',
        children: [
          PageHeading(context.t('ユーザー', 'Players')),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: () => _editPlayer(context, null),
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: Text(context.t('ユーザーを追加', 'Add player')),
            ),
          ),
          const SizedBox(height: 15),
          if (controller.players.isEmpty)
            Surface(
              child: Text(
                context.t(
                  'フリップを記録・比較するユーザーを追加できます。',
                  'Add players to track and compare their flips.',
                ),
                style: TextStyle(color: context.muted),
              ),
            )
          else
            _SettingsGroup(
              children: [
                for (final player in controller.players)
                  ListTile(
                    leading: PlayerAvatar(player),
                    title: Text(player.name),
                    trailing: IconButton(
                      tooltip: context.t('ユーザーを削除', 'Delete player'),
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        final accepted = await confirm(
                          context,
                          context.t('ユーザーを削除', 'Delete player'),
                          context.t(
                            '${player.name} の記録は未割り当てになります。',
                            '${player.name}’s flips will become unassigned.',
                          ),
                        );
                        if (accepted && context.mounted) {
                          await perform(
                            context,
                            () => controller.deletePlayer(player.id),
                          );
                        }
                      },
                    ),
                    onTap: () => _editPlayer(context, player),
                  ),
              ],
            ),
        ],
      ),
    ),
  );

  Future<void> _editPlayer(BuildContext context, Player? player) =>
      showDialog<void>(
        context: context,
        builder: (_) => _PlayerDialog(controller, player),
      );
}

class _PlayerDialog extends StatefulWidget {
  const _PlayerDialog(this.controller, this.player);
  final FlipController controller;
  final Player? player;

  @override
  State<_PlayerDialog> createState() => _PlayerDialogState();
}

class _PlayerDialogState extends State<_PlayerDialog> {
  late final name = TextEditingController(text: widget.player?.name);
  late int avatar = widget.player?.avatar ?? 0;
  late int color = widget.player?.color ?? 0;
  final _form = GlobalKey<FormState>();
  bool _busy = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() => _busy = true);
    final saved = await perform(
      context,
      () => widget.controller.savePlayer(
        widget.player?.id,
        name.text,
        avatar,
        color,
      ),
    );
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.player == null
          ? context.t('ユーザーを追加', 'Add player')
          : context.t('ユーザーを編集', 'Edit player'),
    ),
    content: SizedBox(
      width: 360,
      child: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: name,
                autofocus: true,
                maxLength: 32,
                decoration: InputDecoration(labelText: context.t('名前', 'Name')),
                validator: (value) => (value ?? '').trim().isEmpty
                    ? context.t('名前を入力してください', 'Enter a name')
                    : null,
                onFieldSubmitted: (_) => _save(),
              ),
              SectionHeading(context.t('アイコン', 'Icon')),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final (index, icon) in playerIcons.indexed)
                    IconButton.filledTonal(
                      isSelected: avatar == index,
                      icon: Icon(icon),
                      selectedIcon: Icon(icon, color: context.signal),
                      tooltip: '${context.t('アイコン', 'Icon')} ${index + 1}',
                      onPressed: _busy
                          ? null
                          : () => setState(() => avatar = index),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              SectionHeading(context.t('テーマカラー', 'Theme color')),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final (index, swatch) in playerColors.indexed)
                    IconButton.filled(
                      style: IconButton.styleFrom(
                        backgroundColor: swatch,
                        foregroundColor: const Color(0xff191919),
                      ),
                      icon: Icon(
                        color == index ? Icons.check_rounded : Icons.circle,
                        color: color == index ? null : swatch,
                      ),
                      tooltip: '${context.t('カラー', 'Color')} ${index + 1}',
                      onPressed: _busy
                          ? null
                          : () => setState(() => color = index),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: Text(context.t('キャンセル', 'Cancel')),
      ),
      FilledButton(
        onPressed: _busy ? null : _save,
        child: Text(context.t('保存', 'Save')),
      ),
    ],
  );
}
