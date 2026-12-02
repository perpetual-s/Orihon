<p align="center">
  <img src="docs/brand/orihon-banner-white.png" alt="Orihon" width="820">
</p>

<p align="center">
  <b>English</b> · <a href="README.ko.md">한국어</a> · <a href="README.ja.md">日本語</a> · <a href="README.zh-Hans.md">简体中文</a>
</p>

Orihon is a private manga reader for iPhone, built around the foldable iPhone Duo. Closed, it shows one page. Open, it shows a two-page spread with the hinge where a book's gutter would be. It reads the manga you already have as folders of images, and imports PDF, CBZ and EPUB files as folders of pages.

**Lock a folder** and it is encrypted and hidden from the Files app, Finder, iOS search and backups. **Unlock** it with your passcode, Touch ID or Face ID to read, and it locks again the moment you leave the app. Orihon makes no network requests, has no accounts and collects nothing.

An *orihon* (折本) is a traditional Japanese book made by folding one long sheet.

<p align="center">
  <img src="docs/screenshots/library.jpg" alt="The library on the open screen, showing volumes by their covers" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/page-turn.gif" alt="Turning a page of a two-page spread" width="64%">
  &nbsp;
  <img src="docs/screenshots/page-turn-closed.gif" alt="Turning a single page on the closed screen" width="31%">
</p>

**Status:** a working prototype. It is not on the App Store; you build it yourself with Xcode.

## What it does

**Reading**

- Folders of WebP, PNG, JPEG, AVIF, HEIC or GIF pages, in natural file-name order (`2.webp` before `10.webp`).
- One page when the phone is closed, a two-page spread when it is open, and the same place in the book when you fold or unfold.
- Right to left by default, left to right per book, and a "cover stands alone" option so spreads line up as they do in print.
- Page turns that curl like paper, pinch and double-tap zoom, a page slider, and an offer to go on to the next volume at the end of one.

**Library**

- Your folders as they are: a folder of volumes is a shelf, drawn as a stack of its covers. Grid or list, sorted by name, date or last read.
- Search that also finds folders further down, a Recent tab, Favorites, and reading progress on every cover.
- Select, move, delete and new folder inside the app, so a large library can be arranged on the phone.
- Two ways in: drag folders onto Orihon in Finder, or import folders and comic files (PDF, CBZ, EPUB) from the Files app.

**Lock**

- **Lock:** touch and hold a folder and choose **Lock**. The folder is encrypted and taken out of everything the Files app, Finder, iOS search and device backups can see.
- **Unlock:** tap the padlock and enter your passcode, or use Touch ID / Face ID once it is turned on in Settings. Locked books then open and read like any others.
- **Locked again** the moment you leave the app. While it is locked, the app shows nothing of what is inside: no titles, no counts, no search results.
- Locked books can be arranged into folders, and deleted, without removing the lock. **Remove Lock** decrypts a folder and puts it back in the library.

<p align="center">
  <img src="docs/screenshots/reader-spread.jpg" alt="A two-page spread on the open screen" width="64%">
  &nbsp;
  <img src="docs/screenshots/reader-closed.jpg" alt="A single page on the closed screen" width="31%">
</p>

## Colors

The library follows the iPhone's light and dark appearance by default, on the cream paper and near-black ink of the app's own identity. Settings offers eleven more: White, Paper, Sepia, Rose, Sage and Sky, and Graphite, Ink, Black, Indigo and Forest. The pages of a book are always shown on black.

<p align="center">
  <img src="docs/screenshots/theme-picker.jpg" alt="The twelve color choices in Settings" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/themes.jpg" alt="The library in the Rose, Sage, Indigo and Forest themes" width="820">
</p>

## Languages

The app is available in English, Korean (한국어), Japanese (日本語), Simplified Chinese (简体中文) and Traditional Chinese (繁體中文). It follows the language of the iPhone.

<p align="center">
  <img src="docs/screenshots/library-ko.jpg" alt="The library in Korean" width="32%">
  <img src="docs/screenshots/library-ja.jpg" alt="The library in Japanese" width="32%">
  <img src="docs/screenshots/library-zh-Hans.jpg" alt="The library in Simplified Chinese" width="32%">
</p>

## Getting manga onto the phone

- **From a Mac:** connect the iPhone, select it in Finder, open **Files**, and drag folders onto Orihon.
- **On the phone:** in Orihon's Settings choose **Import from Files…** and pick a folder, or a PDF, CBZ or EPUB file, from another app or from iCloud Drive. Orihon copies it; the original stays where it was. A comic file becomes a folder of its pages, whether you pick the file itself or a folder that holds it.

A book is a folder whose images are its pages. A folder of such folders is a shelf.

## The lock

<p align="center">
  <img src="docs/screenshots/locked.jpg" alt="Locked books, shown only while the vault is open" width="620">
</p>

Locking a folder encrypts every file in it with AES-256-GCM under a key that needs your passcode and a secret kept in that iPhone's Keychain, checks the encrypted copy, and only then deletes the original. The encrypted store is outside the folder Finder and the Files app can see, and it is excluded from backups. While the vault is locked, the app shows nothing of what is in it: no titles, no counts, no search results.

It protects against someone browsing the phone, someone connecting it to a computer, and someone reading a backup. It does not protect against someone who knows the passcode, or a compromised device while the vault is open. It hides what Orihon holds, not what the rest of the phone already knows: a folder you imported from another app is still in that app until you delete it there, and iOS may remember the name it had.

Four things to know before you lock anything:

- **A forgotten passcode cannot be recovered.** What is locked is then gone.
- **Locked content lives only on that iPhone.** It is not in backups and does not move to a new phone. Keep your originals somewhere else.
- **Keep signing with the same team.** The key to locked folders is kept in the Keychain under the developer team that signed the app. A build signed by another team, after moving from a free account to a paid one for example, cannot open what the earlier build locked. Remove your locks before you change teams.
- **Use a long passcode on a build you signed yourself.** The limit on wrong passcodes can be relied on only for an App Store or TestFlight install on a phone that has not been jailbroken. On a development build, which is the only kind there is today, someone who can pair the phone with a Mac can reset the count, so a four-digit passcode can be tried through.

The details, including what is not yet handled, are in [docs/design.md](docs/design.md).

## Building

Requires Xcode 27.2 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The app runs on iOS 27.1 or later.

```bash
brew install xcodegen
xcodegen generate
open Orihon.xcodeproj
```

To run on your own iPhone, create a file named `Signing.local.xcconfig` next to `project.yml` with your developer team and a bundle identifier of your own. Git ignores the file.

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.example.orihon
```

The bundle identifier has to be yours, because Apple registers an identifier to one team. With a free Apple account a build stops opening after seven days. Build it again and install it over the one on the phone, which keeps the library and its locks; deleting the app deletes them.

Run the package tests on the Mac:

```bash
swift test --package-path Packages/OrihonCore
swift test --package-path Packages/OrihonVault
```

To try it in the simulator without real manga, generate a synthetic library (needs Python with Pillow) and copy its folders into the app's Documents folder:

```bash
python3 Scripts/make-sample-library.py SampleLibrary
```

## Layout

| Path | Contents |
|---|---|
| `App/` | The iOS app: SwiftUI library and lock screens, UIKit reader |
| `Packages/OrihonCore/` | Library scanning, page order, spread layout, image decoding, folder operations |
| `Packages/OrihonVault/` | The encrypted store behind the lock |
| `docs/design.md` | What was decided and why |

## Not yet

RAR and 7z archives (CBR, CB7) are not read, and a PDF, CBZ or EPUB dragged onto Orihon in Finder is not shown: import it from the Files app instead. An EPUB's text is not kept, only its images. There is no vertical (webtoon) scrolling, and the passcode cannot yet be changed from inside the app.

## Screenshots

The pages shown are from [Pepper&Carrot](https://www.peppercarrot.com) by David Revoy, licensed [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The cover art in the library screenshots belongs to its authors and publishers and is shown only to illustrate what a library looks like; it is not part of this project and not covered by its license. See [docs/screenshots/CREDITS.md](docs/screenshots/CREDITS.md).

## License

Copyright © 2026 Chaeho Shin.

Orihon is open source under the GNU General Public License, version 3 (`GPL-3.0-only`), and comes with no warranty. See [LICENSE](LICENSE).

You may build it, install it on your own devices and change it as you like. If you pass it on, changed or not, pass on the source under the same license. The App Store's terms add restrictions the GPL does not permit, so this license does not let anyone but the copyright holder distribute a build there.

The license covers the code. The name Orihon, the app icon and the wordmark in [docs/brand](docs/brand) identify this project: if you publish a build of your own, give it another name and icon.

Contributions are welcome. By sending one you agree to license it under the [MIT License](https://opensource.org/license/mit), so that it can be included here and in any build the copyright holder publishes, on the App Store too.
