import Testing
import UIKit

@testable import MarkdownApp

@MainActor
struct MarkdownStyleTests {
  private let view: UITextView
  private let renderer: MarkdownStyle.Renderer

  init() {
    let view = UITextView(usingTextLayoutManager: true)
    view.traitOverrides.preferredContentSizeCategory = .large
    self.view = view
    renderer = MarkdownStyle.Renderer(view)
  }

  private func render(_ source: String) -> NSTextStorage {
    view.text = source
    renderer.render()
    return view.textStorage
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func stylesUseOriginalUTF16Positions(newline: String) throws {
    let source = ["👩🏽‍💻 메모", "", "## 제주 **바다**", "", "한글 🐋 ***waves***"].joined(separator: newline)
    let storage = render(source)

    #expect(storage.string.utf8.elementsEqual(source.utf8))
    #expect(storage.value(.foregroundColor, at: "##") as? UIColor == .secondaryLabel)
    let title = try #require(storage.value(.font, at: "제주") as? UIFont)
    let body = try #require(storage.value(.font, at: "메모") as? UIFont)
    #expect(
      title.pointSize
        == UIFont.preferredFont(forTextStyle: .title2, compatibleWith: view.traitCollection)
        .pointSize)
    #expect(title.pointSize > body.pointSize)
    #expect((storage.value(.font, at: "바다") as? UIFont)?.pointSize == title.pointSize)
    let nested = try #require(storage.value(.font, at: "waves") as? UIFont)
    #expect(nested.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]))
  }

  @Test(arguments: ["\n", "\r\n"])
  func setextHeadingEndsAtItsUnderline(newline: String) throws {
    let heading = "제목" + newline + "---"
    let source = heading + newline + "본문"
    let storage = render(source)

    let title = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: view.traitCollection)
    #expect((storage.value(.font, at: "---") as? UIFont)?.pointSize == title.pointSize)
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: view.traitCollection)
    let actual = try #require(storage.value(.font, at: "본문") as? UIFont)
    #expect(actual.pointSize == body.pointSize)
    #expect(!actual.fontDescriptor.symbolicTraits.contains(.traitBold))
  }

  @Test(arguments: ["\n", "\r\n", "\r"])
  func setextFontsExcludeDefinitionsAndTheFollowingRule(newline: String) throws {
    let source = [
      "> [a]: /one", "> [b]: /two", "> 첫째", "> *둘째 🧑‍💻*", "> ---", "> ----", "> 본문",
    ].joined(separator: newline)
    let storage = render(source)
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: view.traitCollection)
    let title = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: view.traitCollection)
    for token in ["/one", "/two", "----", "본문"] {
      let font = try #require(storage.value(.font, at: token) as? UIFont)
      #expect(font.pointSize == body.pointSize)
      #expect(!font.fontDescriptor.symbolicTraits.contains(.traitBold))
    }
    for (token, italic) in [("첫째", false), ("둘째", true), ("🧑‍💻", true), ("---", false)] {
      let font = try #require(storage.value(.font, at: token) as? UIFont)
      #expect(font.pointSize == title.pointSize)
      #expect(font.fontDescriptor.symbolicTraits.contains(.traitBold))
      #expect(font.fontDescriptor.symbolicTraits.contains(.traitItalic) == italic)
    }
  }

  @Test
  func stylesTaskListsTablesAndLinksWithoutReplacingSource() {
    let source = """
      - [ ] todo
      - [x] done
      - ~~old~~

      | name | value |
      | --- | --- |
      | text | 42 |

      ![사진](./image.jpg) [출처](a) https://example.org
      """
    let storage = render(source)

    #expect(storage.string == source)
    #expect(storage.value(.strikethroughStyle, at: "todo") == nil)
    #expect(storage.value(.strikethroughStyle, at: "done") != nil)
    #expect(storage.value(.strikethroughStyle, at: "old") != nil)
    let font = storage.value(.font, at: "42") as? UIFont
    #expect(font?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
    for link in ["사진", "출처", "https://example.org"] {
      #expect(storage.value(.foregroundColor, at: link) as? UIColor == .link)
    }
  }

  @Test
  func codeDoesNotCreateHeadingsOrStyleMarkdownInsideIt() {
    let source = """
      `~~strike~~`

      ```
      # ignore
      - https://example.org
      ```

      - plain

      ```
      - composing
      """
    let storage = render(source)

    let code = storage.value(.font, at: "ignore") as? UIFont
    #expect(code?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
    #expect(storage.value(.backgroundColor, at: "strike") != nil)
    #expect(storage.value(.strikethroughStyle, at: "strike") == nil)
    #expect(storage.value(.foregroundColor, at: "https") as? UIColor != .link)
    #expect(storage.value(.backgroundColor, at: "ignore") != nil)
    #expect(storage.value(.backgroundColor, at: "plain") == nil)
    #expect(storage.value(.backgroundColor, at: "composing") != nil)
  }

  @Test(arguments: [
    "> ```swift\n> 코드", "- ```swift\n  코드", "> ```swift\n> 코드\n> ```", "- ```swift\n  코드\n  ```",
  ])
  func codeStyleStopsWhenItsQuoteOrListEnds(block: String) throws {
    let storage = render(block + "\n본문")
    #expect(storage.value(.backgroundColor, at: "코드") != nil)
    #expect(storage.value(.backgroundColor, at: "본문") == nil)
    view.selectedRanges = [NSRange(location: storage.length, length: 0)]
    renderer.updateSelection()
    let font = try #require(view.typingAttributes[.font] as? UIFont)
    #expect(!font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
    #expect(view.typingAttributes[.backgroundColor] == nil)
  }

  @Test
  func unfinishedFenceMenuAndTypingAgreeAtEndOfDocument() throws {
    for (source, inCode) in [
      ("> ```swift\n> 코드\n", false), ("- ```swift\n  코드\n", false),
      ("```swift\n코드\n", true), ("> ```swift\n> 코드\n> ", true), ("- ```swift\n  코드\n  ", true),
    ] {
      let storage = render(source)
      let caret = NSRange(location: storage.length, length: 0)
      view.selectedRanges = [caret]
      renderer.updateSelection()

      let context = MarkdownEdit.Context(document: renderer.documentForEditing(), selection: caret)
      #expect(context.isActive(.codeBlock) == inCode)
      let font = try #require(view.typingAttributes[.font] as? UIFont)
      #expect(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == inCode)
      #expect((view.typingAttributes[.backgroundColor] != nil) == inCode)
    }
  }

  @Test
  func removingDelimitersRestoresBodyAttributes() {
    let storage = render("~~word~~")
    #expect(storage.value(.strikethroughStyle, at: "word") != nil)
    storage.deleteCharacters(in: NSRange(0..<2))
    renderer.render()
    #expect(storage.value(.strikethroughStyle, at: "word") == nil)
  }
}

extension NSTextStorage {
  fileprivate func value(_ key: NSAttributedString.Key, at token: String) -> Any? {
    let index = (string as NSString).range(of: token).location
    guard index != NSNotFound else { return nil }
    return attribute(key, at: index, effectiveRange: nil)
  }
}
