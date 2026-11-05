#!/usr/bin/env python3
"""Build the public pre-release site without publishing app source or binaries."""
from html import escape
from pathlib import Path
import shutil
import json
import math
from home import home

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'outputs/website'
DOMAIN = 'https://macclipboard.coremedica.jp'

PAGES = {
    'ja': {
        'nav': ['ホーム', 'サポート', 'プライバシー'],
        'home': ('MacClipboard', 'Mac用のクリップボード履歴とファイル一時保管アプリ。履歴パネル、一時保管、AirDropの操作を動画で紹介します。', None),
        'support': ('サポート', 'MacClipboardの操作と不具合の確認方法。', '''
<h1>サポート</h1>
<section><h2>履歴からコピーする</h2><p>パネルで項目をクリックすると、その内容をクリップボードへコピーします。貼り付け先のアプリで ⌘V を押してください。</p></section>
<section><h2>一時保管からファイルを外す</h2><p>一時保管から除外しても、元のファイルは削除されません。Finderへドラッグして移動する操作とは異なります。</p></section>
<section><h2>検索・翻訳する</h2><p>App Store版では、テキストをコピーしてから検索・翻訳のショートカットを押します。選択中のテキストは、アプリの「サービス」メニューからMacClipboardへ渡すこともできます。Google検索にはGoogle Chromeのインストールが必要です。</p><p>ローカル翻訳では対応するMLXモデルのフォルダ、または起動済みのサーバーを設定します。アプリ内のモデル実行にはAppleシリコンが必要です。PLaMo 3 TranslateのMLX版（例：pfnet/plamo-3-translate-2b-MLX-4bit）は、ダウンロードしたフォルダを「選択…」で指定すると使えます。モデルの利用にはPLaMoコミュニティライセンスが適用されます。Built with PLaMo。クラウド翻訳には利用するサービスのAPIキーを設定してください。外部サービスの利用料金は各サービスの条件に従います。</p></section>
<section><h2>お問い合わせ</h2><p>CoreMedicaがサポートします。<a href="mailto:support@coremedica.jp">support@coremedica.jp</a> へお問い合わせください。</p><p>不具合の際はmacOSとアプリのバージョン、再現する操作、表示されたエラーをお知らせください。クリップボードの機密情報やAPIキーを報告に含めないでください。</p></section>'''),
        'privacy': ('プライバシーポリシー', 'CoreMedicaが提供するMacClipboardの保存情報、外部サービスへの送信、問い合わせ情報の扱い。', '''
<h1>プライバシーポリシー</h1><p class="status">更新日：2026年10月7日</p>
<p>CoreMedicaは、MacClipboardとこのサポートサイトで情報を次のように扱います。</p>
<section><h2>Mac上に保存する情報</h2><p>コピーしたテキスト・画像・ファイル参照、コピー元アプリの識別子、取得日時、ピン留め状態を、履歴表示と再コピーのために保存します。履歴はアプリ内で削除できます。除外対象に設定したアプリの内容は取得対象から外します。</p><p>一時保管は元のファイルを参照します。本体・Widget・コピー補助プロセスは、同じApp Groupの保存領域を利用します。</p></section>
<section><h2>検索・翻訳・共有</h2><p>Google検索を実行すると、対象テキストを含むURLをブラウザへ渡します。クラウド翻訳を実行すると、対象テキストとモデルなどの設定を、選択したOpenAI・Google・Anthropicのサービスへ送信します。APIキーはmacOSのKeychainへ保存します。設定したAPI接続先が別のコンピュータの場合も、対象テキストを端末外へ送信します。外部サービスでの情報の取り扱いには、それぞれの利用条件とプライバシーポリシーが適用されます。</p><p>アプリ内のローカルモデルによる翻訳はMac上で処理します。外部サービスへの検索・翻訳・共有を実行する操作によって、その処理に必要な情報を送信します。AirDropなどの共有では、指定した共有先へ対象ファイルを渡します。</p><p><a href="https://openai.com/policies/privacy-policy/">OpenAI</a> · <a href="https://policies.google.com/privacy">Google</a> · <a href="https://www.anthropic.com/legal/privacy">Anthropic</a></p></section>
<section><h2>このWebサイト</h2><p>このサイトはCloudflare Pagesで配信します。ページの配信と保護のため、CloudflareがIPアドレスなどの接続情報を処理します。このサイトには独自のアクセス解析、広告、問い合わせフォームを設置していません。</p><p><a href="https://www.cloudflare.com/privacypolicy/">Cloudflareのプライバシーポリシー</a></p></section>
<section><h2>問い合わせ情報</h2><p>メールでお送りいただく氏名、メールアドレス、お問い合わせ内容は、サポート対応に必要な範囲で利用します。個人情報に関するご相談や削除のご依頼は、CoreMedica（<a href="mailto:support@coremedica.jp">support@coremedica.jp</a>）へご連絡ください。</p></section>'''),
    },
    'en': {
        'nav': ['Home', 'Support', 'Privacy'],
        'home': ('MacClipboard', 'Clipboard history and a temporary file shelf for Mac. Watch the history panel, file shelf, and AirDrop in action.', None),
        'support': ('Support', 'How to use MacClipboard and report an issue.', '''
<h1>Support</h1><section><h2>Copy from history</h2><p>Click an item in the panel to copy it to the clipboard. Press ⌘V in the destination app to paste.</p></section>
<section><h2>Remove a file from the shelf</h2><p>Removing an item from the shelf does not delete its original file. Dragging it to Finder is a separate move operation.</p></section>
<section><h2>Search and translate</h2><p>In the App Store version, copy text before pressing the search or translation shortcut. You can also send selected text to MacClipboard from an app’s Services menu. Google search requires Google Chrome to be installed.</p><p>For local translation, select a supported MLX model folder or configure a running server. In-app models require Apple silicon. To use PLaMo 3 Translate (MLX), such as pfnet/plamo-3-translate-2b-MLX-4bit, choose its downloaded folder with Choose…. Use of the model is subject to the PLaMo Community License. Built with PLaMo. Cloud translation requires your own API key. External service charges follow each provider’s terms.</p></section>
<section><h2>Contact support</h2><p>CoreMedica provides support at <a href="mailto:support@coremedica.jp">support@coremedica.jp</a>.</p><p>Include your macOS version, app version, steps to reproduce, and any error message. Do not include sensitive clipboard content or API keys.</p></section>'''),
        'privacy': ('Privacy policy', 'How CoreMedica’s MacClipboard handles stored information, external service requests, and support inquiries.', '''
<h1>Privacy policy</h1><p class="status">Updated October 7, 2026</p><p>CoreMedica handles information in MacClipboard and this support website as described below.</p>
<section><h2>Information stored on your Mac</h2><p>The app stores copied text, images, file references, source app identifiers, timestamps, and pinned status to display history and copy items again. You can delete history in the app. Content from apps you exclude is not captured.</p><p>The shelf refers to original files. The app, widget, and copy helper use the same App Group storage.</p></section>
<section><h2>Search, translation, and sharing</h2><p>Google search passes a URL containing the text to your browser. Cloud translation sends text and settings such as the chosen model to your selected OpenAI, Google, or Anthropic service. API keys are stored in macOS Keychain. A configured API endpoint on another computer also receives the text outside your Mac. Each external service’s terms and privacy policy govern its handling of information.</p><p>In-app local models process translations on your Mac. Invoking search, translation, or sharing through an external service sends the information needed for that operation. Sharing through AirDrop or another service passes the selected file to the recipient you choose.</p><p><a href="https://openai.com/policies/privacy-policy/">OpenAI</a> · <a href="https://policies.google.com/privacy">Google</a> · <a href="https://www.anthropic.com/legal/privacy">Anthropic</a></p></section>
<section><h2>This website</h2><p>Cloudflare Pages hosts this site. Cloudflare processes connection information, including IP addresses, to deliver and protect pages. This site has no custom analytics, advertising, or contact form.</p><p><a href="https://www.cloudflare.com/privacypolicy/">Cloudflare privacy policy</a></p></section>
<section><h2>Support inquiries</h2><p>Names, email addresses, and messages you send by email are used as needed to respond to your support inquiry. Contact CoreMedica at <a href="mailto:support@coremedica.jp">support@coremedica.jp</a> for questions about personal information or deletion requests.</p></section>'''),
    },
}


def route(lang, page):
    return ('/en' if lang == 'en' else '') + ('/' if page == 'home' else f'/{page}/')


def build():
    pricing = json.loads((ROOT / 'website/pricing.json').read_text())
    price_usd = pricing['app_store_automatic_usd']
    if price_usd is not None and (type(price_usd) not in (int, float) or not math.isfinite(price_usd) or price_usd <= 0):
        raise ValueError('App Store USD price must be a positive number or null while unverified')
    OUT.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(ROOT / 'website/style.css', OUT / 'style.css')
    shutil.copyfile(ROOT / 'website/video.js', OUT / 'video.js')
    shutil.copytree(ROOT / 'website/assets', OUT / 'assets', dirs_exist_ok=True)
    shutil.copyfile(ROOT / 'website/assets/icon.png', OUT / 'icon.png')
    for lang, pages in PAGES.items():
        for page in ('home', 'support', 'privacy'):
            title, description, body = pages[page]
            if page == 'home':
                body = home(lang, price_usd)
            title = title if page == 'home' else f'{title} — MacClipboard'
            nav = ''.join(f'<a href="{route(lang, key)}"' + (' aria-current="page"' if key == page else '') + f'>{label}</a>' for key, label in zip(('home', 'support', 'privacy'), pages['nav']))
            other = 'en' if lang == 'ja' else 'ja'
            destination = OUT / route(lang, page).strip('/') / 'index.html'
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_text(f'''<!doctype html>
<html lang="{lang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{escape(title)}</title><meta name="description" content="{escape(description, quote=True)}">
<link rel="canonical" href="{DOMAIN}{route(lang, page)}"><link rel="alternate" hreflang="ja" href="{DOMAIN}{route('ja', page)}"><link rel="alternate" hreflang="en" href="{DOMAIN}{route('en', page)}">
<meta property="og:title" content="{escape(title, quote=True)}"><meta property="og:description" content="{escape(description, quote=True)}"><meta property="og:url" content="{DOMAIN}{route(lang, page)}"><meta property="og:type" content="website">
<meta property="og:image" content="{DOMAIN}/assets/icon.png"><meta name="twitter:card" content="summary"><link rel="icon" href="/assets/icon.png"><link rel="stylesheet" href="/style.css"><script src="/video.js" defer></script></head>
<body class="{'home' if page == 'home' else 'document'}"><a class="skip" href="#content">{'本文へ' if lang == 'ja' else 'Skip to content'}</a>
<header class="site-header"><div class="header-inner"><a class="brand" href="{route(lang, 'home')}"><img src="/assets/icon.png" width="24" height="24" alt="">MacClipboard</a>
<nav aria-label="{'メイン' if lang == 'ja' else 'Main'}">{nav}</nav><a class="language" lang="{other}" href="{route(other, page)}">{'English' if lang == 'ja' else '日本語'}</a></div></header>
<main id="content">{body}</main><footer class="wrap"><span>MacClipboard</span><div><a href="{route(lang, 'support')}">{pages['nav'][1]}</a><a href="{route(lang, 'privacy')}">{pages['nav'][2]}</a></div></footer></body></html>''', encoding='utf-8')
    (OUT / '_headers').write_text('/*\n  X-Content-Type-Options: nosniff\n  Referrer-Policy: strict-origin-when-cross-origin\n  Content-Security-Policy: default-src \'none\'; script-src \'self\'; style-src \'self\'; img-src \'self\'; media-src \'self\'; base-uri \'none\'; frame-ancestors \'none\'; form-action \'none\'\n')
    (OUT / '404.html').write_text('<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Page not found — MacClipboard</title><link rel="stylesheet" href="/style.css"><main><h1>404</h1><p>Page not found.</p><a href="/">MacClipboard</a></main></html>')


if __name__ == '__main__':
    build()
