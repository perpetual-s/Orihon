<p align="center">
  <img src="docs/brand/orihon-banner-white.png" alt="Orihon" width="820">
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.ko.md">한국어</a> · <b>日本語</b> · <a href="README.zh-Hans.md">简体中文</a>
</p>

Orihon は、折りたたみ式の iPhone Duo に合わせて作ったプライベートなマンガリーダーです。閉じると 1 ページ、開くとヒンジを本ののどに見立てた見開きで表示します。手元にあるマンガを画像のフォルダのまま読み、PDF・CBZ・EPUB のファイルはページの入ったフォルダとして読み込みます。

**フォルダをロック**すると暗号化され、「ファイル」アプリ、Finder、iOS の検索、バックアップのどこからも見えなくなります。パスコード、Touch ID、Face ID のいずれかで**ロックを解除**して読み、アプリを離れた瞬間にまたロックされます。Orihon はネットワークに接続せず、アカウントもなく、何も収集しません。

名前は、長い紙を折りたたんで作る日本の伝統的な本「折本」から取りました。

<p align="center">
  <img src="docs/screenshots/library.jpg" alt="開いた画面のライブラリ。本が表紙で並びます" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/page-turn.gif" alt="見開きでページをめくる様子" width="64%">
  &nbsp;
  <img src="docs/screenshots/page-turn-closed.gif" alt="閉じた画面で 1 ページをめくる様子" width="31%">
</p>

**現状:** 動作するプロトタイプです。App Store にはなく、Xcode で自分でビルドして使います。

## できること

**読む**

- WebP、PNG、JPEG、AVIF、HEIC、GIF の画像が入ったフォルダを、ファイル名の自然な順序で読みます（`2.webp` は `10.webp` より前）。
- 閉じると 1 ページ、開くと見開き。開閉しても読んでいた場所はそのままです。
- 標準は右から左。本ごとに左から右へ切り替えられます。表紙を 1 枚で独立させる設定があり、見開きが紙の本と同じ組み合わせになります。
- 紙のようにめくれるページめくり、ピンチとダブルタップでの拡大、ページスライダー、読み終えたら次の巻へ進む案内。

**ライブラリ**

- フォルダの構成をそのまま表示します。複数の巻が入ったフォルダは、表紙を重ねた棚として表示されます。グリッドまたはリストで、名前・日付・最近読んだ順に並べ替えられます。
- 下の階層のフォルダも見つかる検索、最近読んだブック、お気に入り、表紙ごとの読書の進み具合。
- アプリ内での選択、移動、削除、新規フォルダに対応し、大きなライブラリも iPhone 上で整理できます。
- 取り込み方は 2 通り。Finder でフォルダを Orihon にドラッグするか、「ファイル」アプリからフォルダやマンガのファイル（PDF、CBZ、EPUB）を読み込みます。

**ロック**

- **ロック:** フォルダを長押しして**ロック**を選びます。フォルダは暗号化され、「ファイル」アプリ、Finder、iOS の検索、デバイスのバックアップのどこからも見えなくなります。
- **ロック解除:** 鍵のボタンをタップしてパスコードを入力します。設定でオンにしておけば、Touch ID / Face ID でも開けます。ロックした本も、ほかの本と同じように開いて読めます。
- **自動で再ロック:** アプリを離れた瞬間に、またロックされます。ロックされている間、アプリは中身を一切表示しません。タイトルも、数も、検索結果も出ません。
- ロックした本は、ロックしたままフォルダへ整理したり、削除したりできます。メニューの**ロックを取り消す**を選ぶと暗号化が解かれ、フォルダはライブラリに戻ります。

<p align="center">
  <img src="docs/screenshots/reader-spread.jpg" alt="開いた画面の見開き表示" width="64%">
  &nbsp;
  <img src="docs/screenshots/reader-closed.jpg" alt="閉じた画面の 1 ページ表示" width="31%">
</p>

## カラー

標準では iPhone のライトモードとダークモードに合わせて、アプリ本来の生成りの紙と墨色のインクで表示します。設定でさらに 11 色を選べます。明るい色は白、生成り、セピア、桜色、若草色、空色、暗い色は鉛色、墨色、黒、紺色、深緑です。本のページは常に黒の上に表示されます。

<p align="center">
  <img src="docs/screenshots/theme-picker.jpg" alt="設定にある 12 のカラー" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/themes.jpg" alt="桜色、若草色、紺色、深緑のテーマのライブラリ" width="820">
</p>

## 言語

アプリは日本語、英語、韓国語、簡体字中国語、繁体字中国語に対応し、iPhone の言語設定に従います。

<p align="center">
  <img src="docs/screenshots/library-ko.jpg" alt="韓国語のライブラリ" width="32%">
  <img src="docs/screenshots/library-ja.jpg" alt="日本語のライブラリ" width="32%">
  <img src="docs/screenshots/library-zh-Hans.jpg" alt="簡体字中国語のライブラリ" width="32%">
</p>

## マンガを iPhone に入れる

- **Mac から:** iPhone を接続し、Finder で iPhone を選んで**ファイル**タブを開き、フォルダを Orihon の上にドラッグします。
- **iPhone で:** Orihon の設定で <b>「ファイル」から読み込む…</b>を選び、ほかのアプリや iCloud Drive のフォルダ、または PDF・CBZ・EPUB のファイルを選びます。Orihon がコピーし、元の項目はそのまま残ります。マンガのファイルは、直接選んでも、選んだフォルダの中にあっても、ページの入ったフォルダになります。

画像が入ったフォルダ 1 つが本 1 冊、そうしたフォルダをまとめたフォルダが棚です。

## ロックについて

<p align="center">
  <img src="docs/screenshots/locked.jpg" alt="ロックした本。ロックを開いている間だけ表示されます" width="620">
</p>

フォルダをロックすると、中のすべてのファイルを AES-256-GCM で暗号化します。鍵は、パスコードと、その iPhone のキーチェーンに保管された秘密の値の両方がなければ作れません。暗号化したコピーを検証してから、元のファイルを削除します。暗号化された保存場所は Finder や「ファイル」アプリから見えるフォルダの外にあり、バックアップからも除外されます。ロックされている間、アプリは中身を一切表示しません。タイトルも、件数も、検索結果も出ません。

防げるのは、iPhone の中を見て回る人、iPhone をコンピュータに接続する人、バックアップを読む人です。パスコードを知っている人や、ロックが開いている間に侵害されたデバイスは防げません。隠すのは Orihon が持っているものであり、iPhone のほかの部分がすでに知っていることではありません。ほかのアプリから読み込んだフォルダは、そのアプリで削除するまでそこに残り、iOS がそこでの名前を覚えていることがあります。

ロックする前に知っておくこと 4 つ:

- **パスコードを忘れると復旧できません。** ロックした内容は失われます。
- **ロックした内容はその iPhone にしかありません。** バックアップには含まれず、新しい iPhone にも移りません。元のデータは別の場所に保管してください。
- **署名するチームを変えないでください。** ロックしたフォルダの鍵は、アプリに署名したデベロッパチームのキーチェーンに保管されます。無料アカウントから有料アカウントに移った場合など、別のチームで署名したビルドは、以前のビルドがロックした内容を開けません。チームを変える前にロックを取り消してください。
- **自分で署名したビルドでは長いパスコードを使ってください。** パスコードを間違えられる回数の制限をあてにできるのは、脱獄していない iPhone に App Store か TestFlight からインストールした場合だけです。現在は開発用ビルドしかなく、その場合、iPhone を Mac とペアリングできる人は回数をリセットできるため、4 桁のパスコードはすべて試せてしまいます。

未対応の点を含む詳細は [docs/design.md](docs/design.md)（英語）にあります。

## ビルド

Xcode 27.2 以降と [XcodeGen](https://github.com/yonaskolb/XcodeGen) が必要です。アプリは iOS 27.1 以降で動作します。

```bash
brew install xcodegen
xcodegen generate
open Orihon.xcodeproj
```

自分の iPhone で動かすには、`project.yml` と同じ場所に `Signing.local.xcconfig` というファイルを作り、自分のデベロッパチームと自分用のバンドル ID を書きます。このファイルは Git の管理対象外です。

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.example.orihon
```

バンドル ID は自分のものにする必要があります。Apple は 1 つの ID を 1 つのチームにしか登録しないためです。無料の Apple アカウントで作ったビルドは 7 日で開けなくなります。もう一度ビルドして、iPhone にあるアプリの上にそのままインストールすれば、ライブラリとロックは残ります。アプリを削除すると一緒に消えます。

パッケージのテストは Mac で実行します。

```bash
swift test --package-path Packages/OrihonCore
swift test --package-path Packages/OrihonVault
```

実際のマンガなしでシミュレータで試すには、ダミーのライブラリを生成し（Pillow の入った Python が必要）、そのフォルダをアプリの Documents フォルダにコピーします。

```bash
python3 Scripts/make-sample-library.py SampleLibrary
```

## 構成

| パス | 内容 |
|---|---|
| `App/` | iOS アプリ。SwiftUI のライブラリとロック画面、UIKit のリーダー |
| `Packages/OrihonCore/` | ライブラリの走査、ページ順、見開きの組み方、画像のデコード、フォルダ操作 |
| `Packages/OrihonVault/` | ロックの裏側にある暗号化ストア |
| `docs/design.md` | 何をなぜそう決めたか |

## まだないもの

RAR と 7z のアーカイブ（CBR、CB7）は読めません。PDF・CBZ・EPUB のファイルを Finder で Orihon にドラッグしても表示されないので、「ファイル」アプリから読み込んでください。EPUB は画像だけを取り込み、文章は取り込みません。縦スクロール（ウェブトゥーン）表示はなく、アプリ内でパスコードを変更する機能もまだありません。

## スクリーンショットについて

本の中のページは David Revoy 作 [Pepper&Carrot](https://www.peppercarrot.com) で、[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) のもとで提供されています。ライブラリ画面の表紙は各作者と出版社のもので、ライブラリの見え方を示すためだけに掲載しています。このプロジェクトの一部ではなく、プロジェクトのライセンスの対象でもありません。[docs/screenshots/CREDITS.md](docs/screenshots/CREDITS.md) をご覧ください。

## ライセンス

Copyright © 2026 Chaeho Shin.

Orihon は GNU General Public License バージョン 3（`GPL-3.0-only`）のオープンソースソフトウェアで、保証はありません。全文は [LICENSE](LICENSE) をご覧ください。

自分でビルドして自分の端末に入れ、好きなように改変できます。改変の有無にかかわらず、他の人に渡すときは同じライセンスでソースも提供してください。App Store の規約は GPL が認めない制限を加えるため、このライセンスでは著作権者以外が App Store でビルドを配布することはできません。

ライセンスの対象はコードです。Orihon という名前と、[docs/brand](docs/brand) にあるアプリアイコンとワードマークはこのプロジェクトを示すものなので、独自のビルドを公開するときは別の名前とアイコンを使ってください。

コントリビューションは歓迎します。送っていただいた内容は [MIT ライセンス](https://opensource.org/license/mit)で提供することに同意したものとします。そうすることで、このリポジトリにも、著作権者が App Store を含めて配布するビルドにも取り込めます。
