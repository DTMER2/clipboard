# MacClipboard

macOS 14 以降向けのクリップボード履歴アプリのスキャフォールドです。以下を含みます。
- メニューバーアプリ UI
- クリップボード取得（テキスト / 画像 / ファイル）
- SwiftData 永続化
- Widget スナップショット + AppIntent アクション
- XPC コピー用ヘルパーエンドポイント
- グローバルショートカット管理（Carbon）

## 実装済み機能

- `NSPasteboard.changeCount` によるクリップボードポーリング（300 / 500 / 1000ms、既定 500ms）
- 保存ポリシー:
  - ピン留めされていない項目は最大 100 件
  - 連続重複はコンテンツハッシュでマージ
  - バイナリ項目は 1 件あたり最大 100MB
- コンテンツ種別:
  - テキスト（UTF-8）
  - 画像（共有コンテナ内ファイル + ブックマークとして保存）
  - ファイル（security-scoped bookmark 参照）
- プライバシー:
  - ローカル保存のみ
  - 除外するアプリの Bundle ID を設定で変更可能
- UI:
  - 検索 / ピン留め / コピー / 削除に対応したメニューバー一覧
  - キーボード操作対応のクイックパネル（`↑/↓/Enter/Esc`）
  - グローバルショートカット対応（ユーザー設定）
  - 選択テキストを Google Chrome で Google 検索するショートカット（既定 `Ctrl+Opt+S`）
  - 起動時 / 設定画面から開ける全機能チュートリアル
- Local LLM:
  - 選択テキストをローカル LLM で翻訳するショートカット（既定 `Ctrl+Opt+G`）
  - OpenAI 互換のローカルエンドポイントを自動検出
  - モデルフォルダを security-scoped bookmark で保存
  - 設定画面でユーザーが指定したモデルフォルダは、暗黙検出される共通 localhost エンドポイントより優先して on-demand 起動に使う
  - 配布ビルドでは `LocalLLMRuntime` に同梱した `mlx-lm` runtime を使って、ユーザーはモデルフォルダを選ぶだけで翻訳できる
  - 設定画面から既定モデル `mlx-community/translategemma-12b-it-4bit` を指定ディレクトリへダウンロード可能
  - App Store スクリーンショット用のデモパス: `/Users/demo/Models/translategemma-12b-it-4bit`
- Widget:
  - 共有スナップショット上位 5 件を読み取り
  - `WidgetCopyIntent` を実行
- XPC:
  - `copyItem` / `copyRaw` を提供する `CopyServiceXPCProtocol`

## プロジェクト構成

- `Package.swift`
- `MacClipboard.xcodeproj` 生成済み Xcode プロジェクト（app / widget / xpc を接続済み）
- `Sources/ClipboardCore` コアモデル / サービス / リポジトリ / XPC 契約
- `Sources/MacClipboardApp` メニューバーアプリ本体
- `Sources/ClipboardWidgetExtension` Widget + App Intent
- `Sources/ClipboardCopyHelper` XPC ヘルパーホスト
- `Tests/ClipboardCoreTests` ポリシー / ハッシュのテスト
- `scripts/generate_xcodeproj.rb` プロジェクト生成スクリプト
- `XcodeSupport/*` ターゲット用 plist / entitlements

## ビルドとテスト

```bash
swift test --cache-path .swiftpm/cache --config-path .swiftpm/config --security-path .swiftpm/security --scratch-path .build
```

## Xcode プロジェクト再生成

```bash
ruby scripts/generate_xcodeproj.rb
```

## Xcode ビルド確認（CLI）

```bash
xcodebuild -project MacClipboard.xcodeproj -scheme MacClipboard -configuration Debug -derivedDataPath .deriveddata CODE_SIGNING_ALLOWED=NO build
```

## Local LLM runtime 同梱

配布版ではアプリ内の `Contents/Frameworks/LocalLLMRuntime/bin/python3` を優先して使う。ユーザーは設定画面の `Choose...` でモデルフォルダを選ぶだけでよい。

配布アーカイブ前に runtime を作る。

```bash
scripts/build-local-llm-runtime
```

作成先は既定で repo 直下の `LocalLLMRuntime/`。このフォルダは git 管理外で、Xcode の `Copy Local LLM Runtime` build phase が app bundle の `Contents/Frameworks/LocalLLMRuntime` にコピーする。Release build では `LocalLLMRuntime/bin/python3` と `.macclipboard-runtime-ready` がない場合に失敗する。

`mlx` wheel の対応範囲に合わせるため、runtime 作成には arm64 Python 3.10-3.13 を使う。必要なら `PYTHON=/opt/homebrew/opt/python@3.12/bin/python3.12 scripts/build-local-llm-runtime` のように明示する。

## App Store 配布メモ

- App のカテゴリは `public.app-category.productivity`。
- Release entitlements は sandbox / app group / user-selected read-write / app-scope bookmarks / local networking のみを使い、個人環境の absolute-path temporary exception は含めない。
- Local LLM の既定モデルパスはデモ用表示にしている。実利用では設定画面の `Choose...` からユーザーがモデルフォルダを選択する。手入力した path も保存されるが、sandbox 配布では security-scoped bookmark を作るために `Choose...` を使う。
- Local LLM の自動起動 supervisor は、App Bundle 内の `local-llm-supervisor` と `LocalLLMRuntime` を使う。開発時だけ `MACCLIPBOARD_LLM_SUPERVISOR` / `MACCLIPBOARD_LLM_PYTHON` で上書き可能。
- App Store Connect に出す前に Bundle ID / App Group / Team ID / Copyright / Privacy Nutrition Label を実値に更新する。

## 開発中のアプリ起動

アクセシビリティ許可を維持したまま開発版を起動する場合は、Archive/export ではなく固定パスの Debug app を使う。

```bash
scripts/run-dev-app
```

このスクリプトは Debug build を署名し、repo内の固定パス `.dev-app/MacClipboard.app` に同期して起動する。初回だけその app にアクセシビリティ許可を付与すれば、以後は同じパスを上書きして使える。

別の固定場所に置きたい場合は `MACCLIPBOARD_DEV_INSTALL_ROOT=~/Applications/MacClipboardDev scripts/run-dev-app` のように指定する。

## Xcode で実行

1. `MacClipboard.xcodeproj` を開く
2. `MacClipboard` スキームを選択する
3. 必要に応じてターゲット設定で署名チームを設定する
4. 実行（`⌘R`）

## 補足

- デフォルトの App Group ID は `group.com.example.macclipboard`
- 環境変数 `MAC_CLIPBOARD_APP_GROUP` で Group ID を上書き可能
- 現在の Bundle ID:
  - App: `com.example.macclipboard`
  - Widget: `com.example.macclipboard.widget`
  - XPC: `com.example.macclipboard.copyhelper`
- 実機向けの署名 / Provisioning で使う場合は、Bundle ID と App Group をチーム管理の識別子に変更してください
