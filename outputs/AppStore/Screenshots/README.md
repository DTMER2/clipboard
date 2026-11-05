# App Storeスクリーンショット

2026年10月7日に本番の `QuickPanelView.swift`、`SettingsView.swift`、`QuickPanelViewModel.swift` を撮影用アプリへ直接コンパイルし、サンプル履歴で撮影しました。

| ロケール | ファイル | 内容 |
|---|---|---|
| ja | `ja/01-history.png` | 日本語の履歴一覧、選択、ピン留め表示 |
| ja | `ja/02-search.png` | 「プロジェクト」の検索結果 |
| en-US | `en-US/01-history.png` | 英語の履歴一覧、選択、ピン留め表示 |
| en-US | `en-US/02-search.png` | 「project」の検索結果 |

全4枚は2880 × 1800ピクセル、透過なしのsRGB PNGです。実際のSwiftUIビューを1.5倍で表示し、1440 × 900ポイントの撮影専用ウィンドウを2倍解像度で取得しています。宣伝文句や架空の操作UIは追加していません。

ScreenCaptureKitで取得する対象は、撮影プロセスのIDとウィンドウIDが一致する自分のウィンドウのみです。履歴はコード中の固定文面で、コピーサービスは何も書き込まない専用品です。ユーザーの履歴・クリップボード・他アプリの画像は取得していません。

再実行はリポジトリ直下で `bash work/store-screenshots/capture.sh`。DebugのClipboardCoreライブラリと候補アーカイブのローカライズ済みリソースが必要です。撮影時点の画面収録権限が利用可能である必要がありますが、スクリプトは権限要求や設定変更を行いません。

初回撮影は4枚とも成功し、すべて目視で文字、選択、ピン、検索結果、端の欠けを確認しました。`sips`で寸法と透過なしを確認済みです。その後の再撮影ではScreenCaptureKitの `-3811: Failed to start stream due to audio/video capture failure` が発生したため、成功済み画像を使用しています。不要なアルファチャンネルの除去だけを `work/store-screenshots/OpaquePNG.swift` で行いました。原因は未確定です。

これは実ビューの表示と検索結果を示す資料です。App Store署名版のサンドボックス内での履歴収集、実クリップボードへのコピー、ウィジェット連携、配布ビルドの動作を検証する証拠ではありません。
