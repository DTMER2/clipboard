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
- Widget:
  - 共有スナップショット上位 5 件を読み取り
  - `WidgetCopyIntent` を実行
- XPC:
  - `copyItem` / `copyRaw` を提供する `CopyServiceXPCProtocol`

## プロジェクト構成

- `Package.swift`
- `MacClipboard.xcodeproj` 生成済み Xcode プロジェクト（app / widget / xpc を接続済み）
- `Sources/ClipboardCore` コアモデル / サービス / リポジトリ / XPC 契約
- `Sources/MacClipboardApp` メニューバーアプリ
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
xcodebuild -project MacClipboard.xcodeproj -scheme MacClipboardApp -configuration Debug -derivedDataPath .deriveddata CODE_SIGNING_ALLOWED=NO build
```

## Xcode で実行

1. `MacClipboard.xcodeproj` を開く
2. `MacClipboardApp` スキームを選択する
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
