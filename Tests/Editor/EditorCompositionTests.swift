import Testing
import UIKit

@testable import MarkdownApp

@MainActor
struct EditorCompositionTests {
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
