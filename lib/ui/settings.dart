import 'package:material_ui/material_ui.dart';

import '../domain/backup_limits.dart';
import '../domain/models.dart';
import '../services/app_features.dart' as features;
import '../services/backups.dart';
import '../services/controller.dart';
import '../services/platform.dart' as platform;
import 'backup_dialog.dart';
import 'design.dart';
import 'bottles.dart';
import 'competition_pages.dart';
import 'goals_page.dart';
import 'planner.dart';
import 'pwa_controls.dart';
import 'videos.dart';
import 'device.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage(this.controller, {super.key});
  final FlipController controller;

  Future<void> _restore(BuildContext context, {bool clipboard = false}) async {
    final FlipData data;
    try {
      final imported = await readBackup(
        clipboard: clipboard,
        confirmLargeFile: (bytes) => confirmLargeBackup(context, bytes),
      );
      if (imported == null || !context.mounted) return;
      data = imported;
    } catch (error) {
      if (context.mounted) {
        message(
          context,
          error is BackupLimitException
              ? context.t(
                  'バックアップが容量・件数・階層のいずれかの上限を超えています。',
                  'The backup exceeds the size, entry count or nesting limits.',
                )
              : context.t(
                  '対応するBottleFlipのJSONバックアップを選んでください。',
                  'Choose a supported BottleFlip JSON backup.',
                ),
        );
      }
      return;
    }
    final accepted = await confirm(
      context,
      context.t('バックアップを復元', 'Restore backup'),
      context.t(
        '記録 ${data.records.length + data.pending.length} 件、ユーザー ${data.players.length} 人を復元します。現在のデータは1世代だけ保管します。',
        'Restore ${data.records.length + data.pending.length} records and ${data.players.length} players. One copy of the current data is retained.',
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
                controller.status.connected
                    ? context.t('接続中', 'Connected')
                    : context.t('未接続', 'Disconnected'),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => openDevice(context, controller),
            ),
            ListTile(
              leading: const Icon(Icons.water_drop_outlined),
              title: Text(context.t('ボトル管理', 'Bottle profiles')),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => BottlesPage(controller),
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.ondemand_video),
              title: Text(context.t('動画ライブラリ', 'Video library')),
              onTap: !controller.videos.supported
                  ? null
                  : () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => VideosPage(controller),
                      ),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        _SettingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.history),
              title: Text(context.t('セッション履歴', 'Session history')),
              onTap: () => openTraining(context, controller),
            ),
            ListTile(
              leading: const Icon(Icons.track_changes),
              title: Text(context.t('目標', 'Goals')),
              onTap: () => openGoals(context, controller),
            ),
            ListTile(
              leading: const Icon(Icons.event_outlined),
              title: Text(context.t('練習予定', 'Practice calendar')),
              onTap: () => openPlanner(context, controller),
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
              key: const PageStorageKey('notices'),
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
            ExpansionTile(
              key: const PageStorageKey('sounds'),
              leading: const Icon(Icons.volume_up_outlined),
              title: Text(context.t('効果音', 'Sound effects')),
              children: [
                for (final sound in AppSound.values)
                  SwitchListTile(
                    title: Text(
                      sound == AppSound.achievement
                          ? context.t('実績解除', 'Badge unlocked')
                          : context.t('対戦勝利', 'Match victory'),
                    ),
                    value: settings.sounds.contains(sound),
                    onChanged: (selected) async {
                      final changed = {...settings.sounds};
                      selected ? changed.add(sound) : changed.remove(sound);
                      final ok = await perform(
                        context,
                        () => controller.setPreferences(
                          (p) => p.copyWith(sounds: changed),
                        ),
                      );
                      if (ok) features.enableSound(changed.isNotEmpty);
                    },
                  ),
              ],
            ),
          ],
        ),
        const PwaControls(),
        const SizedBox(height: 22),
        SectionHeading(context.t('データ管理', 'Data management')),
        _SettingsGroup(
          children: [
            ListTile(
              leading: const Icon(Icons.download_rounded),
              title: Text(context.t('JSONバックアップを保存', 'Save JSON backup')),
              subtitle: Text(
                context.t(
                  '形式 v${controller.data.archiveVersion} · 動画は対象外',
                  'Format v${controller.data.archiveVersion} · Videos excluded',
                ),
              ),
              onTap: () async {
                var result = BackupSaveResult.cancelled;
                await perform(context, () async {
                  result = await writeBackup(
                    controller.data,
                    'bottleflip-backup-${controller.now.toIso8601String().split('T').first}.json',
                  );
                });
                if (!context.mounted || result == BackupSaveResult.cancelled) {
                  return;
                }
                message(
                  context,
                  result == BackupSaveResult.saved
                      ? context.t('バックアップを保存しました', 'Backup saved')
                      : context.t(
                          'ダウンロードを開始しました。保存先にファイルがあることを確認してください。',
                          'Download started. Check that the file was saved.',
                        ),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.upload_rounded),
              title: Text(
                context.t('JSONバックアップから復元', 'Restore from JSON backup'),
              ),
              onTap: () => _restore(context),
            ),
            if (platform.supportsBackupClipboard)
              ListTile(
                leading: const Icon(Icons.paste_rounded),
                title: Text(
                  context.t('コピーしたJSONから復元', 'Restore from clipboard'),
                ),
                onTap: () => _restore(context, clipboard: true),
              ),
            if (controller.canUndoRestore)
              ListTile(
                leading: const Icon(Icons.undo_rounded),
                title: Text(context.t('前回の復元を取り消す', 'Undo last restore')),
                onTap: () async {
                  final accepted = await confirm(
                    context,
                    context.t('前回の復元を取り消す', 'Undo last restore'),
                    context.t(
                      '復元前のデータに戻します。復元後に追加・編集した内容は失われます。',
                      'Return to the data before the last restore. Changes made since then will be lost.',
                    ),
                  );
                  if (accepted && context.mounted) {
                    await perform(context, controller.undoRestore);
                  }
                },
              ),
            if (platform.supportsPersistentStorage) const _BrowserStorageTile(),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded),
              textColor: Theme.of(context).colorScheme.error,
              iconColor: Theme.of(context).colorScheme.error,
              title: Text(
                context.t('全計測データを削除', 'Delete all measurement data'),
              ),
              onTap: () async {
                final accepted = await confirm(
                  context,
                  context.t('全計測データを削除', 'Delete all measurement data'),
                  context.t(
                    '記録、同期待ちデータ、ユーザー、設定、ボトル、復元前データを削除します。動画はライブラリから個別に削除できます。',
                    'Remove records, pending data, players, settings, bottles and the rollback copy. Videos can be deleted from the library.',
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
              title: const Text('BottleFlip 0.2.0'),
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

class _BrowserStorageTile extends StatefulWidget {
  const _BrowserStorageTile();

  @override
  State<_BrowserStorageTile> createState() => _BrowserStorageTileState();
}

class _BrowserStorageTileState extends State<_BrowserStorageTile> {
  late Future<bool?> _status = platform.persistentStorage();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool?>(
    future: _status,
    builder: (context, snapshot) {
      final state = snapshot.data;
      final pending = snapshot.connectionState != ConnectionState.done;
      return ListTile(
        leading: Icon(
          state == true ? Icons.verified_user_outlined : Icons.storage_outlined,
        ),
        title: Text(context.t('ブラウザーの保存領域', 'Browser storage')),
        subtitle: Text(
          state == true
              ? context.t(
                  '永続保存が有効です。サイトデータを消去する前にバックアップしてください。',
                  'Persistent storage is enabled. Export a backup before clearing site data.',
                )
              : context.t(
                  'ブラウザーが保存データを消去することがあります。JSONの保管をおすすめします。',
                  'The browser may clear local data. Keep a copy of your JSON backup.',
                ),
        ),
        trailing: state == false
            ? TextButton(
                onPressed: pending
                    ? null
                    : () => setState(
                        () =>
                            _status = platform.persistentStorage(request: true),
                      ),
                child: Text(context.t('永続保存を許可', 'Keep data')),
              )
            : null,
      );
    },
  );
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
                            '${player.name} の記録は未割り当てになります。対戦成績は匿名化し、個人目標・予定は削除します。保存済みの外部バックアップと動画ファイルは別途管理してください。',
                            'Flips become unassigned. Match scores are anonymized and personal goals and schedules are removed. Manage previously exported backups and videos separately.',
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
