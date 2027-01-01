import Foundation
import Testing

@testable import MarkdownApp

struct MarkdownFormatterTests {
  @Test(arguments: [
    ("#   제!||목", "# 제!||목"),
    ("#  || 제목", "# ||제목"),
    ("|계획|\n===", "# |계획|"),
    ("# 앞\n||본문", "# 앞\n\n||본문"),
    ("# 앞\n\n\n본||문", "# 앞\n\n본||문"),
    ("#   한👩🏽‍💻||글", "# 한👩🏽‍💻||글"),
    ("#   한|👩🏽‍💻|글", "# 한|👩🏽‍💻|글"),
    ("a &amp; b |서울🚋길| 끝", "a & b |서울🚋길| 끝"),
    ("a &amp; b 서울||🚋길 끝", "a & b 서울||🚋길 끝"),
    ("같은 &copy; |같은| 기호\\! 같은", "같은 © |같은| 기호! 같은"),
    ("&copy;|©|&copy;", "©|©|©"),
    ("앞\n   __©|&copy;|©__", "앞\n**©|©|©**"),
    ("&copy;|copyright|&amp;", "©|copyright|&"),
    (
      "\(String(repeating: "&copy;", count: 100))|서울🚋길|\(String(repeating: "a&amp;", count: 100))",
      "\(String(repeating: "©", count: 100))|서울🚋길|\(String(repeating: "a&", count: 100))"
    ),
    ("*   __a\\.b |서울🚋길| &#91;끝&#93;__", "- **a.b |서울🚋길| [끝]**"),
    ("첫 줄\n   |서울🚋길| 뒤 꼬리 123456789", "첫 줄\n|서울🚋길| 뒤 꼬리 123456789"),
    ("앞\n   __|!주의|__", "앞\n**|!주의|**"),
    ("앞\n   __|!|__ 끝", "앞\n**|!|** 끝"),
    ("앞\n   |__마지막__|", "앞\n|**마지막**|"),
    ("**첫 줄  \n  |서울🚋길| 끝**", "**첫 줄  \n|서울🚋길| 끝**"),
    ("|앞말|\\\n뒷말", "|앞말|  \n뒷말"),
    ("앞\n |중간|\\\n뒤", "앞\n|중간|  \n뒤"),
    ("앞\n다음\\\n|(끝)|", "앞\n다음  \n|(끝)|"),
    ("``\n|foo|\n``\n", "`|foo|`\n"),
    ("``\nfoo\n|bar|  \nbaz\n``\n", "`foo |bar|   baz`\n"),
    ("*  ``\n      one\n   `` __|서울역🚋|__", "- `one` **|서울역🚋|**"),
    ("> # |제목|\n> 본문", "> # |제목|\n> \n> 본문"),
    ("*   |__강조__|", "- |**강조**|"),
    ("*   [|x|] 완료", "- [|x|] 완료"),
    ("9) 첫\n9) [| |] 둘", "9. 첫\n10. [| |] 둘"),
    ("9)   __같은__\n9) __|같은|__", "9. **같은**\n10. **|같은|**"),
    ("[https://|example.org|](https://example.org)", "<https://|example.org|>"),
    ("[https://example.org](https://|example.org|)", "<https://|example.org|>"),
    ("[link](\\(|foo|\\))\n", "[link]((|foo|))\n"),
    ("[라벨](\n   <|서울역🚋|.md>\n ) &amp; 뒤", "[라벨](|서울역🚋|.md) & 뒤"),
    ("My ![foo bar](/train.jpg  \"|title|\"   )\n", "My ![foo bar](/train.jpg \"|title|\")\n"),
    ("앞 <img\n   src=\"|cat|\"> 뒤", "앞 <img\nsrc=\"|cat|\"> 뒤"),
    ("앞 ![사진](cat.jpg \"첫 줄\n   |둘째| 줄\")", "앞 ![사진](cat.jpg \"첫 줄\n|둘째| 줄\")"),
    ("![사진](a \"첫&#10;둘\r\n   |셋|\")", "![사진](a \"첫\r\n둘\r\n|셋|\")"),
    ("#   |제목\n\n\n*   __내용|__", "# |제목\n\n- **내용|**"),
    ("#   앞\n\n```\n#   |코드|\n```", "# 앞\n\n```\n#   |코드|\n```"),
  ])
  func preservesSelectionThroughFormatting(before: String, after: String) throws {
    // Two bars surround the selection. Adjacent bars denote a caret.
    func unmarked(_ marked: String) throws -> (text: String, selection: NSRange) {
      let parts = marked.split(separator: "|", omittingEmptySubsequences: false)
      try #require(parts.count == 3)
      return (parts.joined(), NSRange(location: parts[0].utf16.count, length: parts[1].utf16.count))
    }
    let original = try unmarked(before)
    let expected = try unmarked(after)
    let result = try MarkdownFormatter.format(original.text)
    #expect(result.text == expected.text)
    #expect(result.selection(original.selection) == expected.selection)
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func keepsSelectionsInFrontMatterAndBody(newline: String) throws {
    let header = ["\u{FEFF}---", "title: 🐋", "---", ""].joined(separator: newline)
    let source = header + ["#   제목", "", "", "본문", ""].joined(separator: newline)
    let expected = header + ["# 제목", "", "본문", ""].joined(separator: newline)
    let result = try MarkdownFormatter.format(source)
    #expect(result.text.utf8.elementsEqual(expected.utf8))
    for token in ["🐋", "제목", "본문"] {
      let original = (source as NSString).range(of: token)
      #expect(result.selection(original) == (expected as NSString).range(of: token))
    }
    let end = NSRange(location: source.utf16.count, length: 0)
    #expect(result.selection(end) == NSRange(location: expected.utf16.count, length: 0))
  }

  @Test
  func normalizesHeadingsEmphasisTasksAndNumbering() throws {
    let source = """
      계획
      ===
      *   __강조__
      *  _기울임_
      * [X] 완료
      * [ ] 예정


      3)   셋
      3)   넷
      """
    let expected = """
      # 계획

      - **강조**
      - *기울임*
      - [x] 완료
      - [ ] 예정

      3. 셋
      4. 넷
      """
    try check(source, expected)
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func preservesLineEndingsAndFinalNewline(newline: String) throws {
    let source = ["##   바다 🐋", "+   하나", "+ 둘"].joined(separator: newline)
    let expected = ["## 바다 🐋", "", "- 하나", "- 둘"].joined(separator: newline)
    try check(source, expected)
    try check(source + newline, expected + newline)
  }

  @Test
  func preservesDocumentSpacingBeforeNestedQuotes() throws {
    let source = ">>- one\n>>\n  >  > two\n"
    let expected = "> > - one\n> > \n> > two\n"
    try check(source, expected)
    try check("\n\n" + source, "\n\n" + expected)
    try check("# 앞\n\n\n" + source, "# 앞\n\n" + expected)
  }

  @Test
  func preservesPunctuationAndHardBreaks() throws {
    try check("__말__ \"인용\" -- ...\\\n다음", "**말** \"인용\" -- ...  \n다음")
  }

  @Test
  func formatsListsContainingInlineCodeAndLinks() throws {
    let source = """
      *   __설명__ [문서](./note.md)
      *  `let x = 1`과 _예시_
      * [X] 검토

      [참고][id]

      [id]: ./other.md
      """
    let expected = """
      - **설명** [문서](./note.md)
      - `let x = 1`과 *예시*
      - [x] 검토

      [참고][id]

      [id]: ./other.md
      """
    try check(source, expected)
  }

  @Test(arguments: [
    "```swift\n\nlet x = 1  \n\n```",
    "    #   코드\n    *   코드",
    "> ```\n>\n> #   코드\n>\n> ```",
    "* 하나\n\n* 둘",
    "> *  항목\n>\n> *  항목2",
    "- # Foo\n- Bar\n  ---\n  baz",
    "`` a`b ``",
    "<pre>\n  __그대로__\n</pre>",
    "[링크](a.md \"설명\")와 ![사진](cat.jpg \"제목\")",
    "| 이름 | 가격 |\n| --- | ---: |\n| A | 42 | 추가 |",
    "\\*강조가 아님\\*",
  ])
  func preservesSensitiveBlocksWhileFormattingNeighbors(block: String) throws {
    try check("#   앞\n\n\(block)\n\n##   뒤", "# 앞\n\n\(block)\n\n## 뒤")
  }

  @Test
  func retainsReferenceUsesAndDefinitionsEvenWhenUnused() throws {
    let references = """
      [문서][id]

      [id]: <notes.md> "설명"
      [미사용]: <other.md>
      """
    try check("#   제목\n\n\(references)\n", "# 제목\n\n\(references)\n")
    try check("#   앞\n\n[id]: a.md\n\n#   뒤", "# 앞\n\n[id]: a.md\n\n# 뒤")
    try check("[id]: a.md\n본문\n\n#   제목", "[id]: a.md\n본문\n\n# 제목")
  }

  @Test(arguments: [
    "---\ntitle: __제목__\ntags:\n  - 문서\n---\n",
    "\u{FEFF}---\ntext: |\n  ---\n  *   내용\n---\n",
    "---\nlayout: post\n...\n\n",
    "+++\ntitle = \"_제목_\"\n+++\n",
  ])
  func keepsFrontMatterSeparateFromMarkdown(header: String) throws {
    try check(header + "#   본문", header + "# 본문")
  }

  @Test(arguments: [
    "---\n\n```markdown\n---\n#   코드\n```",
    "---\n\n<pre>\n---\n#   코드\n</pre>",
    "+++\n\n```toml\n+++\n#   코드\n```",
  ])
  func ignoresFrontMatterMarkersInsideCodeAndHTML(prefix: String) throws {
    try check(prefix + "\n\n#   본문", prefix + "\n\n# 본문")
  }

  @Test
  func keepsThematicBreaksFromCreatingFrontMatter() throws {
    try check("***\n\ntitle: 문서\n\n***\n\n#   본문", "***\n\ntitle: 문서\n\n***\n\n# 본문")
    try check("---\n\n#   문서\n\n***\n\n#   본문", "---\n\n# 문서\n\n***\n\n# 본문")
  }

  @Test(arguments: ["", " \t\n\n", "[미사용]: a.md\n", "```\n#   코드\n\n"])
  func leavesUnformattedContentIntact(source: String) throws {
    try check(source, source)
  }

  @Test
  func rejectsChangesThatWouldMergeSeparateLists() {
    #expect(throws: (any Error).self) {
      try MarkdownFormatter.format("* 첫 목록\n+ 다음 목록")
    }
  }

  private func check(_ source: String, _ expected: String) throws {
    let formatted = try MarkdownFormatter.format(source).text
    #expect(formatted.utf8.elementsEqual(expected.utf8))
    let repeated = try MarkdownFormatter.format(formatted).text
    #expect(repeated.utf8.elementsEqual(formatted.utf8))
  }
}
