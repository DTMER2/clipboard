# MacClipboard 公開サイト

日本語・英語の静的サイト。最新ビルドのIcon Composerアイコンと同梱チュートリアル動画3本を使用する。アプリ本体、リポジトリ、ビルドログを公開ディレクトリへ含めない。

```sh
python3 -B website/build.py
wrangler pages deploy outputs/website --project-name macclipboard --branch main
```

アイコン・動画の更新時は、先に `bash website/prepare-media.sh /path/to/MacClipboard.app` を実行する。macOSのsipsとffmpegが必要。`website/assets/` は再生成できる公開用メディア。1080p H.264、無音、faststartで動画を圧縮し、動画内のフレームをポスターに使用する。現在の3本は合計約4.3MB。元動画は変更しない。

動画はミュートで自動再生・ループする。再生バーや一時停止ボタンは表示しない。「動きを減らす」設定では自動再生を止める。ブラウザが自動再生を制限した場合はポスターを表示する。CSPの `script-src 'self'` と `media-src 'self'` が必要。外部ライブラリやフォントへの依存はない。

Wrangler 4.92.0で公開確認済み。本番URLは `https://macclipboard.coremedica.jp/`。2026-10-07、ユーザーがCNAMEを追加し、Pagesのドメイン・所有確認・接続確認はすべてactive。HTTPからHTTPSへの301転送も確認済み。旧URL `https://macclipboard.pages.dev/` も利用可能。

確認時はローカルDNSに未反映だったため、Pagesの取得済みIPへホストを解決して、証明書検証を有効にしたブラウザで独自ドメインの6ページ、動画3本の自動再生、言語切替を確認した。通常のDNS経由の表示はキャッシュ更新後に確認する。

公開中のポリシーは草案。問い合わせ窓口、権利者、Store版の検索・翻訳機能が確定したら `build.py` の日本語・英語を同時に更新する。App Store Connectへ草案のまま提出しない。

掲載予定価格は日本基準¥500、全対応国・地域。実際のApp Store Connectの価格・配信設定は別途必要。

英語版はAppleの米国自動設定価格に合わせる。`pricing.json` の `app_store_automatic_usd` にApp Store Connectで確認したUSD額を数値で入れ、`verified_at` に確認日を記録する。現在は参照権限がなく未確認のためnull。未確認の間は英語版の価格欄を出さず、円額や推定のドル額を表示しない。値が入れば導入部・下部とも `$0.00` 形式で生成する。

公開後は6ページのHTTP応答、言語切替、ナビゲーション、375px/1280pxの表示、HTMLのcanonical/description/OGと本文の一致を確認する。
