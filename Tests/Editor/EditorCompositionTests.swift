import Testing
import UIKit

@testable import MarkdownApp

@MainActor
struct EditorCompositionTests {
  @Test
  func searchStaysFindOnlyInAnEditableDocument() throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    let interaction = try #require(text.findInteraction)
    let session = try #require(text.findInteraction(interaction, sessionFor: text))
    #expect(text.isEditable)
    #expect(!session.supportsReplacement)
  }

  @Test(arguments: [(0, false), (1, false), (2, false), (2, true)])
  func headingAndBodyUseTheirOwnFontsWhileTyping(lineBreaks: Int, pauses: Bool) async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    let prefix =
      lineBreaks == 0
      ? "" : String(repeating: "a", count: 2200) + String(repeating: "\n", count: lineBreaks)
    if !prefix.isEmpty { text.insertText(prefix) }
    let start = prefix.utf16.count
    await editor.styles.rendering?.value
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: editor.traitCollection)
    let title = UIFont.preferredFont(forTextStyle: .title1, compatibleWith: editor.traitCollection)

    func font(_ offset: Int) throws -> UIFont {
      try #require(
        text.textStorage.attribute(.font, at: start + offset, effectiveRange: nil) as? UIFont)
    }

    text.insertText("#")
    if pauses { await editor.styles.rendering?.value }
    text.insertText(" ")
    #expect((text.typingAttributes[.font] as? UIFont)?.pointSize == title.pointSize)
    text.insertText("T")
    let first = try font(2)
    #expect(first.pointSize == title.pointSize)
    #expect(first.fontDescriptor.symbolicTraits.contains(.traitBold))
    if pauses { await editor.styles.rendering?.value }
    text.insertText("itle")
    #expect(try font(6) == font(2))
    if pauses { await editor.styles.rendering?.value }
    text.insertText("\n")
    #expect(text.typingAttributes[.font] as? UIFont == body)
    text.insertText("Hello World")
    #expect(try font(8) == body)
    await editor.styles.rendering?.value
    #expect(try font(6).pointSize == title.pointSize)
    #expect(try font(8) == body)
    #expect(document.text == prefix + "# Title\nHello World")

    text.selectedRanges = [NSRange(location: start + 7, length: 0)]
    text.insertText("!")
    #expect(try font(7) == first)
    text.selectedRanges = [NSRange(location: start + 9, length: 0)]
    text.insertText("A")
    #expect(try font(9) == body)
  }

  @Test(arguments: [false, true])
  func editingTheHeadingSeparatorRestylesTheExistingTitleImmediately(longDocument: Bool)
    async throws
  {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    let prefix = longDocument ? String(repeating: "본문 단락\n\n", count: 400) : ""
    text.insertText(prefix + "# Title")
    await editor.styles.rendering?.value

    func check(_ style: UIFont.TextStyle, at offset: Int) throws {
      let size = UIFont.preferredFont(forTextStyle: style, compatibleWith: editor.traitCollection)
        .pointSize
      let font = try #require(
        text.textStorage.attribute(.font, at: prefix.utf16.count + offset, effectiveRange: nil)
          as? UIFont)
      #expect(font.pointSize == size)
      #expect(text.typingAttributes[.font] as? UIFont == font)
    }

    text.selectedRanges = [NSRange(location: prefix.utf16.count + 2, length: 0)]
    text.deleteBackward()
    #expect(text.text == prefix + "#Title")
    try check(.body, at: 1)
    text.insertText(" ")
    #expect(text.text == prefix + "# Title")
    try check(.title1, at: 2)
    await editor.styles.rendering?.value
    try check(.title1, at: 2)
  }

  @Test
  func headingPrefixKeepsOneFontAcrossMarkers() async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    await editor.styles.rendering?.value
    text.insertText("## ")
    text.insertText("제목")
    let title = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: editor.traitCollection)
    let first = try #require(
      text.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
    #expect(first.pointSize == title.pointSize)
    #expect(first == text.textStorage.attribute(.font, at: 3, effectiveRange: nil) as? UIFont)
  }

  @Test(arguments: [true, false])
  func typingInsideAndAfterCode(pauses: Bool) async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    await editor.styles.rendering?.value
    func isMonospaced() throws -> Bool {
      let font = try #require(
        text.textStorage.attribute(.font, at: text.textStorage.length - 1, effectiveRange: nil)
          as? UIFont)
      return font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace)
    }

    text.insertText("~~~\n")
    if pauses { await editor.styles.rendering?.value }
    text.insertText("let")
    #expect(try isMonospaced())
    if pauses { await editor.styles.rendering?.value }
    text.insertText("\n")
    text.insertText("#")
    #expect(try isMonospaced())
    text.insertText(" ")
    text.insertText("Code")
    #expect(try isMonospaced())
    if pauses { await editor.styles.rendering?.value }
    text.insertText("\n~~~\n")
    text.insertText("Hello")
    #expect(try !isMonospaced())
  }

  @Test
  func defersBoldUntilCompositionEnds() async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    text.text = "****"
    text.selectedRanges = [NSRange(location: 2, length: 0)]
    text.setMarkedText("한글", selectedRange: NSRange(location: 2, length: 0))
    try #require(text.markedTextRange != nil)
    editor.textViewDidChange(text)
    await editor.styles.rendering?.value

    func isBold() throws -> Bool {
      let font = try #require(
        text.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
      return font.fontDescriptor.symbolicTraits.contains(.traitBold)
    }

    try #require(text.text == "**한글**")
    #expect(try !isBold())
    text.unmarkText()
    editor.textViewDidChangeSelection(text)
    await editor.styles.rendering?.value
    try #require(text.text == "**한글**")
    #expect(try isBold())
  }

  @Test
  func openingAFenceRestylesTheNextHeadingImmediately() async throws {
    let document = MarkdownDocument(fileURL: URL.temporaryDirectory.appending(component: "note.md"))
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    let prefix = String(repeating: "본문\n\n", count: 600)
    text.insertText(prefix + "\n# Title\n\n본문")
    await editor.styles.rendering?.value
    text.selectedRanges = [NSRange(location: prefix.utf16.count, length: 0)]
    text.insertText("```")
    let offset = (text.text as NSString).range(of: "Title").location
    let font = try #require(
      text.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont)
    #expect(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
  }

  @Test(arguments: [true, false])
  func editingCodeInALongDocumentKeepsItsSyntaxAtTheCaret(longBlock: Bool) async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onDocumentAction: { _ in })
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    let prefix =
      longBlock
      ? "```swift\n" + String(repeating: "let value = 1\n", count: 240)
      : String(repeating: "본문\n\n", count: 600) + "제목\n---\n```swift\n"
    text.insertText(prefix + "# Title\n```\n본문")
    await editor.styles.rendering?.value
    text.selectedRanges = [NSRange(location: prefix.utf16.count + 7, length: 0)]
    text.insertText("!")
    func checkCode() throws {
      let font = try #require(
        text.textStorage.attribute(.font, at: prefix.utf16.count + 7, effectiveRange: nil)
          as? UIFont)
      #expect(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
      #expect(text.typingAttributes[.font] as? UIFont == font)
    }
    try checkCode()
    await editor.styles.rendering?.value
    try checkCode()
  }
}
