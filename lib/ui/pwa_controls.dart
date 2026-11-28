import 'package:material_ui/material_ui.dart';

import '../services/app_features.dart' as platform;
import 'design.dart';

class PwaControls extends StatelessWidget {
  const PwaControls({super.key});
  @override
  Widget build(BuildContext context) => StreamBuilder<void>(
    stream: platform.pwaChanges(),
    builder: (context, _) {
      final pwa = platform.pwaInfo();
      if (!pwa.supported) return const SizedBox.shrink();
      return Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeading(
              context.t('インストールとオフライン', 'Install and use offline'),
            ),
            Text(
              pwa.offlineReady
                  ? context.t('オフラインで起動できます', 'Ready to start offline')
                  : pwa.offlineIssue
                  ? context.t('オフライン起動は未準備です', 'Offline startup is unavailable')
                  : context.t('オフライン資産の準備中です', 'Preparing offline assets'),
            ),
            if (pwa.offlineIssue)
              Text(
                context.t(
                  'オフライン用の保存を確認できません。空き容量と接続を確認し、再試行してください。',
                  'Offline preparation could not be confirmed. Check storage and your connection, then try again.',
                ),
              ),
            if (pwa.offlineReady && !pwa.extrasReady)
              OutlinedButton.icon(
                onPressed: pwa.preparing
                    ? null
                    : () => perform(context, platform.prepareOffline),
                icon: const Icon(Icons.download_outlined),
                label: Text(
                  pwa.preparing
                      ? context.t('追加資産を保存中…', 'Saving additional assets…')
                      : context.t(
                          'AIと追加フォントをオフライン用に保存',
                          'Save AI and extra fonts for offline use',
                        ),
                ),
              )
            else if (pwa.extrasReady)
              Text(
                context.t(
                  'AIと追加フォントを保存済み',
                  'AI and extra fonts are available offline',
                ),
              ),
            if (pwa.installed)
              Text(context.t('インストール済み', 'Installed'))
            else if (pwa.installable)
              FilledButton.icon(
                onPressed: () => platform.installApp(),
                icon: const Icon(Icons.install_desktop),
                label: Text(
                  context.t('BottleFlipをインストール', 'Install BottleFlip'),
                ),
              )
            else
              Text(
                context.t(
                  'Safari は共有メニューからホーム画面に追加できます。Chrome ではメニューのインストール項目を確認してください。',
                  'In Safari, use Share and Add to Home Screen. In Chrome, check the browser menu for installation.',
                ),
              ),
            if (pwa.updateReady)
              Text(
                context.t(
                  '更新の準備ができました。作業を保存し、BottleFlip のタブとウィンドウをすべて閉じてから開き直してください。',
                  'An update is ready. Save your work, close all BottleFlip tabs and windows, and reopen it.',
                ),
              )
            else
              TextButton.icon(
                onPressed: () => perform(context, platform.checkForUpdate),
                icon: const Icon(Icons.system_update_alt),
                label: Text(context.t('更新を確認', 'Check for update')),
              ),
          ],
        ),
      );
    },
  );
}
