<p align="center">
  <img src="docs/brand/orihon-banner-white.png" alt="Orihon" width="820">
</p>

<p align="center">
  <a href="README.md">English</a> · <b>한국어</b> · <a href="README.ja.md">日本語</a> · <a href="README.zh-Hans.md">简体中文</a>
</p>

Orihon은 접는 iPhone인 iPhone Duo에 맞춰 만든 프라이빗 만화 리더입니다. 접으면 한 페이지가, 펼치면 힌지를 책의 가운데 접히는 선으로 삼아 두 페이지가 나란히 보입니다. 이미 가지고 있는 만화를 이미지 폴더 그대로 읽고, PDF·CBZ·EPUB 파일은 페이지가 담긴 폴더로 가져와 읽습니다.

**폴더를 잠그면** 암호화되어 파일 앱, Finder, iOS 검색, 백업 어디에서도 보이지 않습니다. 암호나 Touch ID, Face ID로 **잠금을 해제**해서 읽고, 앱을 벗어나는 순간 다시 잠깁니다. Orihon은 네트워크에 연결하지 않고, 계정이 없으며, 아무것도 수집하지 않습니다.

*오리혼*(折本)은 긴 종이 한 장을 접어 만드는 일본의 전통 책 형식입니다.

<p align="center">
  <img src="docs/screenshots/library.jpg" alt="펼친 화면의 보관함. 책이 표지로 보입니다" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/page-turn.gif" alt="두 페이지 펼침에서 페이지를 넘기는 모습" width="64%">
  &nbsp;
  <img src="docs/screenshots/page-turn-closed.gif" alt="접은 화면에서 한 페이지를 넘기는 모습" width="31%">
</p>

**상태:** 동작하는 프로토타입입니다. App Store에는 없고, Xcode로 직접 빌드해서 씁니다.

## 기능

**읽기**

- WebP, PNG, JPEG, AVIF, HEIC, GIF 이미지가 든 폴더를 파일 이름의 자연스러운 순서대로 읽습니다(`2.webp`가 `10.webp`보다 먼저).
- 접으면 한 페이지, 펼치면 두 페이지. 접었다 펴도 읽던 자리는 그대로입니다.
- 기본은 오른쪽에서 왼쪽으로 읽기이고 책마다 왼쪽에서 오른쪽으로 바꿀 수 있습니다. 표지를 한 장으로 따로 두는 옵션이 있어 양면 페이지가 종이책과 같게 맞습니다.
- 종이처럼 말리는 페이지 넘김, 두 손가락 확대와 두 번 탭 확대, 페이지 슬라이더, 한 권이 끝나면 다음 권으로 넘어가기.

**보관함**

- 폴더 구조를 그대로 보여 줍니다. 여러 권이 든 폴더는 표지가 겹쳐진 책꽂이로 보입니다. 격자 또는 목록으로 보고, 이름·날짜·최근 읽은 순으로 정렬합니다.
- 하위 폴더까지 찾는 검색, 최근 읽은 책, 즐겨찾기, 표지마다 표시되는 읽은 정도.
- 앱 안에서 선택, 이동, 삭제, 새 폴더를 지원해 큰 보관함도 휴대폰에서 정리할 수 있습니다.
- 넣는 방법은 두 가지입니다. Finder에서 폴더를 Orihon으로 끌어다 놓거나, 파일 앱에서 폴더와 만화 파일(PDF, CBZ, EPUB)을 가져옵니다.

**잠금**

- **잠그기:** 폴더를 길게 터치하고 **잠그기**를 선택합니다. 폴더가 암호화되고, 파일 앱, Finder, iOS 검색, 기기 백업 어디에서도 보이지 않게 됩니다.
- **잠금 해제:** 자물쇠 버튼을 누르고 암호를 입력합니다. 설정에서 켜 두면 Touch ID / Face ID로도 열 수 있습니다. 잠긴 책도 다른 책과 똑같이 열어서 읽습니다.
- **다시 잠김:** 앱을 벗어나는 순간 다시 잠깁니다. 잠겨 있는 동안에는 안에 무엇이 있는지 앱이 전혀 보여 주지 않습니다. 제목도, 개수도, 검색 결과도 나오지 않습니다.
- 잠긴 책은 잠금을 제거하지 않고도 폴더로 정리하거나 삭제할 수 있습니다. **잠금 제거**를 선택하면 폴더의 암호화가 풀려 보관함으로 돌아옵니다.

<p align="center">
  <img src="docs/screenshots/reader-spread.jpg" alt="펼친 화면의 두 페이지 보기" width="64%">
  &nbsp;
  <img src="docs/screenshots/reader-closed.jpg" alt="접은 화면의 한 페이지 보기" width="31%">
</p>

## 색상

기본값은 iPhone의 라이트·다크 모드를 따르며, 앱 고유의 미색 종이와 먹색 잉크로 그려집니다. 설정에서 열한 가지를 더 고를 수 있습니다. 밝은 계열은 흰색, 미색, 세피아, 분홍색, 쑥색, 하늘색이고 어두운 계열은 진회색, 먹색, 검은색, 남색, 진녹색입니다. 책을 읽는 화면의 바탕은 언제나 검은색입니다.

<p align="center">
  <img src="docs/screenshots/theme-picker.jpg" alt="설정의 열두 가지 색상 선택" width="820">
</p>

<p align="center">
  <img src="docs/screenshots/themes.jpg" alt="분홍색, 쑥색, 남색, 진녹색 테마의 보관함" width="820">
</p>

## 언어

앱은 한국어, 영어, 일본어, 중국어 간체, 중국어 번체를 지원하며 iPhone의 언어 설정을 따릅니다.

<p align="center">
  <img src="docs/screenshots/library-ko.jpg" alt="한국어 보관함" width="32%">
  <img src="docs/screenshots/library-ja.jpg" alt="일본어 보관함" width="32%">
  <img src="docs/screenshots/library-zh-Hans.jpg" alt="중국어 간체 보관함" width="32%">
</p>

## 만화를 휴대폰에 넣기

- **Mac에서:** iPhone을 연결하고 Finder에서 iPhone을 선택한 다음 **파일** 탭을 열어 폴더를 Orihon 위로 끌어다 놓습니다.
- **휴대폰에서:** Orihon의 설정에서 <b>파일에서 가져오기…</b>를 골라 다른 앱이나 iCloud Drive의 폴더, 또는 PDF·CBZ·EPUB 파일을 선택합니다. Orihon이 복사해 오며 원본은 그대로 남습니다. 만화 파일은 직접 고르든 고른 폴더 안에 있든 페이지가 담긴 폴더로 가져옵니다.

이미지가 들어 있는 폴더 하나가 책 한 권이고, 그런 폴더들이 든 폴더가 책꽂이입니다.

## 잠금에 대해

<p align="center">
  <img src="docs/screenshots/locked.jpg" alt="잠긴 책들. 잠금을 연 동안에만 보입니다" width="620">
</p>

폴더를 잠그면 안의 모든 파일을 AES-256-GCM으로 암호화합니다. 키는 암호와 그 iPhone의 키체인에 보관된 비밀 값이 모두 있어야 만들 수 있습니다. 암호화한 사본을 검증한 뒤에야 원본을 지웁니다. 암호화된 저장소는 Finder와 파일 앱이 볼 수 있는 폴더 밖에 있고 백업에서도 제외됩니다. 잠겨 있는 동안 앱은 그 안의 내용을 전혀 보여 주지 않습니다. 제목도, 개수도, 검색 결과도 없습니다.

막아 주는 것은 휴대폰을 뒤져 보는 사람, 휴대폰을 컴퓨터에 연결하는 사람, 백업을 읽는 사람입니다. 암호를 아는 사람과, 잠금이 열려 있는 동안 탈옥 등으로 뚫린 기기는 막지 못합니다. 감춰 주는 것은 Orihon이 가진 것이지, 휴대폰의 다른 부분이 이미 알고 있는 것이 아닙니다. 다른 앱에서 가져온 폴더는 그 앱에서 지우기 전까지 그대로 남아 있고, iOS가 그곳에서 쓰던 이름을 기억하고 있을 수 있습니다.

잠그기 전에 알아 둘 네 가지:

- **암호를 잊으면 복구할 수 없습니다.** 잠근 내용은 그대로 잃게 됩니다.
- **잠근 내용은 그 iPhone에만 있습니다.** 백업에 들어가지 않고 새 휴대폰으로 옮겨지지도 않습니다. 원본은 다른 곳에 보관하세요.
- **항상 같은 팀으로 서명하세요.** 잠근 폴더의 키는 앱을 서명한 개발자 팀에 속한 키체인에 보관됩니다. 무료 계정에서 유료 계정으로 옮기는 경우처럼 다른 팀으로 서명한 빌드는 이전 빌드가 잠근 내용을 열 수 없습니다. 팀을 바꾸기 전에 잠금을 제거하세요.
- **직접 서명한 빌드에서는 긴 암호를 쓰세요.** 암호를 틀릴 수 있는 횟수 제한은 탈옥하지 않은 휴대폰에 App Store나 TestFlight로 설치한 앱에서만 믿을 수 있습니다. 지금은 개발용 빌드밖에 없는데, 이 경우 휴대폰을 Mac과 페어링할 수 있는 사람은 횟수를 초기화할 수 있어 네 자리 암호는 전부 시도해 볼 수 있습니다.

아직 처리하지 못한 부분을 포함한 자세한 내용은 [docs/design.md](docs/design.md)(영문)에 있습니다.

## 빌드

Xcode 27.2 이상과 [XcodeGen](https://github.com/yonaskolb/XcodeGen)이 필요합니다. 앱은 iOS 27.1 이상에서 동작합니다.

```bash
brew install xcodegen
xcodegen generate
open Orihon.xcodeproj
```

자신의 iPhone에서 실행하려면 `project.yml` 옆에 `Signing.local.xcconfig` 파일을 만들어 자신의 개발자 팀과 자신만의 번들 식별자를 적습니다. 이 파일은 Git이 무시합니다.

```
DEVELOPMENT_TEAM = ABCDE12345
PRODUCT_BUNDLE_IDENTIFIER = com.example.orihon
```

번들 식별자는 자신의 것이어야 합니다. Apple이 식별자 하나를 한 팀에만 등록해 주기 때문입니다. 무료 Apple 계정으로 만든 빌드는 7일이 지나면 열리지 않습니다. 다시 빌드해서 휴대폰에 있는 앱 위에 그대로 설치하면 보관함과 잠금이 유지됩니다. 앱을 삭제하면 함께 지워집니다.

패키지 테스트는 Mac에서 실행합니다.

```bash
swift test --package-path Packages/OrihonCore
swift test --package-path Packages/OrihonVault
```

실제 만화 없이 시뮬레이터에서 써 보려면 가짜 보관함을 만들어(Pillow가 설치된 Python 필요) 그 폴더들을 앱의 Documents 폴더에 복사합니다.

```bash
python3 Scripts/make-sample-library.py SampleLibrary
```

## 구성

| 경로 | 내용 |
|---|---|
| `App/` | iOS 앱. SwiftUI로 만든 보관함과 잠금 화면, UIKit으로 만든 리더 |
| `Packages/OrihonCore/` | 보관함 탐색, 페이지 순서, 양면 배치, 이미지 디코딩, 폴더 작업 |
| `Packages/OrihonVault/` | 잠금 뒤의 암호화 저장소 |
| `docs/design.md` | 무엇을 왜 그렇게 정했는지 |

## 아직 없는 것

RAR과 7z 압축 파일(CBR, CB7)은 읽지 못합니다. PDF·CBZ·EPUB 파일을 Finder에서 Orihon으로 끌어다 놓으면 보이지 않으니 파일 앱에서 가져오세요. EPUB은 이미지만 가져오고 글은 가져오지 않습니다. 세로 스크롤(웹툰) 보기가 없고, 앱 안에서 암호를 바꾸는 기능도 아직 없습니다.

## 스크린샷에 대해

책 속 페이지는 David Revoy의 [Pepper&Carrot](https://www.peppercarrot.com)이며 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 라이선스입니다. 보관함 화면의 표지 그림은 각 작가와 출판사의 것으로, 보관함이 어떻게 보이는지 설명하기 위해서만 실었습니다. 이 프로젝트의 일부가 아니며 프로젝트 라이선스의 대상도 아닙니다. [docs/screenshots/CREDITS.md](docs/screenshots/CREDITS.md)를 참고하세요.

## 라이선스

Copyright © 2026 Chaeho Shin.

Orihon은 GNU 일반 공중 사용 허가서(GPL) 버전 3(`GPL-3.0-only`)에 따른 오픈 소스이며, 어떠한 보증도 없습니다. 전문은 [LICENSE](LICENSE)를 참고하세요.

직접 빌드해서 자신의 기기에 설치하고 원하는 대로 고쳐 쓸 수 있습니다. 고쳤든 그대로든 다른 사람에게 전달할 때는 같은 라이선스로 소스를 함께 제공해야 합니다. App Store의 약관은 GPL이 허용하지 않는 제한을 더하므로, 이 라이선스로는 저작권자가 아닌 사람이 App Store에서 빌드를 배포할 수 없습니다.

라이선스가 다루는 것은 코드입니다. Orihon이라는 이름과 [docs/brand](docs/brand)의 앱 아이콘, 워드마크는 이 프로젝트를 나타내는 것이므로, 직접 빌드한 앱을 배포할 때는 다른 이름과 아이콘을 써 주세요.

기여는 환영합니다. 기여를 보내면 그 내용을 [MIT 라이선스](https://opensource.org/license/mit)로 제공하는 데 동의하는 것으로 봅니다. 그래야 이 저장소에도, 저작권자가 App Store를 포함해 어디에 배포하는 빌드에도 넣을 수 있습니다.
