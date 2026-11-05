def video(name, label, caption):
    return f'''<figure class="demo" id="{name}-demo">
<video muted loop playsinline preload="metadata" width="1920" height="1080" poster="/assets/{name}.jpg" aria-label="{label}" aria-describedby="{name}-caption">
<source src="/assets/{name}.mp4" type="video/mp4"><a href="/assets/{name}.mp4">{label}</a></video>
<p class="video-error" role="status" hidden></p>
<figcaption id="{name}-caption">{caption}</figcaption></figure>'''


def home(lang, price_usd=None):
    ja = lang == 'ja'
    price = '¥500' if ja else (f'${price_usd:.2f}' if price_usd is not None else None)
    price_note = f'<span aria-hidden="true"> · </span>{"予定価格" if ja else "Planned price"} {price}' if price else ''
    price_detail = f'<div><dt>{"予定価格" if ja else "Planned price"}</dt><dd>{price}</dd></div>' if price else ''
    lead = 'コピー履歴と、ファイルの一時保管。' if ja else 'Clipboard history. A temporary file shelf.'
    watch = '操作動画を見る' if ja else 'Watch it in action'
    panel_title = 'クリップボード履歴' if ja else 'Clipboard history'
    shelf_title = 'ファイルの一時保管' if ja else 'Temporary file shelf'
    panel = video('panel', panel_title, '⇧⌘V で履歴パネルを開き、項目を選んでコピー。' if ja else 'Open history with ⇧⌘V, then choose an item to copy.')
    shelf = video('shelf', shelf_title, 'ファイルを画面上端に預け、Finderへドラッグして移動。' if ja else 'Drop files at the top of the screen, then drag them to Finder to move them.')
    airdrop = video('airdrop', 'AirDrop', 'ファイルをノッチへドラッグし、AirDropで共有。' if ja else 'Drag a file to the notch to share it with AirDrop.')
    return f'''<section class="hero" aria-labelledby="product-title">
<img class="app-icon" src="/assets/icon.png" width="112" height="112" alt="">
<h1 id="product-title">MacClipboard</h1><p class="hero-lead">{lead}</p>
<p class="availability">{'App Store公開準備中' if ja else 'Preparing for the App Store'}{price_note}</p>
<a class="watch-link" href="#panel-demo">{watch}<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="m10 8 6 4-6 4Z"/></svg></a>
</section>
<div class="hero-media wrap">{panel}</div>
<section class="feature wrap" aria-labelledby="history-title">
<div class="feature-heading"><h2 id="history-title">{panel_title}</h2><p>{'テキスト、画像、ファイル。コピーした内容を検索して、もう一度使えます。' if ja else 'Text, images, and files. Find something you copied and use it again.'}</p></div>
<div class="details"><div><h3>{'検索とピン留め' if ja else 'Search and pin'}</h3><p>{'履歴から目的の項目を探し、よく使うものをピン留めできます。' if ja else 'Find an item in your history and pin the things you use often.'}</p></div><div><h3>{'キーボード操作' if ja else 'Keyboard controls'}</h3><p>{'矢印キーで選択、Spaceでクイックルック。ファイルの内容を確認できます。' if ja else 'Select with arrow keys and preview files with Space.'}</p></div></div>
</section>
<section class="feature feature-shelf" aria-labelledby="shelf-title"><div class="wrap">
<div class="feature-heading"><h2 id="shelf-title">{shelf_title}</h2><p>{'画面上端にドラッグして保管。置いている間は元の場所にあり、Finderへ取り出すと移動します。' if ja else 'Drag files to the top of your screen. They stay in their original locations until you move them to Finder.'}</p></div>
{shelf}<div class="details"><div><h3>{'選択してプレビュー' if ja else 'Select and preview'}</h3><p>{'クリックで選択し、Spaceで内容を確認。右クリックからFinderで表示、パスのコピーもできます。' if ja else 'Click to select and press Space to preview. Right-click to reveal in Finder or copy the path.'}</p></div><div><h3>{'複数のファイルを保管' if ja else 'Keep multiple files'}</h3><p>{'4列のグリッドで一覧。5件以上なら、下のボタンから展開できます。' if ja else 'Browse files in a four-column grid. Expand the shelf when it holds five or more items.'}</p></div></div>
</div></section>
<section class="feature wrap" aria-labelledby="airdrop-title"><div class="feature-heading"><h2 id="airdrop-title">AirDrop</h2><p>{'送りたいファイルをノッチへ。共有先を選んで送信できます。' if ja else 'Drag a file to the notch, then choose who to share it with.'}</p></div>{airdrop}</section>
<section class="feature wrap" aria-labelledby="translation-title"><div class="feature-heading"><h2 id="translation-title">{'翻訳' if ja else 'Translation'}</h2><p>{'選んだ文章を、その場で翻訳。日本語は英語へ、それ以外は日本語へ。' if ja else 'Translate text in place. Japanese becomes English; everything else becomes Japanese.'}</p></div>
<div class="details"><div><h3>{'Mac内で翻訳' if ja else 'On-device translation'}</h3><p>{'Appleシリコンでは、選んだMLXモデルをアプリ内で実行します。翻訳特化モデルのPLaMo 3 Translate（MLX版）に対応。モデルは同梱していないため、別途ダウンロードしてフォルダを選択してください。' if ja else 'On Apple silicon, MacClipboard runs the MLX model you choose inside the app. Supports PLaMo 3 Translate (MLX), a model built for translation. Models are not included; download one and select its folder.'}</p></div><div><h3>{'クラウド翻訳' if ja else 'Cloud translation'}</h3><p>{'OpenAI・Google・Anthropicから選べます。ご自身のAPIキーを使用します。' if ja else 'Choose OpenAI, Google, or Anthropic with your own API key.'}</p></div></div>
<p class="attribution">Built with PLaMo. {'PLaMo 3 Translate は株式会社Preferred Networksのモデルです。モデルの利用には' if ja else 'PLaMo 3 Translate is a model by Preferred Networks, Inc. Use of the model is subject to the '}<a href="{'https://plamo.preferredai.jp/info/plamo-community-license-ja' if ja else 'https://plamo.preferredai.jp/info/plamo-community-license-en'}">{'PLaMoコミュニティライセンス' if ja else 'PLaMo Community License'}</a>{'が適用されます。' if ja else '.'}</p></section>
<section class="release wrap" aria-labelledby="release-title"><img src="/assets/icon.png" width="64" height="64" alt=""><h2 id="release-title">MacClipboard</h2>
<dl>{price_detail}<div><dt>{'対応OS' if ja else 'Requires'}</dt><dd>macOS 14<span>{'以降' if ja else 'or later'}</span></dd></div><div><dt>{'配信予定' if ja else 'Availability'}</dt><dd>{'全世界' if ja else 'Worldwide'}<span>{'App Storeの対応国・地域' if ja else 'Supported App Store regions'}</span></dd></div></dl></section>'''
