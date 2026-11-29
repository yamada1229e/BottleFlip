# BottleFlip

ボトルフリップの練習、ローカル対戦、動画を端末内で管理する Flutter アプリです。安定版のタグは **v0.1.1** です。この開発ブランチは **v0.2.0 PIECE 3** で、iPhone と Android での利用を想定して画面と起動を調整しています。正式配布には実機確認と実写の判定評価が必要です。 [開発記録](docs/v0.2.0-piece3.md)

## 計測と録画

ホームの「計測と録画」で機器とセッションを選びます。初期値の「自動選択」は、カメラだけでも計測を開始できます。校正済みの対応 BLE 機器も使えるときは、判定の区切りでハイブリッドへ切り替わります。実機 BLE には機種別 GATT プロファイルの実装と検証が必要です。

カメラを横から固定し、机の着地面、ボトル全体、投球から停止までを画角に入れます。AI は計測開始時に起動し、端末内で姿勢と着地を確認します。根拠が不足すると要確認に進み、確定済みの成績から除外します。履歴の「？」から元の判定を保持して修正できます。判定ログの書き出しはユーザー操作で行います。 [AI の検証と撮影手順](docs/v0.2.0-piece3-validation.md#aiの評価と撮影)

カメラは FHD 60fps を優先し、非対応時は FHD 30fps を確認します。アプリの要求値と端末が返した解像度・FPS を別々に表示します。録画は明示操作で開始し、マイクの初期値はオフです。動画は分割して端末に保存します。ライブラリから再生、個別保存、対応ブラウザでの成功場面の切り出しができます。録画上限は1本あたり10分または容量上限です。

## 練習と対戦

- セッション7種類、2〜8人のローカル対戦7種類、50種類の実績に対応します。
- JAN/EAN の読み取りや手入力でボトルを登録し、写真や水量を記録できます。カメラ読み取りはブラウザの対応機能を使います。
- ホームの個人別設定、ランキング、練習予定、目標、期間比較、アクティビティリングを利用できます。予定通知はアプリを開いている間に行います。
- 設定で日本語と英語、ライトとダークを切り替えられます。

## 対応状況

| 環境 | 状況 |
| --- | --- |
| Windows Chrome | リリースビルドを専用プロファイルで検証。録画・計測はブラウザのテスト用カメラを使用 |
| iPhone Safari・Android Chrome、各ホーム画面 PWA | 優先対象。端末上の起動、権限、発熱、バッテリー、実写の判定精度は確認が必要 |
| Windows Edge、macOS Safari、タブレット | 対応候補。ブラウザやOSにより BLE・バーコード・録画・切り出しの利用可否が異なる |
| Android・iOS ネイティブ | 既存のローカル記録基盤を保持。今回のカメラ・PWA 検証の対象は Web |

## Web 版の起動とオフライン

インストール済み Flutter SDK、Python 3.12 以降、Node.js 22 以降、Chrome を使用します。ロック済みの依存関係を取得した環境で次を実行します。

```powershell
flutter build web --no-pub --no-web-resources-cdn --web-content-hash --output build/web-raw
python -B tool/prepare_web_release.py build/web-raw --publish-dir build/web-publish
python -B tool/prepare_web_release.py build/web-publish --check
python -B tool/verify_vision_assets.py build/web-publish
python -m http.server 8642 --bind 127.0.0.1 --directory build/web-publish
```

準備ツールが起動スクリプトの参照先の不一致を報告した場合は、空の出力先を `--output build/web-fresh` で指定して再ビルドします。後続コマンドのパスもその出力先に合わせます。Chrome から `http://127.0.0.1:8642` を開きます。スマートフォンでのカメラやPWAの検証には、端末からアクセスできる HTTPS の検証先を使います。初回はオンラインで開き、設定の「オフライン準備」を確認します。オフラインでAIと追加フォントを使うには、同じ設定で追加資産を準備します。更新の準備ができたら、記録や録画を保存してから BottleFlip のタブやPWAウィンドウをすべて閉じ、開き直します。 [Flutter Web 配信ガイド](https://docs.flutter.dev/deployment/web)

Webの検証配信には専用HTTPSオリジンを使い、`build/web-publish` の内容と対応するHTTPヘッダーを一緒に検証します。ヘッダー定義の `common` を全パス、`documents` と `workers` のCSPを該当ファイルに適用してください。アプリの入り口URLにも `index.html` のCSPを付けます。古いFlutter Service Workerの解除用スクリプトも配布目録に含まれます。 [HTTPヘッダー](tool/web_response_headers.json)

## データとプライバシー

JSON v1・v2・v3 のバックアップを読み込めます。復元では保存直前のデータを1世代保持し、取り消しができます。旧データや動画を引き継ぐには旧版と同じオリジンで開きます。IndexedDB の移行後は古いアプリの書き込みを拒否します。

プレイヤー削除では対戦成績を残して氏名と登録IDを匿名化し、復元前の1世代にも反映します。個人の目標・予定・表示設定を除き、計測は未割り当てになります。過去に端末外へ保存したJSONと動画、共有先のコピーは各保存先で管理してください。

動画ファイルは動画ライブラリから個別に保存します。JSON バックアップには計測記録と設定が含まれます。サイトデータの消去やブラウザの保存領域の整理は、記録と動画の両方に影響します。

AI は同梱資産を使用して推論します。カメラ映像、音声、計測ログの処理は端末内で完結し、バックアップと判定ログは利用者が端末へ書き出します。動画と評価データは `local-evaluation/` などのGit対象外の場所へ保管します。 [検証済みの範囲と監査への引き継ぎ](docs/v0.2.0-piece3-validation.md)

## 開発とテスト

```powershell
flutter analyze --no-pub
flutter test --no-pub
node --test test/web_cache_test.cjs test/vision_worker_test.cjs
node test/indexeddb_chrome_test.cjs "<Dart SDK の実行ファイル>"
node test/pwa_chrome_test.cjs build/web-publish
node tool/check_mobile_layout.cjs build/web-publish
python -B tool/verify_gradle_wrapper.py
python -B tool/verify_vision_assets.py
```

依存と固定配布資産の検査、静的解析、テスト、Webビルドを実行するCI定義を用意しています。自分でコミットする際にも `git -c core.hooksPath=.githooks commit` でステージの検査を使えます。初期コミットの著者・コミッターメールは履歴の共有先から見えるため、ソース共有時はリポジトリの公開範囲とアクセス権を確認してください。 [GitHub Actions 設定](.github/workflows/verify.yml)

Androidの通常のFlutter CLIは、リポジトリのGradle Wrapperを経由して同梱初期化スクリプトを自動適用します。初期化スクリプトはFlutter SDK内のビルドもKotlin 2.4.21に揃えます。Gradle 9.9.2、JDK 17以上、Android API 36を用意し、信頼できるビルドごとにGradleキャッシュを分けます。

```powershell
python -B tool/verify_gradle_wrapper.py
.\android\gradlew.bat --project-dir android --offline :gradle:dependencies --configuration runtimeClasspath
flutter build apk --release
```

IDEなどがWrapperを経由せずGradleを起動する場合は、`--init-script`に`tool/android_kotlin.init.gradle`の絶対パスを渡します。未適用の直接起動はFlutter SDKの依存を解決する前に停止します。IDEの同期と署名済みのリリースビルドは配布前の検収対象です。 [初期化スクリプト](tool/android_kotlin.init.gradle)

MediaPipe Tasks Vision のライセンスと、起動用日本語フォントの再生成に用いた元書体のライセンスを同梱します。 [MediaPipe](web/vision/LICENSE-mediapipe.txt) · [Noto Sans CJK](assets/fonts/OFL-Noto-CJK.txt)

[変更履歴](CHANGELOG.md) · [開発記録](docs/v0.2.0-piece3.md) · [リリースノート案](docs/v0.2.0-release-notes.md)
