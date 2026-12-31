# Markdown

아이폰 파일 앱에 있는 `.md`와 `.markdown` 문서를 읽고 고칩니다. 제목과 강조, 링크, 인용, 목록, 체크리스트, 표, 코드에 서식을 입히면서 원문의 기호를 그대로 보여 줍니다.

<p>
  <img src="docs/reading.png" width="292" alt="한글 제목과 체크리스트가 보이는 마크다운 문서">
  <img src="docs/formatting.png" width="292" alt="다크 모드에서 한글 키보드 위의 서식 메뉴를 연 모습">
</p>

## 문서 열기

파일 앱에서 문서를 엽니다. 미리보기가 뜨면 아래의 **Markdown**을 누릅니다. 앱 안에서는 문서 브라우저에서 파일을 선택하거나 **+**로 새 문서를 만들 수 있습니다.

- 본문을 탭하면 편집을 시작합니다. 키보드 위의 서식 메뉴로 제목이나 강조를 넣고, 체크리스트 버튼으로 할 일을 표시합니다.
- 목록 끝에서 줄을 바꾸면 다음 항목이 생깁니다. 빈 항목에서 한 번 더 누르면 목록이 끝납니다.
- 상단의 **더 보기**에서 목차, 찾기 및 대치, 파일 공유를 사용합니다. 목차는 문서에 제목이 있을 때 표시됩니다.

쓰기 가능한 파일은 열었던 위치에 자동으로 저장합니다. 다른 앱이 복사본으로 전달한 파일은 가져온 사본을 편집합니다. UTF-8 문서를 지원하며 저장할 때 줄 끝 공백이나 개행을 일괄 정리하지 않습니다. 이미지 경로는 원문으로 표시하며 이미지를 불러오지 않습니다.

## 빌드와 테스트

Xcode 27.3에서 `Markdown.xcodeproj`를 열고 **Markdown** 스킴과 iPhone 시뮬레이터를 선택합니다. 지원 대상은 iOS 26 이상입니다. 실제 기기에 설치하려면 **MarkdownApp → Signing & Capabilities**에서 개발 팀을 선택합니다.

아래 명령은 iPhone 18 Pro 시뮬레이터에서 단위 테스트와 UI 테스트를 실행합니다. 다른 기기에서는 설치된 시뮬레이터 이름으로 바꿉니다. UI 테스트는 시뮬레이터에 새 테스트 문서를 만듭니다.

```sh
xcrun swift-format lint --strict --recursive App Tests UITests
xcodebuild test -project Markdown.xcodeproj -scheme Markdown \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -parallel-testing-enabled NO
```

한글 조합이나 서식 갱신을 변경했다면 **굵게**를 누르고 두벌식 키보드로 ㅎ·ㅏ·ㄴ·ㄱ·ㅡ·ㄹ을 차례로 입력한 뒤, 키보드를 닫아도 `**한글**`의 기호와 굵기가 유지되는지 확인합니다.
