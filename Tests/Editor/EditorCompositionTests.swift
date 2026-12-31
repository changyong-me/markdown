import Testing
import UIKit

@testable import MarkdownApp

@MainActor
struct EditorCompositionTests {
  @Test(arguments: [true, false])
  func headingAndBodyUseTheirOwnFontsWhileTyping(pauses: Bool) async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onShare: {})
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    await editor.rendering?.value
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: editor.traitCollection)
    let title = UIFont.preferredFont(forTextStyle: .title1, compatibleWith: editor.traitCollection)

    func font(_ offset: Int) throws -> UIFont {
      try #require(text.textStorage.attribute(.font, at: offset, effectiveRange: nil) as? UIFont)
    }

    text.insertText("#")
    if pauses { await editor.rendering?.value }
    text.insertText(" ")
    if pauses { await editor.rendering?.value }
    text.insertText("T")
    let first = try font(2)
    #expect(first.pointSize == title.pointSize)
    #expect(first.fontDescriptor.symbolicTraits.contains(.traitBold))
    if pauses { await editor.rendering?.value }
    text.insertText("itle")
    #expect(try font(6) == font(2))
    if pauses { await editor.rendering?.value }
    text.insertText("\n")
    #expect(text.typingAttributes[.font] as? UIFont == body)
    text.insertText("Hello World")
    #expect(try font(8) == body)
    await editor.rendering?.value
    #expect(try font(6).pointSize == title.pointSize)
    #expect(try font(8) == body)
    #expect(document.text == "# Title\nHello World")

    text.selectedRanges = [NSRange(location: 7, length: 0)]
    text.insertText("!")
    #expect(try font(7) == first)
    text.selectedRanges = [NSRange(location: 9, length: 0)]
    text.insertText("A")
    #expect(try font(9) == body)
  }

  @Test
  func headingPrefixKeepsOneFontAcrossMarkers() async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onShare: {})
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    await editor.rendering?.value
    text.insertText("## ")
    text.insertText("제목")
    let title = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: editor.traitCollection)
    let first = try #require(
      text.textStorage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
    #expect(first.pointSize == title.pointSize)
    #expect(first == text.textStorage.attribute(.font, at: 3, effectiveRange: nil) as? UIFont)
  }

  @Test
  func headingMarkerInsideCodeStaysMonospaced() async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onShare: {})
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    text.insertText("~~~\n")
    text.insertText("# ")
    text.insertText("Code")
    let font = try #require(
      text.textStorage.attribute(.font, at: 6, effectiveRange: nil) as? UIFont)
    #expect(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
    await editor.rendering?.value
    #expect(text.textStorage.attribute(.font, at: 6, effectiveRange: nil) as? UIFont == font)
  }

  @Test
  func defersBoldUntilCompositionEnds() async throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    let document = MarkdownDocument(fileURL: file)
    let editor = EditorViewController(document: document, onClose: {}, onShare: {})
    let text = try #require(editor.view.subviews.compactMap { $0 as? UITextView }.first)
    text.text = "****"
    text.selectedRanges = [NSRange(location: 2, length: 0)]
    text.setMarkedText("한글", selectedRange: NSRange(location: 2, length: 0))
    try #require(text.markedTextRange != nil)
    editor.textViewDidChange(text)
    await editor.rendering?.value

    func isBold() throws -> Bool {
      let font = try #require(
        text.textStorage.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
      return font.fontDescriptor.symbolicTraits.contains(.traitBold)
    }

    try #require(text.text == "**한글**")
    #expect(try !isBold())
    text.unmarkText()
    editor.textViewDidChangeSelection(text)
    await editor.rendering?.value
    try #require(text.text == "**한글**")
    #expect(try isBold())
  }
}
