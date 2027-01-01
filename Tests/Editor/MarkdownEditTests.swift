import Foundation
import Markdown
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
    ("노트\r본문", "노트\r본문\r"),
    ("1. 물\r2. 빵", "1. 물\r2. 빵\r3. "),
    ("- 우유\n- ", "- 우유\n"),
    ("- [ ] ", ""),
    ("2) [X] 빵", "2) [X] 빵\n3) [ ] "),
    ("- [ ]", ""),
    ("> 3) [x] 물", "> 3) [x] 물\n> 4) [ ] "),
    ("> - [ ] ", "> "),
    ("- > ## 제목", "- > ## 제목\n- "),
    ("> - ## 제목", "> - ## 제목\n> - "),
    ("- > 2) ## 제목", "- > 2) ## 제목\n- > 3) "),
    ("- > 2) [X] 완료", "- > 2) [X] 완료\n- > 3) [ ] "),
    ("- > 2) [ ] ", "- > "),
    ("- > - > ## 제목", "- > - > ## 제목\n- > - "),
    ("🧭\r\n\r\n> + 2) [x] 완료", "🧭\r\n\r\n> + 2) [x] 완료\r\n> + 3) [ ] "),
  ])
  func returnKey(source: String, expected: String) throws {
    let caret = NSRange(location: source.utf16.count, length: 0)
    let edit = try #require(
      MarkdownEdit.Context(document: MarkdownSource(source), selection: caret).lineBreak())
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
      MarkdownEdit.Context(document: MarkdownSource(source), selection: end).lineBreak()
        == nil)
  }

  @Test
  func keepsDefaultReturnWhenReplacingText() {
    let item = "- 우유"
    #expect(
      MarkdownEdit.Context(document: MarkdownSource(item), selection: NSRange(2..<4)).lineBreak()
        == nil)
  }

  @Test
  func togglesBoldAndPreservesUnicodeSelection() throws {
    let original = "한글 🧑‍💻 문서"
    let range = (original as NSString).range(of: "🧑‍💻")
    let bold = try #require(
      MarkdownEdit.Context(document: MarkdownSource(original), selection: range).edit(
        .surround(.bold)))
    let result = bold.applied(to: original)
    #expect(result == "한글 **🧑‍💻** 문서")
    #expect((result as NSString).substring(with: bold.selection) == "🧑‍💻")
    let plain = try #require(
      MarkdownEdit.Context(document: MarkdownSource(result), selection: bold.selection).edit(
        .surround(.bold)))
    #expect(plain.applied(to: result) == original)
    #expect(plain.selection == range)
  }

  @Test
  func italicTogglesIndependentlyInsideBoldText() throws {
    let bold = "**중요**"
    let range = (bold as NSString).range(of: "중요")
    let italic = try #require(
      MarkdownEdit.Context(document: MarkdownSource(bold), selection: range).edit(
        .surround(.italic)))
    let both = italic.applied(to: bold)
    #expect(both == "***중요***")
    let undo = try #require(
      MarkdownEdit.Context(document: MarkdownSource(both), selection: italic.selection).edit(
        .surround(.italic)))
    #expect(undo.applied(to: both) == bold)
    #expect(undo.selection == range)
  }

  @Test
  func changesOnlySelectedLines() throws {
    let source = "앞\r\n  - 한글\r\n끝\r\n뒤"
    let selected = (source as NSString).range(of: "한글\r\n끝")
    let edit = try #require(
      MarkdownEdit.Context(document: MarkdownSource(source), selection: selected).edit(
        .lines(.checklist)))
    #expect(edit.applied(to: source) == "앞\r\n  - [ ] 한글\r\n- [ ] 끝\r\n뒤")
  }

  @Test(arguments: [
    (MarkdownEdit.InlineMark.bold, "__내용__"),
    (MarkdownEdit.InlineMark.italic, "_내용_"),
    (MarkdownEdit.InlineMark.strikethrough, "~내용~"),
    (MarkdownEdit.InlineMark.strikethrough, "~~내용~~"),
    (MarkdownEdit.InlineMark.inlineCode, "`` 내용 ``"),
  ])
  func removesTheOriginalDelimiters(mark: MarkdownEdit.InlineMark, source: String) throws {
    let selection = (source as NSString).range(of: "내용")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.surround(mark)))
    let edit = try #require(context.edit(.surround(mark)))
    #expect(edit.applied(to: source) == "내용")
    #expect(edit.selection == NSRange(0..<2))
  }

  @Test(arguments: [
    (MarkdownEdit.LineFormat.checklist, "1. [x] 달걀", "1. 달걀"),
    (MarkdownEdit.LineFormat.checklist, "2) [X] 빵", "2) 빵"),
    (MarkdownEdit.LineFormat.checklist, "- [ ]", "- "),
    (MarkdownEdit.LineFormat.checklist, "-", "- [ ] "),
    (MarkdownEdit.LineFormat.checklist, "> - 본문", "> - [ ] 본문"),
    (MarkdownEdit.LineFormat.heading(.h2), "2)", "2) ## "),
    (MarkdownEdit.LineFormat.checklist, "- > 2) [X] 완료", "- > 2) 완료"),
    (MarkdownEdit.LineFormat.numbered, "- > 2) [X] 완료", "- > [X] 완료"),
    (MarkdownEdit.LineFormat.bullet, "- > 2) [X] 완료", "- > - [X] 완료"),
    (MarkdownEdit.LineFormat.quote, "> > ## 제목", "> ## 제목"),
    (MarkdownEdit.LineFormat.quote, "- > - > ## 제목", "- - > ## 제목"),
    (MarkdownEdit.LineFormat.quote, "> 첫째\n이어서", "첫째\n이어서"),
    (MarkdownEdit.LineFormat.body, "- > - > ## 제목", "- > - > 제목"),
    (MarkdownEdit.LineFormat.heading(.h3), "- > - > 제목", "- > - > ### 제목"),
    (MarkdownEdit.LineFormat.body, "## 제목\\#", "제목\\#"),
    (MarkdownEdit.LineFormat.body, "## ###", ""),
    (MarkdownEdit.LineFormat.body, "## 제목 ##\r\n> ## 본문 ###", "제목\r\n> 본문"),
    (MarkdownEdit.LineFormat.heading(.h3), "##  제목 ###  ", "###  제목 ###  "),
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
    (MarkdownEdit.LineFormat.outdent, ">   - [x] 물", "> - [x] 물"),
    (MarkdownEdit.LineFormat.bullet, "- 사과\n* 우유", "사과\n우유"),
    (MarkdownEdit.LineFormat.bullet, "일정\n2027. 1. 1.\n1. 사과", "- 일정\n- 2027. 1. 1.\n- 사과"),
  ])
  func togglesOneFormatAcrossTheSelection(
    format: MarkdownEdit.LineFormat, source: String, expected: String
  ) throws {
    let edit = try #require(
      MarkdownEdit.Context(
        document: MarkdownSource(source), selection: NSRange(0..<source.utf16.count)
      ).edit(
        .lines(format)))
    #expect(edit.applied(to: source) == expected)
    #expect(edit.selection == NSRange(0..<expected.utf16.count))
  }

  @Test(arguments: [
    (MarkdownEdit.LineFormat.bullet, "- > ", "- ", "> ", "1. > "),
    (MarkdownEdit.LineFormat.bullet, "> - ", "- ", "> ", "> 1. "),
    (MarkdownEdit.LineFormat.numbered, "- > 2) ", "- 2) ", "- > ", "- > - "),
  ])
  func editsEachBlockAtItsOwnMarker(
    list: MarkdownEdit.LineFormat, prefix: String, unquoted: String, unlisted: String,
    converted: String
  ) throws {
    let title = "제목 🧑‍💻"
    let source = "앞🍐\r\n\r\n" + prefix + "## " + title
    let selection = (source as NSString).range(of: title)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.lines(.heading(.h2))))
    #expect(!context.isActive(.lines(.body)))
    #expect(context.isActive(.lines(.quote)))
    #expect(context.isActive(.lines(list)))
    #expect(!context.canApply(.lines(.checklist)))
    let cases: [(MarkdownEdit.LineFormat, String)] = [
      (.body, prefix), (.heading(.h2), prefix), (.heading(.h3), prefix + "### "),
      (.quote, unquoted + "## "), (list, unlisted + "## "),
      (list == .bullet ? .numbered : .bullet, converted + "## "),
    ]
    for (format, expected) in cases {
      let edit = try #require(context.edit(.lines(format)))
      let result = "앞🍐\r\n\r\n" + expected + title
      #expect(edit.applied(to: source) == result)
      #expect(edit.selection == (result as NSString).range(of: title))
    }
  }

  @Test(arguments: ["제목 🥖", "제목 #해시", "제목 \\#", "제목 **굵게**"])
  func removesOnlyHeadingDelimiters(title: String) throws {
    let source = "> - ## " + title + " ###  "
    let selection = (source as NSString).range(of: title)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    let body = try #require(context.edit(.lines(.body)))
    let expected = "> - " + title + "  "
    #expect(body.applied(to: source) == expected)
    #expect(body.selection == (expected as NSString).range(of: title))
  }

  @Test
  func lazyQuoteContinuationDoesNotEditAnUnselectedMarker() {
    let source = "> 첫째\n이어서"
    let selection = (source as NSString).range(of: "이어서")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.lines(.quote)))
    #expect(!context.canApply(.lines(.quote)))
    #expect(context.edit(.lines(.quote)) == nil)
  }

  @Test
  func lineSeparatorInProseDoesNotStartAnotherMarkdownBlock() throws {
    let source = "앞\u{2028}## 제목"
    let selected = (source as NSString).range(of: "제목")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selected)
    #expect(context.isActive(.lines(.body)))
    #expect(!context.isActive(.lines(.heading(.h2))))
    let edit = try #require(context.edit(.lines(.quote)))
    #expect(edit.applied(to: source) == "> " + source)
  }

  @Test
  func keepsListLikeTextOutsideListItems() throws {
    let source = "일정\n2027. 1. 1."
    let date = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(3..<3))
    #expect(!date.isActive(.lines(.numbered)))
    let numbered = try #require(date.edit(.lines(.numbered)))
    #expect(numbered.applied(to: source) == "일정\n1. 2027. 1. 1.")

    let rule = MarkdownEdit.Context(document: MarkdownSource("* * *"), selection: NSRange(0..<0))
    #expect(!rule.isActive(.lines(.bullet)))
    #expect(rule.edit(.lines(.bullet))?.replacement == "- * * *")
  }

  @Test
  func changingPrefixesKeepsTheSelectedText() throws {
    let source = "앞\r\n> 2) [X] 빵 🥖"
    let selected = (source as NSString).range(of: "빵 🥖")
    let edit = try #require(
      MarkdownEdit.Context(document: MarkdownSource(source), selection: selected).edit(
        .lines(.checklist)))
    let result = edit.applied(to: source)
    #expect(result == "앞\r\n> 2) 빵 🥖")
    #expect((result as NSString).substring(with: edit.selection) == "빵 🥖")
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func editsSetextHeadingAsOneBlock(newline: String) throws {
    let title = "**제목 🧑‍💻**"
    let source = [title, "---", "본문"].joined(separator: newline)
    let selection = (source as NSString).range(of: "🧑‍💻")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.lines(.heading(.h2))))
    #expect(!context.isActive(.lines(.body)))
    #expect(!context.canApply(.lines(.checklist)))
    let body = try #require(context.edit(.lines(.body)))
    #expect(body.applied(to: source) == title + newline + "본문")
    #expect(body.selection == selection)
    let quote = try #require(context.edit(.lines(.quote)))
    let quoted = quote.applied(to: source)
    #expect(quoted == ["> " + title, "> ---", "본문"].joined(separator: newline))
    #expect(quote.selection == (quoted as NSString).range(of: "🧑‍💻"))

    let underline = (quoted as NSString).range(of: "---")
    let inside = MarkdownEdit.Context(document: MarkdownSource(quoted), selection: underline)
    #expect(inside.isActive(.lines(.heading(.h2))))
    #expect(inside.isActive(.lines(.quote)))
    let unquote = try #require(inside.edit(.lines(.quote)))
    #expect(unquote.applied(to: quoted) == source)
    #expect(unquote.selection == (source as NSString).range(of: "---"))
    let heading = try #require(inside.edit(.lines(.heading(.h3))))
    let line = "> ### " + title
    #expect(heading.applied(to: quoted) == line + newline + "본문")
    #expect(heading.selection == NSRange(location: line.utf16.count, length: 0))
  }

  @Test
  func editingSetextInsideAQuotedListKeepsBothContainers() throws {
    let source = "- > 물 🧊\r\n  > ===\r\n뒤"
    let selected = (source as NSString).range(of: "🧊")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selected)
    #expect(context.isActive(.lines(.heading(.h1))))
    #expect(context.isActive(.lines(.quote)))
    let edit = try #require(context.edit(.lines(.heading(.h4))))
    let result = "- > #### 물 🧊\r\n뒤"
    #expect(edit.applied(to: source) == result)
    #expect(edit.selection == (result as NSString).range(of: "🧊"))
    let unquoted = try #require(context.edit(.lines(.quote)))
    #expect(unquoted.applied(to: source) == "- 물 🧊\r\n  ===\r\n뒤")
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func editsOnlyTheSetextTitleAfterALinkDefinition(newline: String) throws {
    let prefix = "[foo]: /url" + newline
    let suffix = newline + "[foo]" + newline
    let source = prefix + "bar" + newline + "===" + suffix
    let document = MarkdownSource(source)
    let definition = MarkdownEdit.Context(document: document, selection: NSRange(0..<0))
    #expect(definition.isActive(.lines(.body)))
    #expect(!definition.isActive(.lines(.heading(.h1))))
    #expect(definition.edit(.lines(.body))?.applied(to: source) == source)

    let caret = NSRange(location: prefix.utf16.count + 1, length: 0)
    let title = MarkdownEdit.Context(document: document, selection: caret)
    #expect(title.isActive(.lines(.heading(.h1))))
    let body = try #require(title.edit(.lines(.body)))
    #expect(body.applied(to: source) == prefix + "bar" + suffix)
    #expect(body.selection == caret)
    let toggle = try #require(title.edit(.lines(.heading(.h1))))
    #expect(toggle.applied(to: source) == prefix + "bar" + suffix)
    let atx = try #require(title.edit(.lines(.heading(.h4))))
    #expect(atx.applied(to: source) == prefix + "#### bar" + suffix)
    #expect(atx.selection == NSRange(location: caret.location + 5, length: 0))
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func alignsQuotedSetextInlinesAndKeepsTheNextRule(newline: String) throws {
    let prefix = ["> [a]: /one", "> [b]: /two", "> 첫째  ", ""].joined(separator: newline)
    let title = "> **둘째 🧑‍💻**"
    let suffix = ["", "> - - -", "> 본문"].joined(separator: newline)
    let source = prefix + title + newline + "> ---" + suffix
    let selection = (source as NSString).range(of: "🧑‍💻")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.lines(.heading(.h2))))
    #expect(context.isActive(.surround(.bold)))
    #expect(!context.canApply(.lines(.heading(.h3))))
    let body = try #require(context.edit(.lines(.body)))
    #expect(body.applied(to: source) == prefix + title + suffix)
    #expect(body.selection == selection)
    let changed = try #require(context.edit(.lines(.heading(.h1))))
    #expect(changed.applied(to: source) == prefix + title + newline + "> ===" + suffix)
    let plain = try #require(context.edit(.surround(.bold)))
    #expect(plain.applied(to: source) == prefix + "> 둘째 🧑‍💻" + newline + "> ---" + suffix)
  }

  @Test(arguments: ["", "[a]: b\n"])
  func changingSetextLevelKeepsTheAdjacentThematicBreak(prefix: String) throws {
    let source = prefix + "제목\n---\n---"
    let selection = (source as NSString).range(of: "제목")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    let changed = try #require(context.edit(.lines(.heading(.h1))))
    #expect(changed.applied(to: source) == prefix + "제목\n===\n---")
    #expect(changed.selection == selection)
  }

  @Test
  func preservesMultilineSetextTitleAndAvoidsMixedEdits() throws {
    let source = "> 첫째\n> 둘째\n> ===\n본문"
    let selection = (source as NSString).range(of: "둘째")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.lines(.heading(.h1))))
    let heading = try #require(context.edit(.lines(.heading(.h2))))
    #expect(heading.applied(to: source) == "> 첫째\n> 둘째\n> ---\n본문")
    #expect(heading.selection == selection)
    #expect(!context.canApply(.lines(.heading(.h3))))
    let mixed = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: NSRange(0..<source.utf16.count))
    #expect(mixed.edit(.lines(.body)) == nil)
  }

  @Test
  func leavesStandaloneThematicBreakOutsideHeading() throws {
    let source = "제목\n\n---\n본문"
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(0..<0))
    #expect(context.isActive(.lines(.body)))
    let heading = try #require(context.edit(.lines(.heading(.h1))))
    #expect(heading.applied(to: source) == "# 제목\n\n---\n본문")
  }

  @Test
  func removesFormattingAtAnInsertionPointInsideASpan() throws {
    let source = "앞 🥐 **중요**"
    let range = (source as NSString).range(of: "요")
    let caret = NSRange(location: range.location, length: 0)
    let edit = try #require(
      MarkdownEdit.Context(document: MarkdownSource(source), selection: caret).edit(
        .surround(.bold)))
    #expect(edit.applied(to: source) == "앞 🥐 중요")
    #expect(edit.selection == NSRange(location: caret.location - 2, length: 0))
  }

  @Test(arguments: [
    (MarkdownEdit.Command.lines(.checklist), "- [ ] "),
    (MarkdownEdit.Command.lines(.heading(.h4)), "#### "),
    (MarkdownEdit.Command.surround(.bold), "****"),
    (MarkdownEdit.Command.surround(.strikethrough), "~~"),
    (MarkdownEdit.Command.surround(.italic), "**"),
    (MarkdownEdit.Command.surround(.inlineCode), "``"),
    (MarkdownEdit.Command.codeBlock, "```\n\n```"),
  ])
  func startsFormattingOnAnEmptyLine(command: MarkdownEdit.Command, expected: String) throws {
    let context = MarkdownEdit.Context(document: MarkdownSource(""), selection: NSRange(0..<0))
    let edit = try #require(context.edit(command))
    #expect(edit.replacement == expected)
    let after = MarkdownEdit.Context(document: MarkdownSource(expected), selection: edit.selection)
    #expect(after.isActive(command))
    #expect(after.canApply(command))
    let undo = try #require(after.edit(command))
    #expect(undo.applied(to: expected) == (command == .lines(.checklist) ? "- " : ""))
  }

  @Test
  func emptyStrikethroughBeforeTextDoesNotOpenACodeFence() throws {
    let source = "제목\n본문"
    let command = MarkdownEdit.Command.surround(.strikethrough)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(0..<0))
    let edit = try #require(context.edit(command))
    let result = edit.applied(to: source)
    #expect(result == "~~제목\n본문")
    #expect(edit.selection == NSRange(1..<1))
    let after = MarkdownEdit.Context(document: MarkdownSource(result), selection: edit.selection)
    #expect(after.isActive(command))
    #expect(after.edit(command)?.applied(to: result) == source)
    let end = NSRange(location: result.utf16.count, length: 0)
    #expect(
      !MarkdownEdit.Context(document: MarkdownSource(result), selection: end).isActive(.codeBlock))
  }

  @Test
  func nestedMenuStateReflectsBothIndependentChoices() {
    let title = MarkdownEdit.Context(document: MarkdownSource("> ## 한글"), selection: NSRange(6..<6))
    #expect(title.isActive(.lines(.heading(.h2))))
    #expect(title.isActive(.lines(.quote)))
    #expect(!title.isActive(.lines(.body)))
    #expect(!title.canApply(.lines(.checklist)))
    let task = MarkdownEdit.Context(
      document: MarkdownSource("1. [x] 할 일"), selection: NSRange(8..<8))
    #expect(task.isActive(.lines(.numbered)))
    #expect(task.isActive(.lines(.checklist)))
    #expect(!task.canApply(.lines(.heading(.h2))))
  }

  @Test(arguments: ["- > [x] 완료", "- > 본문"])
  func checklistPreservesAQuoteInsideAListItem(source: String) {
    let end = NSRange(location: source.utf16.count, length: 0)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: end)
    #expect(!context.canApply(.lines(.checklist)))
    #expect(context.edit(.lines(.checklist)) == nil)
  }

  @Test(arguments: [
    ("1. 물\n2. [x] 빵", "1. 물\n   1. [x] 빵"),
    ("1.\n2. 빵", "1.\n   1. 빵"),
    ("-\n- 빵", "-\n  - 빵"),
    ("-    \n- 빵", "-    \n  - 빵"),
    ("-     물\n- 빵", "-     물\n  - 빵"),
    ("-\t물\n- 빵", "-\t물\n    - 빵"),
    ("> -\t물\n> - 빵", "> -\t물\n>   - 빵"),
    ("- 물\n- 빵", "- 물\n  - 빵"),
    ("> - 물\n> - 빵", "> - 물\n>   - 빵"),
    ("- > 1. 물\r\n  > 2. 빵", "- > 1. 물\r\n  >    1. 빵"),
    ("- 1. 물\n  2. 빵", "- 1. 물\n     1. 빵"),
  ])
  func indentationCreatesARealNestedItem(source: String, nested: String) throws {
    let end = NSRange(location: source.utf16.count, length: 0)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: end)
    let edit = try #require(context.edit(.lines(.indent)))
    let result = edit.applied(to: source)
    try #require(result == nested)
    #expect(edit.selection == NSRange(location: result.utf16.count, length: 0))
    let after = MarkdownEdit.Context(document: MarkdownSource(result), selection: edit.selection)
    #expect(!after.canApply(.lines(.indent)))
    let undo = try #require(after.edit(.lines(.outdent)))
    #expect(undo.applied(to: result) == source)
    #expect(undo.selection == end)
  }

  @Test(arguments: ["", "본문", "1. 첫 항목", "- 첫 항목"])
  func indentNeedsAPreviousListItem(source: String) {
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(0..<0))
    #expect(!context.canApply(.lines(.indent)))
    #expect(context.edit(.lines(.indent)) == nil)
  }

  @Test(arguments: ["```swift\n# 제목", "```swift\n", "    # 제목", "~~~\n**굵게**"])
  func excludesMarkdownInsideCode(source: String) {
    let caret = NSRange(location: source.utf16.count, length: 0)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: caret)
    #expect(context.isActive(.codeBlock))
    #expect(!context.canApply(.codeBlock))
    #expect(!context.isActive(.lines(.heading(.h1))))
    #expect(!context.canApply(.surround(.bold)))
    #expect(context.edit(.link) == nil)
  }

  @Test
  func protectsTheLeadingIndentOfACodeBlock() {
    let caret = NSRange(1..<1)
    let code = MarkdownEdit.Context(document: MarkdownSource("    # 제목"), selection: caret)
    #expect(code.isActive(.codeBlock))
    #expect(!code.canApply(.codeBlock))
    #expect(!code.isActive(.lines(.heading(.h1))))
    #expect(!code.canApply(.lines(.body)))
    #expect(code.edit(.lines(.body)) == nil)
    let title = MarkdownEdit.Context(document: MarkdownSource("   # 제목"), selection: caret)
    #expect(title.edit(.lines(.body))?.replacement == "   제목")
  }

  @Test
  func keepsBackticksIntactWhenTheCaretSplitsADelimiter() {
    let source = "``함수`값``"
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(1..<1))
    #expect(!context.isActive(.surround(.inlineCode)))
    #expect(context.edit(.surround(.inlineCode)) == nil)
  }

  @Test(arguments: ["앞`코", "드`뒤", "`코드", "코드`"])
  func cannotSplitAnInlineCodeSpan(selected: String) {
    let source = "앞`코드`뒤"
    let selection = (source as NSString).range(of: selected)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    for command in [MarkdownEdit.Command.surround(.bold), .surround(.inlineCode), .link, .image] {
      #expect(!context.canApply(command))
      #expect(context.edit(command) == nil)
    }
  }

  @Test(arguments: [
    ("앞", "**앞**`코드`뒤"),
    ("뒤", "앞`코드`**뒤**"),
    ("`코드`", "앞**`코드`**뒤"),
    ("앞`코드`뒤", "**앞`코드`뒤**"),
  ])
  func formatsBesideOrAroundWholeCodeSpans(selected: String, expected: String) throws {
    let source = "앞`코드`뒤"
    let selection = (source as NSString).range(of: selected)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    let edit = try #require(context.edit(.surround(.bold)))
    #expect(edit.applied(to: source) == expected)
  }

  @Test(arguments: ["앞", "뒤"])
  func cannotMergeBackticksWithAnAdjacentSpan(selected: String) {
    let source = "앞`코드`뒤"
    let selection = (source as NSString).range(of: selected)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(!context.canApply(.surround(.inlineCode)))
    #expect(context.edit(.surround(.inlineCode)) == nil)
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func removingNestedFencesPreservesEachQuotePrefixOnce(newline: String) throws {
    let source = ["> > ```swift", "> > 코드", "> > 계속", "> > ```"].joined(separator: newline)
    let selected = (source as NSString).range(of: "코드")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selected)
    let edit = try #require(context.edit(.codeBlock))
    let result = edit.applied(to: source)
    #expect(result == "> > 코드" + newline + "> > 계속")
    #expect((result as NSString).substring(with: edit.selection) == "코드")
  }

  @Test
  func wrapsCodeWithSafeDelimitersAndUnwrapsFromTheCaret() throws {
    let source = "앞\r\n함수`값"
    let range = (source as NSString).range(of: "함수`값")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: range)
    let inline = try #require(context.edit(.surround(.inlineCode)))
    #expect(inline.applied(to: source) == "앞\r\n``함수`값``")
    let caret = NSRange(location: inline.selection.location + 1, length: 0)
    let inCode = MarkdownEdit.Context(
      document: MarkdownSource(inline.applied(to: source)), selection: caret)
    #expect(inCode.isActive(.surround(.inlineCode)))
    #expect(!inCode.canApply(.surround(.italic)))
    #expect(inCode.edit(.surround(.inlineCode))?.replacement == "함수`값")
    let block = try #require(context.edit(.codeBlock))
    let wrapped = block.applied(to: source)
    #expect(wrapped == "앞\r\n```\r\n함수`값\r\n```")
    let code = MarkdownEdit.Context(document: MarkdownSource(wrapped), selection: block.selection)
    let unwrapped = try #require(code.edit(.codeBlock))
    #expect(unwrapped.applied(to: wrapped) == source)
    #expect(unwrapped.selection == range)
  }

  @Test
  func separatesThematicBreakFromThePrecedingParagraph() throws {
    let source = "제목 아님\r\n"
    let end = NSRange(location: source.utf16.count, length: 0)
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: end)
    let edit = try #require(context.edit(.thematicBreak))
    #expect(edit.applied(to: source) == "제목 아님\r\n\r\n---\r\n\r\n")
  }

  @Test
  func selectingTheFirstOfTwoAdjacentLinksCannotCreateANestedLink() throws {
    let source = "앞[첫째](a)[둘째](b)"
    let first = (source as NSString).range(of: "[첫째](a)")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: first)
    #expect(!context.canApply(.link))
    #expect(context.edit(.link) == nil)

    let before = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: NSRange(0..<first.location))
    let edit = try #require(before.edit(.link))
    #expect(edit.applied(to: source) == "[앞]()[첫째](a)[둘째](b)")
  }

  @Test
  func positionsCaretInsideLink() throws {
    let text = "🌙"
    let link = try #require(
      MarkdownEdit.Context(document: MarkdownSource(text), selection: NSRange(0..<text.utf16.count))
        .edit(.link))
    #expect(link.applied(to: text) == "[🌙]()")
    #expect(link.selection == NSRange(location: 5, length: 0))
    let image = try #require(
      MarkdownEdit.Context(document: MarkdownSource(text), selection: NSRange(0..<text.utf16.count))
        .edit(.image))
    #expect(image.applied(to: text) == "![🌙]()")
    #expect(image.selection == NSRange(location: 6, length: 0))
  }

  @Test(arguments: [
    (MarkdownEdit.Heading.h1, "# 제목\n---", "제목\n\n---"),
    (MarkdownEdit.Heading.h2, "제목\n---\n---", "제목\n\n---"),
    (MarkdownEdit.Heading.h2, "## 제목 ##\r\n-----  \r\n뒤", "제목\r\n\r\n-----  \r\n뒤"),
    (MarkdownEdit.Heading.h1, "첫째 🧑‍💻\r제목\r===\r---", "첫째 🧑‍💻\r제목\r\r---"),
  ])
  func removingHeadingKeepsTheFollowingRule(
    level: MarkdownEdit.Heading, source: String, expected: String
  ) throws {
    let selection = (source as NSString).range(of: "제목")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    let active = MarkdownEdit.Command.lines(.heading(level))
    #expect(context.isActive(active))
    for command in [active, .lines(.body)] {
      let edit = try #require(context.edit(command))
      let result = edit.applied(to: source)
      #expect(result == expected)
      #expect(edit.selection == (expected as NSString).range(of: "제목"))
      let parsed = MarkdownSource(result)
      #expect(parsed.document.child(at: 0) is Paragraph)
      #expect(parsed.document.child(at: 1) is ThematicBreak)
      let after = MarkdownEdit.Context(document: parsed, selection: edit.selection)
      #expect(after.isActive(.lines(.body)))
      #expect(!after.isActive(.lines(.heading(.h2))))
    }
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func separatingRuleKeepsQuoteAndCaretOnTitle(newline: String) throws {
    let title = "- > 제목 🧑‍💻"
    let source = [title, "  > ---", "  > ---"].joined(separator: newline)
    let selection = (source as NSString).range(of: "---")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    let edit = try #require(context.edit(.lines(.heading(.h2))))
    let result = edit.applied(to: source)
    #expect(result == [title, "  > ", "  > ---"].joined(separator: newline))
    #expect(edit.selection == NSRange(location: title.utf16.count, length: 0))
    let parsed = MarkdownSource(result)
    let quote = try #require(
      parsed.document.child(at: 0)?.child(at: 0)?.child(at: 0) as? BlockQuote)
    #expect(quote.child(at: 0) is Paragraph)
    #expect(quote.child(at: 1) is ThematicBreak)
  }

  @Test(arguments: [
    (MarkdownEdit.LineFormat.body, "# 제목\n\n---", "제목\n\n---"),
    (MarkdownEdit.LineFormat.body, "# 제목\n본문", "제목\n본문"),
    (MarkdownEdit.LineFormat.body, "# 제목\n***", "제목\n***"),
    (MarkdownEdit.LineFormat.body, "제목\n---\n- - -", "제목\n- - -"),
    (MarkdownEdit.LineFormat.body, "> # 제목\n---", "> 제목\n---"),
    (MarkdownEdit.LineFormat.heading(.h3), "# 제목\n---", "### 제목\n---"),
    (MarkdownEdit.LineFormat.heading(.h3), "제목\n---\n---", "### 제목\n---"),
  ])
  func keepsSpacingWhenTheRuleCannotBecomeAnUnderline(
    format: MarkdownEdit.LineFormat, source: String, expected: String
  ) throws {
    let selection = (source as NSString).range(of: "제목")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    let edit = try #require(context.edit(.lines(format)))
    #expect(edit.applied(to: source) == expected)
  }
}

extension MarkdownEdit {
  fileprivate func applied(to source: String) -> String {
    (source as NSString).replacingCharacters(in: range, with: replacement)
  }
}
