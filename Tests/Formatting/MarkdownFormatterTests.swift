import Testing

@testable import MarkdownApp

struct MarkdownFormatterTests {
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
    let formatted = try MarkdownFormatter.format(source)
    #expect(formatted.utf8.elementsEqual(expected.utf8))
    let repeated = try MarkdownFormatter.format(formatted)
    #expect(repeated.utf8.elementsEqual(formatted.utf8))
  }
}
