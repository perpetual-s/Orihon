<p align="center">
  <img src="docs/brand/orihon-banner-white.png" alt="Orihon" width="820">
</p>

<p align="center">
  <a href="README.md">English</a> · <a href="README.ko.md">한국어</a> · <a href="README.ja.md">日本語</a> · <b>简体中文</b>
</p>

Orihon 是一款为折叠屏 iPhone Duo 设计的私密漫画阅读器。合上时显示单页，展开时以铰链为书脊中缝显示跨页。它直接阅读你已有的图片文件夹漫画，并把 PDF、CBZ、EPUB 文件导入为页面文件夹。

**锁定文件夹**后，它会被加密，并在“文件”App、访达、iOS 搜索和备份中都不可见。用密码、Touch ID 或 Face ID **解锁**即可阅读，离开 App 的瞬间会再次锁定。Orihon 不联网，没有账户，不收集任何信息。

*折本*（orihon）是日本的一种传统书籍形式，由一张长纸折叠而成。

<p align="center">
  <img src="docs/screenshots/library.jpg" alt="展开屏幕上的资料库，以封面显示各卷" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/page-turn.gif" alt="在跨页上翻页" width="64%">
  &nbsp;
  <img src="docs/screenshots/page-turn-closed.gif" alt="在合上的屏幕上翻单页" width="31%">
</p>

**现状：** 可以使用的原型。尚未上架 App Store，需要用 Xcode 自行构建。

## 功能

**阅读**

- 阅读装有 WebP、PNG、JPEG、AVIF、HEIC 或 GIF 图片的文件夹，按文件名的自然顺序排列（`2.webp` 排在 `10.webp` 之前）。
- 合上显示单页，展开显示跨页，开合之间阅读位置不变。
- 默认从右向左阅读，可按书改为从左向右；“封面单独显示”选项让跨页与纸质书一致。
- 像纸张一样卷起的翻页效果、双指缩放与轻点两下缩放、页面滑块，读完一卷后可继续下一卷。

**资料库**

- 按原有的文件夹结构显示。装有多卷的文件夹显示为叠放封面的书架。可用网格或列表查看，按名称、日期或最近阅读排序。
- 可搜索到下层文件夹，另有最近阅读、个人收藏，以及每个封面上的阅读进度。
- 在 App 内选择、移动、删除和新建文件夹，大型资料库也能在手机上整理。
- 两种导入方式：在访达中把文件夹拖到 Orihon 上，或从“文件”App 导入文件夹和漫画文件（PDF、CBZ、EPUB）。

**锁定**

- **锁定**：长按文件夹并选择**锁定**。文件夹会被加密，并在“文件”App、访达、iOS 搜索和设备备份中都不可见。
- **解锁**：轻点锁形按钮并输入密码；在设置中打开后，也可以用 Touch ID / Face ID。已锁定的书和其他书一样打开阅读。
- **自动重新锁定**：离开 App 的瞬间就会再次锁定。锁定期间，App 不显示其中的任何内容：没有标题，没有数量，没有搜索结果。
- 已锁定的书无需移除锁定即可整理到文件夹中，也可以直接删除。选择**移除锁定**会解密文件夹，并把它放回资料库。

<p align="center">
  <img src="docs/screenshots/reader-spread.jpg" alt="展开屏幕上的跨页" width="64%">
  &nbsp;
  <img src="docs/screenshots/reader-closed.jpg" alt="合上屏幕上的单页" width="31%">
</p>

## 颜色

默认跟随 iPhone 的浅色与深色模式，使用 App 自身的米色纸张与墨色。在设置中还可以选择另外十一种：浅色有白色、米色、羊皮纸、粉红、灰绿、天蓝，深色有石墨色、墨色、黑色、靛蓝、墨绿。书页始终显示在黑色背景上。

<p align="center">
  <img src="docs/screenshots/theme-picker.jpg" alt="设置中的十二种颜色选项" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/themes.jpg" alt="粉红、灰绿、靛蓝和墨绿主题下的资料库" width="820">
</p>

## 语言

App 支持简体中文、繁体中文、英语、韩语和日语，并跟随 iPhone 的语言设置。

<p align="center">
  <img src="docs/screenshots/library-ko.jpg" alt="韩语界面的资料库" width="32%">
  <img src="docs/screenshots/library-ja.jpg" alt="日语界面的资料库" width="32%">
  <img src="docs/screenshots/library-zh-Hans.jpg" alt="简体中文界面的资料库" width="32%">
</p>

## 把漫画放进手机

- **从 Mac：** 连接 iPhone，在访达中选中它，打开**文件**标签页，把文件夹拖到 Orihon 上。
- **在手机上：** 在 Orihon 的设置中选择 **从“文件”导入…**，从其他 App 或 iCloud 云盘中选取文件夹，或 PDF、CBZ、EPUB 文件。Orihon 会复制一份，原件保持不变。无论是直接选取漫画文件，还是选取包含它的文件夹，漫画文件都会变成包含其页面的文件夹。

装有图片的一个文件夹就是一本书，装有这类文件夹的文件夹就是书架。

## 关于锁定

<p align="center">
  <img src="docs/screenshots/locked.jpg" alt="已锁定的书，仅在保险库打开时显示" width="620">
</p>

锁定文件夹时，其中每个文件都用 AES-256-GCM 加密。密钥需要你的密码，再加上保存在这台 iPhone 钥匙串中的一个秘密值才能得到。加密后的副本经过校验，之后才删除原文件。加密存储位于访达和“文件”App 可见的文件夹之外，并被排除在备份之外。保险库锁定期间，App 不显示其中的任何内容：没有标题，没有数量，也没有搜索结果。

它能防住翻看手机的人、把手机连到电脑上的人，以及读取备份的人。它防不住知道密码的人，也防不住保险库打开期间已被攻破的设备。它隐藏的是 Orihon 保存的内容，而不是手机其他部分已经知道的信息：从其他 App 导入的文件夹，在你到那个 App 里删除之前仍然留在那里，iOS 也可能还记得它在那里的名称。

锁定之前请了解四点：

- **忘记密码无法找回。** 已锁定的内容将随之丢失。
- **已锁定的内容只存在于这台 iPhone 上。** 它不在备份中，也不会转移到新手机。请在别处保留原件。
- **始终用同一个团队签名。** 已锁定文件夹的密钥保存在钥匙串中，归属于为 App 签名的开发者团队。用另一个团队签名的构建版本（例如从免费账户换成付费账户之后）打不开之前的版本锁定的内容。更换团队之前请先移除锁定。
- **自己签名的版本请使用较长的密码。** 输错密码的次数限制，只有在未越狱的手机上通过 App Store 或 TestFlight 安装时才可靠。目前只有开发版本，在这种版本上，能把手机与 Mac 配对的人可以重置次数，四位数的密码可以被逐个试完。

包括尚未处理的问题在内的细节见 [docs/design.md](docs/design.md)（英文）。

## 构建

需要 Xcode 27.2 或更高版本，以及 [XcodeGen](https://github.com/yonaskolb/XcodeGen)。App 运行于 iOS 27.1 或更高版本。

```bash
brew install xcodegen
xcodegen generate
open Orihon.xcodeproj
```

要在自己的 iPhone 上运行，请在 `project.yml` 旁边创建名为 `Signing.local.xcconfig` 的文件，写入你的开发者团队和你自己的 Bundle ID。Git 会忽略这个文件。

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.example.orihon
```

Bundle ID 必须是你自己的，因为 Apple 只把一个标识符注册给一个团队。用免费 Apple 账户构建的版本七天后将无法打开。重新构建后直接覆盖安装到手机上已有的 App，资料库和锁定都会保留；删除 App 则会一并删除。

在 Mac 上运行软件包测试：

```bash
swift test --package-path Packages/OrihonCore
swift test --package-path Packages/OrihonVault
```

想在没有真实漫画的情况下用模拟器试用，可以生成一个合成资料库（需要装有 Pillow 的 Python），再把其中的文件夹复制到 App 的 Documents 文件夹：

```bash
python3 Scripts/make-sample-library.py SampleLibrary
```

## 目录结构

| 路径 | 内容 |
|---|---|
| `App/` | iOS App：SwiftUI 资料库与锁定界面，UIKit 阅读器 |
| `Packages/OrihonCore/` | 资料库扫描、页面顺序、跨页排版、图片解码、文件夹操作 |
| `Packages/OrihonVault/` | 锁定功能背后的加密存储 |
| `docs/design.md` | 做了哪些决定，以及原因 |

## 尚未支持

不能读取 RAR 和 7z 归档（CBR、CB7）。在访达中拖到 Orihon 上的 PDF、CBZ、EPUB 文件不会显示，请从“文件”App 导入。EPUB 只导入图片，不保留文字。没有纵向滚动（条漫）模式，暂时也不能在 App 内修改密码。

## 关于截图

书中的页面来自 David Revoy 的 [Pepper&Carrot](https://www.peppercarrot.com)，采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 许可。资料库截图中的封面属于各自的作者和出版社，仅用于展示资料库的外观；它们不属于本项目，也不在本项目的许可范围内。详见 [docs/screenshots/CREDITS.md](docs/screenshots/CREDITS.md)。

## 许可

Copyright © 2026 Chaeho Shin.

Orihon 是采用 GNU 通用公共许可证第 3 版（`GPL-3.0-only`）的开源软件，不提供任何担保。全文见 [LICENSE](LICENSE)。

你可以自行构建，安装到自己的设备上，并随意修改。无论是否修改，转交给他人时都要以同一许可证提供源代码。App Store 的条款增加了 GPL 不允许的限制，因此除著作权人外，任何人都不能依据本许可证在 App Store 分发构建版本。

许可涵盖的是代码。Orihon 这个名称以及 [docs/brand](docs/brand) 中的 App 图标和字标用于标识本项目，如果你发布自己的构建版本，请使用其他名称和图标。

欢迎贡献。提交贡献即表示你同意以 [MIT 许可证](https://opensource.org/license/mit)授权该贡献，这样它才能收入本仓库，以及著作权人发布的任何构建版本，包括 App Store 上的版本。
