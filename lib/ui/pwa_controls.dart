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
                  : context.t('オフライン資産の準備中です', 'Preparing offline assets'),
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
                  'Chrome のアドレスバーまたはメニューからインストールできます。',
                  'When available, use Chrome’s address bar or menu to install.',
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
