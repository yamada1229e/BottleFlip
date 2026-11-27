import 'package:material_ui/material_ui.dart';

import '../services/capture_ports.dart';
import 'design.dart';

String captureMessage(BuildContext context, CaptureIssue issue) =>
    switch (issue) {
      CaptureIssue.unavailable => context.t(
        'この環境では利用できません',
        'Unavailable on this platform',
      ),
      CaptureIssue.secureContext => context.t(
        'HTTPS または localhost が必要です',
        'Use HTTPS or localhost',
      ),
      CaptureIssue.permission => context.t(
        '権限が許可されていません',
        'Permission was not granted',
      ),
      CaptureIssue.noCamera => context.t('カメラが見つかりません', 'No camera was found'),
      CaptureIssue.busy => context.t('機器が使用中です', 'The device is busy'),
      CaptureIssue.constraints => context.t(
        '指定の撮影条件に対応していません',
        'Unsupported capture settings',
      ),
      CaptureIssue.disconnected => context.t(
        '計測元が切断されました',
        'A capture source disconnected',
      ),
      CaptureIssue.profileMissing => context.t(
        'モデルまたはセンサープロファイルが未登録です',
        'Required model or sensor profile is not configured',
      ),
      CaptureIssue.invalidData => context.t(
        '有効な計測データを取得できませんでした',
        'Could not obtain valid measurements',
      ),
      CaptureIssue.storage => context.t(
        '保存領域を確認してください',
        'Check available storage',
      ),
      CaptureIssue.limit => context.t(
        '録画上限に達したため停止しました',
        'Recording stopped at the capture limit',
      ),
    };
