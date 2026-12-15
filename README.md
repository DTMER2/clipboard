# Clipboard
https://github.com/user-attachments/assets/57952332-eb9a-4388-bec7-c2762e827eec

Clipboard is a clipboard history, file shelf and AirDrop utility for macOS 14 or later. Released under the MIT License.

macOS 14 以降向けのクリップボード履歴アプリのスキャフォールドです。以下を含みます。
- macOS の外観に追従するクイックパネル UI（メニューバーアイコンなし）
- クリップボード取得（テキスト / 画像 / ファイル）
- SwiftData 永続化
- Widget スナップショット + AppIntent アクション
- XPC コピー用ヘルパーエンドポイント
- グローバルショートカット管理（Carbon）

## ノッチと画面上端のファイル棚

- ノッチあり：カメラの切り欠きの外周にホバー進行を表示。
- ノッチなし（外部ディスプレイを含む）：画面上端の中央に、展開時のパネル幅と同じ340ptの水平線を表示。上端6ptの範囲にホバーすると展開。待機時間は初期値1秒、設定で0.25〜3秒に変更可能。
- どちらも展開後は同じAirDrop領域とファイル棚を利用可能。
- 回帰確認：`bash scripts/check-notch-shelf`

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
  - 設定の「一般」で表示言語を「システムに合わせる / 日本語 / English」から選択。UI・ノッチのメニュー・チュートリアルの説明に即時反映し、次回起動時も保持
  - アクセントカラーはApple標準の青が初期値。カラーパネルで変更し、「デフォルトに戻す」で初期色へ戻せる
  - アプリのパネル・Liquid Glass・メニューは常にダーク外観。macOSのライト／ダーク設定に左右されない
  - ノッチの発光色はアクセントカラーとは別に変更可能。初期値は白で、「ノッチ → 発光色」から選択する
  - 検索 / コピーと、右クリックによるピン留め / 削除に対応した一覧
  - 一覧の上に独立した検索欄と丸い設定ボタンを表示（`⌘,` でも設定を表示）
  - 設定は同じパネル内で表示し、戻るボタンまたは `Esc` で検索内容を保ったまま履歴に戻る
  - 設定を General / Shortcuts / Translation / Privacy に分類。カテゴリーを切り替えて操作し、翻訳はローカルモデルとクラウドを分けて設定
  - 設定・履歴パネルの内側の余白は上下左右20pt。履歴削除の確認も同じガラスパネル内に表示
  - ライト / ダークの外観に追従し、macOS 26以降では Liquid Glass を使用
  - 出現時は0.12秒のフェードと1.2倍からのスプリング縮小を組み合わせた表示。消滅時は0.14秒で1倍から0.5倍へ縮小し、同じ進行度で不透明度が1から0へ変化（視差効果を減らす設定ではフェードのみ）
  - アプリの起動 / 再オープン、またはグローバルショートカットでパネルを表示
  - キーボード操作対応のクイックパネル（`↑/↓/Enter/Esc`）
  - グローバルショートカット対応（ユーザー設定）
  - 選択テキストを Google Chrome で Google 検索するショートカット（既定 `Ctrl+Opt+S`）
  - 初回起動時に3ステップのクイックスタートを表示。設定の「使い方ガイド → 開く」（Welcome guide → Open）で再度開くと最初のページに戻る
  - 「クリップボード」「一時保管の棚」「AirDrop」を、日本語／英語の説明と共通の実操作動画（panel、shelf-edited、airdrop-edited）で紹介。各動画はループ再生し、左右キーで移動、動画は停止・再開可能。視差効果を減らす設定では自動再生しない
  - 動画下の帯は表示せず、動画をクリックすると停止・再開。左右の丸い矢印でスライドとフェードを伴ってページ移動し、ページドットは常に中央に表示。チュートリアルを閉じると動画プレーヤーを解放。動画は提供された編集済み素材を使用
  - 画像・ファイルのプレビューはホバーと矢印キー選択に追従。表示／非表示は0.10秒のopacityフェードのみで、フォルダは対象外
- Local LLM:
  - 選択テキストをローカル LLM で翻訳するショートカット（既定 `Ctrl+Opt+G`）
  - OpenAI 互換のローカルエンドポイントを自動検出
  - モデルフォルダを security-scoped bookmark で保存
- Widget:
  - 共有スナップショット上位 5 件を読み取り
  - `WidgetCopyIntent` を実行
- XPC:
  - `copyItem` / `copyRaw` を提供する `CopyServiceXPCProtocol`

## プロジェクト構成

- `Package.swift`
- `MacClipboard.xcodeproj` 生成済み Xcode プロジェクト（app / widget / xpc を接続済み）
- `Sources/ClipboardCore` コアモデル / サービス / リポジトリ / XPC 契約
- `Sources/MacClipboardApp` アプリ本体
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

## App Store 配布メモ

- App のカテゴリは `public.app-category.productivity`。
- Release entitlements は sandbox / app group / user-selected read-only / app-scope bookmarks / local networking のみを使い、個人環境の absolute-path temporary exception は含めない。
- Local LLM の既定モデルパスはデモ用表示にしている。実利用では設定画面の `Choose...` からユーザーがモデルフォルダを選択する。
- Local LLM の自動起動 supervisor は、App Bundle 内の `local-llm-supervisor` または `MACCLIPBOARD_LLM_SUPERVISOR` 環境変数で指定されたスクリプトを使う。配布版で自動起動を有効にする場合は、必要なスクリプトとランタイムの同梱方法を別途確定する。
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
- 開発チーム署名のないローカルビルドでは `~/Library/Application Support/MacClipboard` に保存。App Group の共有ストレージと Widget 連携には適切なチーム署名が必要
- 環境変数 `MAC_CLIPBOARD_APP_GROUP` で Group ID を上書き可能
- 現在の Bundle ID:
  - App: `com.example.macclipboard`
  - Widget: `com.example.macclipboard.widget`
  - XPC: `com.example.macclipboard.copyhelper`
- 実機向けの署名 / Provisioning で使う場合は、Bundle ID と App Group をチーム管理の識別子に変更してください

## 配布について

- **公式の配布物**は、CoreMedica が Mac App Store で配布する「Clipboard」のみです。サポートとプライバシーポリシーは [サポート](https://clipboard.coremedica.jp/support/) / [プライバシーポリシー](https://clipboard.coremedica.jp/privacy/) を参照してください。
- **ソースからのビルド**は自由ですが、無保証・自己責任です（ライセンスの免責のとおり）。個別のサポートは行いません。署名チーム・Bundle ID・App Group は各自のものに置き換えてください。ローカルビルドには、App Store 版にない機能（Accessibility を使う翻訳など）が含まれます。
- **名称・ロゴ・素材**: MIT License の対象は**ソースコード**です。「Clipboard」の名称、アプリアイコンとロゴ（`icon.icon/`、`XcodeSupport/App/Assets.xcassets/` のアイコン）、スクリーンショット、チュートリアル動画、`website/` の素材は対象外で、権利は CoreMedica が留保します。
- **フォーク・再配布**する場合は、公式版と区別できる別の名称・アイコン・Bundle ID を使い、公式版またはその提供元であるかのような表示をしないでください。MIT License の著作権表示とライセンス文は残してください。
- **コントリビューション**は MIT License で提供されたものとみなし、App Store 版を含む公式版に取り込まれることがあります。
- **ローカル LLM のモデル**はこのリポジトリに含まれません。利用するモデルのライセンスは各提供元の条件に従ってください。

## ライセンス

[MIT License](LICENSE)。同梱するサードパーティ製品のライセンスは `XcodeSupport/AppStore/ThirdPartyNotices.txt` を参照。