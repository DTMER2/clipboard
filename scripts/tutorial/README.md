# チュートリアル操作動画

`TutorialRecorder.swift`は本番のQuickPanelView、QuickPanelViewModel、NotchAirDropDropViewをサンプルのリポジトリ／コピーサービスで動かします。履歴検索、矢印選択、コピー、ピン留め、上端ホバーとファイル棚への追加を各6秒で収録します。

ScreenCaptureKitの対象は、この収録用プロセスが作ったウィンドウIDだけです。ユーザーの履歴・クリップボード・他アプリの画面は取得しません。コピーは収録用サービスに置き換えています。ピン留めと棚への追加は本番の処理を直接呼び出しており、コンテキストメニューや外部アプリからのドラッグ、AirDrop送信そのものは収録していません。

Debugビルド後、画面収録が許可されている開発環境で実行：

```sh
bash scripts/record-tutorials -AppleLanguages '(en)'
bash scripts/record-tutorials --ja -AppleLanguages '(ja)'
```

ffmpegが必要です。出力先は`XcodeSupport/App/TutorialVideos/`、中間動画は`work/tutorial-recording/`。以前の中間動画は上書きせず別名で保管します。

`--review --ja -AppleLanguages '(ja)'`でサンプルアプリのチュートリアルを5分間表示し、読込と再生を検証します。`scripts/check-panel-preview`はフォルダ判定とopacityフェードの競合を検証します。
