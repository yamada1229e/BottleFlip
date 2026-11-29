import 'package:material_ui/material_ui.dart';

import 'design.dart';

Future<bool> confirmLargeBackup(BuildContext context, int? bytes) {
  if (!context.mounted) return Future.value(false);
  final size = bytes == null
      ? null
      : (bytes / (1024 * 1024)).toStringAsFixed(1);
  return confirm(
    context,
    context.t('サイズの大きいバックアップ', 'Large backup'),
    size == null
        ? context.t(
            'ファイルの容量を取得できません。空き容量に余裕がある場合は読み込みを続けてください。',
            'The file size is unknown. Continue if this device has enough free space.',
          )
        : context.t(
            '$size MiB のファイルを読み込みます。端末によっては時間がかかります。',
            'Read a $size MiB file. This can take some time.',
          ),
    action: context.t('読み込む', 'Read backup'),
  );
}
