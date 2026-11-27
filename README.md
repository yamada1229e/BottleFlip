# BottleFlip

ボトルフリップの練習、対戦、動画を端末内で管理する Flutter アプリです。安定版は **v0.1.1** です。この開発ブランチは **v0.2.0 PIECE 2** で、Chrome を優先しています。

## 計測と録画

ホームの「計測と録画」で機器とセッションを選びます。初期値の「自動選択」は、カメラだけで計測でき、校正済みの対応 BLE 機器を追加すると判定の区切りでハイブリッドへ切り替わります。認識には端末内のモデルを使用します。カメラを横から固定して、着地面と直立したボトルの両方が見えるようにしてください。

カメラは FHD 60fps を要求し、成立しなければ FHD 30fps を次に確認します。設定と実際の解像度・FPS は別々に表示します。録画を明示的に開始すると動画が保存できます。初期状態のマイクはオフです。動画ライブラリから再生・個別ダウンロード・成功場面の別ファイル化ができます。

実写でもボトルの検出を確認しています。実写動画から着地結果を確定する精度は、正式リリース前の確認事項です。BLE の使用には実際の機種別プロファイルが必要です。 [開発記録と実機確認手順](docs/v0.2.0-piece2.md)

## 練習と対戦

- セッション7種類と、2〜8人のローカル対戦を用意しました。登録ユーザーとゲストが同じ端末で遊べます。
- 計測の結果は履歴・統計・実績へ反映されます。履歴の「？」から元の判定を保持したまま修正できます。判定ログは明示操作で端末に書き出せます。
- ボトル情報は JAN/EAN の読み取りまたは手入力で登録でき、端末の写真を商品画像に使えます。水量は任意です。
- ホームは利用者ごとに並べ替え・表示設定ができます。ランキング、練習の予定、目標、期間比較、50種類の実績を利用できます。予定のリマインダーはアプリを開いている間に通知します。

## Chrome で起動

インストール済みの Flutter SDK、Python 3.11 以降、Node.js、Chrome を使います。既存の依存関係が解決済みの場合は次のコマンドでビルドできます。

```powershell
flutter build web --no-pub --no-web-resources-cdn --web-content-hash
python -B tool/prepare_web_release.py
python -B tool/verify_vision_assets.py build/web
python -m http.server 8642 --bind 127.0.0.1 --directory build/web
```

Chrome で `http://127.0.0.1:8642` を開きます。Web 版の設定でオフライン準備状況とインストール案内を確認できます。更新が準備できた場合は作業を保存し、すべての BottleFlip タブやウィンドウを閉じてから開き直します。配信時はビルド一式を HTTPS で配信します。

## バックアップ

旧版の JSON v1・v2 を読み込めます。セッション・ホーム設定・目標などの新しい項目を含むデータは v3 で出力します。大容量 JSON は小分けに読み込み、直前の保存データを1世代保持して復元を取り消せます。同じアドレスで開くと、旧データを保持して IndexedDB を移行し、古いアプリからの書き込みを拒否します。

**動画ファイルは JSON バックアップの対象外です。** 必要な動画はライブラリから個別に保存してください。サイトデータを消すと、計測記録、復元前のコピー、動画が失われます。バックアップ、録画、利用者の判定ログは Git に追加しないでください。

## 開発とテスト

```powershell
flutter analyze --no-pub
flutter test --no-pub
node --test test/web_cache_test.cjs
node test/indexeddb_chrome_test.cjs "<Dart SDK の実行ファイル>"
node test/pwa_chrome_test.cjs build/web
python -B tool/verify_vision_assets.py
python -B tool/verify_gradle_wrapper.py
```

変更は [CHANGELOG.md](CHANGELOG.md)、検証結果と引き継ぎは [PIECE 2 開発記録](docs/v0.2.0-piece2.md) に記載しています。
