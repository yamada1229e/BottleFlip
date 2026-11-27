# BottleFlip

ボトルフリップの練習を記録し、判定やユーザー別の成績を振り返る Flutter アプリです。現行版は **v0.1.1** です。記録と設定は端末に保存されます。

## できること

- デモの自動計測・オフライン計測で記録し、通常成功・キャップ成功・失敗・フリップなしを判定します。オフライン計測は接続後に同期します。
- 履歴から元の判定を保持したまま結果を修正し、ユーザー別の統計・連続成功・実績に反映できます。
- 判定の「？」から結果を確認できます。明示的に選んだ場合は、加速度や角速度を含む判定ログを JSON に書き出せます。書き出したファイルの共有は利用者が行います。
- 設定から既存の v1 JSON 形式でバックアップ・復元できます。大きなファイルは小分けに解析します。復元前のデータは1世代を保持し、設定から取り消せます。全データ削除はその世代も消去します。

現在の計測と接続はデモセンサー用です。実機 BLE と開発者へのログ送信は未実装です。Chrome での IndexedDB 移行は検証済みです。Android と iOS のファイル選択・保存は実装済みで、実機確認はこれからです。

## Chrome で起動

Flutter 3.50.1 / Dart 3.14、Python 3.11 以降、Chrome を使います。

```powershell
flutter pub get
flutter build web --no-web-resources-cdn --web-content-hash
python tool/prepare_web_release.py
python -m http.server 8642 --bind 127.0.0.1 --directory build/web
```

Chrome で `http://127.0.0.1:8642` を開きます。初回起動時に Service Worker がマニフェストと各ファイルの SHA-256 を検証して保存します。キャッシュが準備されると、同じオリジンをオフラインで開けます。配信時は、マニフェストを含めた `build/web` 一式を HTTPS で配信します。

Web 版を更新すると既存の記録と復元前コピーを保持したまま IndexedDB が移行され、旧版からの書き込みが止まります。「古いBottleFlipのタブを閉じてから再試行してください」と表示された場合は、該当タブを閉じて再試行してください。

## バックアップ

設定の「JSONバックアップを保存」「JSONバックアップから復元」を使います。32 MiB を超えるファイルやサイズ不明のファイルは、読み込み前に確認します。従来の累積件数上限を超えるデータも復元できます。復元には、記録を保持できるメモリと、復元前のコピーも保存できる空き容量が必要です。Android と iOS では旧版でコピーした JSON も読み込めます。

Web の永続保存はブラウザーが可否を決めます。サイトデータを消去すると IndexedDB と復元前コピーも失われるため、JSON はサイトの外に保管してください。バックアップと判定ログには利用者のデータが含まれるため、Git に追加しないでください。

## 開発とテスト

```powershell
flutter analyze
flutter test --no-pub
node --test test/web_cache_test.cjs
python tool/verify_gradle_wrapper.py
```

Chrome で移行・旧版接続拒否・復元取り消しを確認する場合は、解決済みの Flutter 依存関係を使い、引数に Dart SDK の実行ファイルを指定します。

```powershell
node test/indexeddb_chrome_test.cjs "<Dart SDK の実行ファイル>"
```

Android の Gradle Wrapper は 9.9.2 を使用します。上記の検証ツールで起動ファイルと設定を照合できます。正式配布前に Kotlin との組み合わせとリリース署名の確認が必要です。

任意で `git config --local core.hooksPath .githooks` を設定すると、コミット前にステージ済みファイルの名前と代表的な秘密情報の形式を検査します。

変更内容は [CHANGELOG.md](CHANGELOG.md) に記載しています。
