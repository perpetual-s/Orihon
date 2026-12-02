# Localization glossary

Orihon is written in English (`en`, the source text) and translated into Korean (`ko`), Japanese (`ja`), Simplified Chinese (`zh-Hans`) and Traditional Chinese (`zh-Hant`). The strings live in `App/Localizable.xcstrings`; the Face ID purpose string lives in `App/InfoPlist.xcstrings`. This page fixes the word used for each recurring idea, so every screen says the same thing the same way. The choices follow what Apple's own apps (Books, Files, Photos, Notes, Settings) use in each language; where Apple has no exact term, the reason is given.

`Scripts/check-localization.py` fails when a string lacks a translation in any of the five languages or is marked as needing review (see the end of this page).

## Terms

| English | 한국어 | 日本語 | 简体中文 | 繁體中文 |
|---|---|---|---|---|
| Library (the tab, the top of the folders) | 보관함 | ライブラリ | 资料库 | 資料庫 |
| Folder | 폴더 | フォルダ | 文件夹 | 檔案夾 |
| Shelf (a folder that holds books) | 폴더 | フォルダ | 文件夹 | 檔案夾 |
| Book | 책 (counted 권) | ブック (counted 冊) | 图书; counted 本书 | 書籍; counted 本書 |
| Page | 페이지 | ページ | 页 | 頁 |
| Item (a locked book or folder; what a folder holds) | 항목 (counted 개) | 項目 | 项 / 项目 | 項目 |
| Lock (the menu item, a verb) | 잠그기 | ロック | 锁定 | 鎖定 |
| Locked (the badge, the Library section) | 잠김 / section 잠긴 항목 | ロック済み | 已锁定 | 已鎖定 |
| Locked folders | 잠긴 폴더 | ロックされたフォルダ | 已锁定的文件夹 | 已鎖定的檔案夾 |
| Remove Lock | 잠금 제거 | ロックを取り消す | 移除锁定 | 移除鎖定 |
| Unlock (the passcode card's button) | 잠금 해제 | ロック解除 | 解锁 | 解鎖 |
| Passcode | 암호 | パスコード | 密码 | 密碼 |
| Face ID / Touch ID | Face ID / Touch ID | Face ID / Touch ID | 面容 ID / 触控 ID | Face ID / Touch ID |
| Favorites | 즐겨찾기 | お気に入り | 个人收藏 | 喜好項目 |
| Recent (the tab) | 최근 항목 | 最近の項目 | 最近阅读 | 最近閱讀 |
| Recently Read (the Recent tab's title) | 최근 읽은 책 | 最近読んだブック | 最近阅读 | 最近閱讀 |
| Settings | 설정 | 設定 | 设置 | 設定 |
| Import | 가져오기 | 読み込む | 导入 | 輸入 |
| Export | 내보내기 | 書き出す | 导出 | 輸出 |
| Select | 선택 | 選択 | 选择 | 選取 |
| Move… / Move Here | 이동… / 여기로 이동 | 移動… / ここに移動 | 移动… / 移到此处 | 搬移… / 搬移到這裡 |
| Delete | 삭제 | 削除 | 删除 | 刪除 |
| New Folder | 새로운 폴더 | 新規フォルダ | 新建文件夹 | 新增檔案夾 |
| Mark as Unread | 읽지 않음으로 표시 | 未読にする | 标记为未读 | 標示為未讀 |
| Damaged items | 손상된 항목 | 破損した項目 | 损坏的项目 | 損毀的項目 |
| Touch and hold | 길게 터치 | 長押し | 按住 | 按住 |
| Spreads (the reader menu's heading) | 두 페이지 보기 | 見開き表示 | 双页显示 | 雙頁顯示 |
| Single Page / Two-Page Spread / Automatic | 한 페이지 / 두 페이지 / 자동 | 単ページ / 見開き / 自動 | 单页 / 双页 / 自动 | 單頁 / 雙頁 / 自動 |
| Folders below (search results further down) | 하위 폴더 | サブフォルダ | 子文件夹 | 子檔案夾 |
| Cover | 표지 | 表紙 | 封面 | 封面 |
| Cover Stands Alone | 표지 단독 표시 | 表紙を単独で表示 | 封面单独显示 | 封面單獨顯示 |
| Reading Direction | 읽기 방향 | 読む方向 | 阅读方向 | 閱讀方向 |
| Right to Left / Left to Right | 오른쪽에서 왼쪽으로 / 왼쪽에서 오른쪽으로 | 右から左へ / 左から右へ | 从右到左 / 从左到右 | 從右到左 / 從左到右 |
| Loose Pages (pages outside any folder) | 낱장 페이지 | フォルダ外のページ | 零散页面 | 零散頁面 |
| Files (Apple's app) | 파일 앱 | 「ファイル」App | “文件” App | 「檔案」App |
| Finder (the Mac app) | Finder | Finder | 访达 | Finder |
| Copy (the verb) | 복사 | コピー | 拷贝 | 拷貝 |
| Copy (the noun: the locked copy) | 사본 | コピー | 拷贝 | 副本 |
| Write (a file) | 저장 | 書き込む | 写入 | 寫入 |
| Key (that protects the locked folders) | 키 | キー | 密钥 | 金鑰 |
| Storage | 저장 공간 | 保存領域 / ストレージ | 储存空间 | 儲存空間 |
| What the app remembers (about locked folders) | 저장된 정보 | 保存されている情報 | 记录的信息 | 記錄的資訊 |
| Color (the Settings section: the colour theme) | 색상 | カラー | 颜色 | 顏色 |
| Automatic (the colour theme that follows the iPhone) | 자동 | 自動 | 自动 | 自動 |
| Light Mode / Dark Mode (the iPhone's appearance) | 라이트 모드 / 다크 모드 | ライトモード / ダークモード | 浅色模式 / 深色模式 | 淺色模式 / 深色模式 |

### Colour themes

Each theme is named as the language names a paper or an ink of that colour, not by transliterating the English, wherever it has such a word (docs/design.md, "Colors").

| English | 한국어 | 日本語 | 简体中文 | 繁體中文 |
|---|---|---|---|---|
| White | 흰색 | 白 | 白色 | 白色 |
| Paper | 미색 | 生成り | 米色 | 米色 |
| Sepia | 세피아 | セピア | 羊皮纸 | 羊皮紙 |
| Rose | 분홍색 | 桜色 | 粉红 | 粉紅 |
| Sage | 쑥색 | 若草色 | 灰绿 | 灰綠 |
| Sky | 하늘색 | 空色 | 天蓝 | 天藍 |
| Graphite | 진회색 | 鉛色 | 石墨色 | 石墨色 |
| Ink | 먹색 | 墨色 | 墨色 | 墨色 |
| Black | 검은색 | 黒 | 黑色 | 黑色 |
| Indigo | 남색 | 紺色 | 靛蓝 | 靛藍 |
| Forest | 진녹색 | 深緑 | 墨绿 | 墨綠 |

## Decisions worth knowing

- **Shelf is translated as folder.** The English text says "shelf" in two help sentences only; everywhere else the UI calls them folders, and the library mirrors the folders on the Mac. None of the four languages has an Apple term for a shelf of books that would not read as furniture, so a shelf is a 폴더, フォルダ, 文件夹, 檔案夾 like any other.
- **Locked, the section heading, has its own key** (`section.locked`), apart from the "Locked" a lock badge reads out. In Korean the heading names what it lists (잠긴 항목, the locked items) while the badge is a state (잠김); the other languages use the same word for both.
- **Recently Read, the sort choice, has its own key** (`sort.recentlyRead`), apart from the Recent tab's title. As a sort choice it names an order (최근 읽은 순, 最近読んだ順), as a title a list of books.
- **Simplified Chinese names Face ID and Touch ID 面容 ID and 触控 ID**, as Apple does in mainland China; Traditional Chinese, Korean and Japanese keep the English names, as Apple does there. Optic ID stays Optic ID everywhere; the app runs on iPhone and iPad, which have no Optic ID.
- **Finder is 访达 in Simplified Chinese**, Apple's name for it in mainland China, and Finder in the other languages.
- **Import is 輸入 and Export 輸出 in Traditional Chinese** (Apple Taiwan's terms in Photos and Files), and 导入 / 导出 in Simplified Chinese; the two scripts are translated separately, never converted.
- **Favorites are 个人收藏 and 喜好項目**, the names of the Favorites album in Photos on each side.
- **Korean particles after a name.** A folder's name can end in a vowel or a consonant, which changes the particle after it (을/를, 이/가). Rather than Apple's "을(를)", a fixed noun follows the quoted name ("“이름” 폴더를 삭제하시겠습니까?", "“이름” 검색어와 일치하는…"), so the particle always fits. Face ID, Touch ID and Optic ID all end in "ID" (아이디), a vowel, so they take 를, 가 and 로.
- **Number before counter.** Counts follow each language's counter: 폴더 3개, 책 3권, 12페이지; 3個のフォルダ, 3冊, 12ページ; 3 个文件夹, 3 本图书, 12 页. Chinese puts a space between a number or Latin word and Han characters, as Apple's Chinese does; Japanese and Korean do not.
- **Plurals.** English varies by plural in the catalog (one / other); Korean, Japanese and Chinese have one form. Where the English for one is a different sentence ("Couldn't Move the Folder" against "Couldn't Move 3 Folders"), the code keeps two keys and each language translates both.
- **Two sentences in a row** (a message with an optional second sentence, such as "One other folder couldn't be moved either.") are joined by a localized pattern, `%@ %@`, which is a space in English and Korean and nothing in Japanese and Chinese.
- **"Turned off" never follows "locked folders" directly.** Closing the locked folders (the lock button) is also 닫기, 閉じる, 关闭, 關閉, so "…couldn't open these locked folders and was turned off" names what was turned off: 이 기능이 꺼졌습니다, 使用をオフにしました, 此功能已关闭, 已關閉 Face ID (an independent review found the shorter forms read as "the folders were closed").
- **A count in Chinese takes 书 / 書, not 图书 / 書籍**: 3 本书, 3 本書. 图书 and 書籍 are for labels and uncounted use (尚未阅读任何图书).
- **Simplified Chinese spaces a Latin word from the Han text after it**, including the 面容 ID and 触控 ID a placeholder becomes: "使用%@ 解锁" reads 使用面容 ID 解锁.
- **Japanese keeps Remove Lock apart from Unlock.** ロック解除 is the passcode card's Unlock, which opens the locked folders. Taking a folder's lock away is ロックを取り消す, and the copy that writes back is 暗号化を解いたコピー. Both actions were ロック解除 or ロックを解除 until 2026-12-01, which read as one action; the owner asked for the two to be told apart.
- **The heading of the reader's two-page option is not the option's own word** (見開き表示 over 見開き, 双页显示 over 双页), so it does not look selectable.
- **Traditional Chinese menu items end in ⋯** (U+22EF), Apple Taiwan's ellipsis; the other languages keep … (U+2026).
- **Writing a file is 저장 in Korean** (기록 read as technical), and what Orihon keeps about locked folders is "stored information" in every language, not something it "remembers".
- **Theme names are paper and ink colours.** Paper, the brand's cream, is the colour cream paper has in each language: 미색, 生成り, 米色. Ink is 먹색 and 墨色, the colour of an ink stick. Japanese takes the tinted themes from the names of coloured printing paper (桜色, 若草色, 空色); Chinese names Forest 墨绿, a green deep enough to be called ink, and Sepia 羊皮纸 / 羊皮紙, parchment, since the sepia of a photo is a dark brown and the theme is a light paper. Korean keeps 세피아, which has no native word. Graphite is a dark grey: 진회색, 鉛色 (lead grey, the colour of the metal), and 石墨色, Apple's name for its graphite colour in both Chinese scripts. Each theme's key (`theme.paper`, …) carries a comment saying what the colour is.
- **The themes' names are put into the Automatic footer by placeholder**, so the sentence always uses the names shown on the swatches. Korean closes it with the copula (‘먹색’입니다), which fits after any name.

## Style

- **Korean**: the polite formal register of iOS. Messages end in -습니다 / -십시오 ("…할 수 없습니다.", "다시 시도하십시오."), questions in -하시겠습니까?, alert titles and empty states are noun phrases ("폴더를 이동할 수 없음", "결과 없음"), buttons are nouns ("삭제", "가져오기"). The app's own controls are named in ‘ ’ (‘잠그기’), a user's folder or file in “ ”.
- **Japanese**: です・ます. Requests are "…してください", failures "…できませんでした", empty states "…はありません" or "結果なし". Katakana follows Apple (フォルダ, パスコード, ライブラリ, ブック). Names, and the app's own controls, are in 「」, a name inside them in 『』. Full-width 、。：, a half-width ? as Apple's Japanese uses.
- **Simplified Chinese**: Apple's mainland terms (文件夹, 设置, 锁定, 导入, 拷贝, 轻点, 点按 on a Mac, 储存空间, 访达). Full-width punctuation (，。：？（）), names in “”.
- **Traditional Chinese**: Apple's Taiwan terms (檔案夾, 設定, 鎖定, 輸入, 搬移, 點一下, 按一下 on a Mac, 選取, 金鑰, 副本). Full-width punctuation, names in 「」, a name inside them in 『』.
- Every language keeps unchanged: the app's name, Orihon; the names of the owner's folders, books and files; the favorites file's name, `Orihon Favorites.txt`; the " 2", " 3" a folder's name takes when it is already taken; iPhone, Mac, iCloud. The license's name, the GNU General Public License, is written the way each language usually writes it: 일반 공중 사용 허가서 with GPL beside it in Korean, 通用公共许可证 and 通用公眾授權條款 in Chinese, the English name in Japanese.

## Checking

Run `python3 Scripts/check-localization.py`. It reads both catalogs and fails, naming each string, when a string has no translation in one of the five languages (each plural form and substitution included), a translation is marked as needing review or is not marked translated, a string the code no longer uses is still there, or a translation's placeholders differ from the English ones. After a build it can also check that every string the code localizes is in the catalog: `python3 Scripts/check-localization.py --stringsdata build`, with `build` the derived data folder the build used.

New strings reach the catalog from the code: build, then run `xcrun xcstringstool sync App/Localizable.xcstrings --stringsdata <the app target's .stringsdata files>` (Xcode does this itself when it builds), and translate what it added.
