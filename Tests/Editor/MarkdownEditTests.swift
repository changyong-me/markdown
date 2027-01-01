import Foundation
import Testing

@testable import MarkdownApp

struct MarkdownEditTests {
  @Test(arguments: [
    ("- 우유", "- 우유\n- "),
    ("  + [x] 달걀 🥚", "  + [x] 달걀 🥚\n  + [ ] "),
    ("9. 물", "9. 물\n10. "),
    ("- 물\n\n\t2) 빵", "- 물\n\n\t2) 빵\n\t3) "),
    ("🧭\r\n\r\n* * *", "🧭\r\n\r\n* * *\r\n"),
    ("1. 물\r\n2. 빵", "1. 물\r\n2. 빵\r\n3. "),
    ("노트\r\n본문", "노트\r\n본문\r\n"),
    ("- 우유\n- ", "- 우유\n"),
    ("- [ ] ", ""),
    ("2) [X] 빵", "2) [X] 빵\n3) [ ] "),
    ("- [ ]", ""),
    ("> 3) [x] 물", "> 3) [x] 물\n> 4) [ ] "),
    ("> - [ ] ", "> "),
  ])
  func returnKey(source: String, expected: String) throws {
    let caret = NSRange(location: source.utf16.count, length: 0)
    let edit = try #require(
      MarkdownEdit.lineBreak(in: source, selection: caret, style: MarkdownStyle(source: source)))
    #expect(edit.applied(to: source) == expected)
    #expect(edit.selection == NSRange(location: expected.utf16.count, length: 0))
  }

  @Test(arguments: [
    "문장 - 물", "1.0", "---", "- - -", "* * *", "  - - -  ", "\t2) 빵", "```\n- 우유", "1. ```swift",
    "- > ```",
  ])
  func keepsDefaultReturnInCodeAndOutsideLists(source: String) {
    let end = NSRange(location: source.utf16.count, length: 0)
    #expect(
      MarkdownEdit.lineBreak(in: source, selection: end, style: MarkdownStyle(source: source))
        == nil)
  }

  @Test
  func keepsDefaultReturnWhenReplacingText() {
    let item = "- 우유"
    #expect(
      MarkdownEdit.lineBreak(
        in: item, selection: NSRange(2..<4), style: MarkdownStyle(source: item)) == nil)
  }

  @Test
  func togglesBoldAndPreservesUnicodeSelection() {
    let original = "한글 🧑‍💻 문서"
    let range = (original as NSString).range(of: "🧑‍💻")
    let bold = MarkdownEdit.apply(.surround("**"), to: original, selection: range)
    let result = bold.applied(to: original)
    #expect(result == "한글 **🧑‍💻** 문서")
    #expect((result as NSString).substring(with: bold.selection) == "🧑‍💻")
    let plain = MarkdownEdit.apply(.surround("**"), to: result, selection: bold.selection)
    #expect(plain.applied(to: result) == original)
    #expect(plain.selection == range)
  }

  @Test
  func italicTogglesIndependentlyInsideBoldText() {
    let bold = "**중요**"
    let range = (bold as NSString).range(of: "중요")
    let italic = MarkdownEdit.apply(.surround("*"), to: bold, selection: range)
    let both = italic.applied(to: bold)
    #expect(both == "***중요***")
    let undo = MarkdownEdit.apply(.surround("*"), to: both, selection: italic.selection)
    #expect(undo.applied(to: both) == bold)
    #expect(undo.selection == range)
  }

  @Test
  func changesOnlySelectedLines() {
    let source = "앞\r\n  - 한글\r\n끝\r\n뒤"
    let selected = (source as NSString).range(of: "한글\r\n끝")
    let edit = MarkdownEdit.apply(.lines(.checklist), to: source, selection: selected)
    #expect(edit.applied(to: source) == "앞\r\n  - [ ] 한글\r\n- [ ] 끝\r\n뒤")
  }

  @Test(arguments: [
    (MarkdownEdit.LineFormat.checklist, "1. [x] 달걀", "1. 달걀"),
    (MarkdownEdit.LineFormat.checklist, "2) [X] 빵", "2) 빵"),
    (MarkdownEdit.LineFormat.checklist, "- [ ]", "- "),
    (
      MarkdownEdit.LineFormat.checklist, "1. [x] 달걀\r\n2) [X] 빵\r\n물",
      "1. [x] 달걀\r\n2) [X] 빵\r\n- [ ] 물"
    ),
    (MarkdownEdit.LineFormat.numbered, "1. 사과\n2. 우유", "사과\n우유"),
    (MarkdownEdit.LineFormat.numbered, "사과\n우유", "1. 사과\n2. 우유"),
    (MarkdownEdit.LineFormat.checklist, "- [x] 달걀\n- [ ] 물", "- 달걀\n- 물"),
    (MarkdownEdit.LineFormat.checklist, "- [x] 달걀\n물", "- [x] 달걀\n- [ ] 물"),
    (MarkdownEdit.LineFormat.heading(.h1), "# 제목", "제목"),
    (MarkdownEdit.LineFormat.quote, "## 제목", "> ## 제목"),
    (MarkdownEdit.LineFormat.numbered, "- [x] 완료", "1. [x] 완료"),
    (MarkdownEdit.LineFormat.bullet, "1. [X] 완료", "- [X] 완료"),
    (MarkdownEdit.LineFormat.checklist, "3) 물", "3) [ ] 물"),
    (MarkdownEdit.LineFormat.quote, "> ## 제목", "## 제목"),
    (MarkdownEdit.LineFormat.body, "> ## 제목", "> 제목"),
    (MarkdownEdit.LineFormat.heading(.h6), "> ## 제목", "> ###### 제목"),
    (MarkdownEdit.LineFormat.indent, "> - [x] 물", ">   - [x] 물"),
    (MarkdownEdit.LineFormat.outdent, ">   - [x] 물", "> - [x] 물"),
    (MarkdownEdit.LineFormat.bullet, "- 사과\n* 우유", "사과\n우유"),
  ])
  func togglesOneFormatAcrossTheSelection(
    format: MarkdownEdit.LineFormat, source: String, expected: String
  ) {
    let edit = MarkdownEdit.apply(
      .lines(format), to: source, selection: NSRange(0..<source.utf16.count))
    #expect(edit.applied(to: source) == expected)
    #expect(edit.selection == NSRange(0..<expected.utf16.count))
  }

  @Test
  func changingPrefixesKeepsTheSelectedText() {
    let source = "앞\r\n> 2) [X] 빵 🥖"
    let selected = (source as NSString).range(of: "빵 🥖")
    let edit = MarkdownEdit.apply(.lines(.checklist), to: source, selection: selected)
    let result = edit.applied(to: source)
    #expect(result == "앞\r\n> 2) 빵 🥖")
    #expect((result as NSString).substring(with: edit.selection) == "빵 🥖")
  }

  @Test
  func positionsCaretInsideLink() {
    let text = "🌙"
    let link = MarkdownEdit.apply(.link, to: text, selection: NSRange(0..<text.utf16.count))
    #expect(link.applied(to: text) == "[🌙]()")
    #expect(link.selection == NSRange(location: 5, length: 0))
  }
}

extension MarkdownEdit {
  fileprivate func applied(to source: String) -> String {
    (source as NSString).replacingCharacters(in: range, with: replacement)
  }
}
