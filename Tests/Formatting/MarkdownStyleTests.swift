import Testing
import UIKit

@testable import MarkdownApp

@MainActor
struct MarkdownStyleTests {
  private let traits = UITraitCollection(preferredContentSizeCategory: .large)

  @Test(arguments: ["\n", "\r\n", "\r"])
  func stylesUseOriginalUTF16Positions(newline: String) throws {
    let source = ["👩🏽‍💻 메모", "", "## 제주 **바다**", "", "한글 🐋 ***waves***"].joined(separator: newline)
    let style = MarkdownStyle(source: source)
    let storage = NSTextStorage(string: source)
    style.apply(to: storage, traits: traits)

    #expect(storage.string.utf8.elementsEqual(source.utf8))
    #expect(storage.value(.foregroundColor, at: "##") as? UIColor == .secondaryLabel)
    let title = try #require(storage.value(.font, at: "제주") as? UIFont)
    let body = try #require(storage.value(.font, at: "메모") as? UIFont)
    #expect(
      title.pointSize
        == UIFont.preferredFont(forTextStyle: .title2, compatibleWith: traits).pointSize)
    #expect(title.pointSize > body.pointSize)
    #expect((storage.value(.font, at: "바다") as? UIFont)?.pointSize == title.pointSize)
    let nested = try #require(storage.value(.font, at: "waves") as? UIFont)
    #expect(nested.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]))
  }

  @Test(arguments: ["\n", "\r\n"])
  func setextHeadingEndsAtItsUnderline(newline: String) throws {
    let heading = "제목" + newline + "---"
    let source = heading + newline + "본문"
    let storage = NSTextStorage(string: source)
    let style = MarkdownStyle(source: source)
    style.apply(to: storage, traits: traits)

    let title = UIFont.preferredFont(forTextStyle: .title2, compatibleWith: traits)
    #expect((storage.value(.font, at: "---") as? UIFont)?.pointSize == title.pointSize)
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
    let actual = try #require(storage.value(.font, at: "본문") as? UIFont)
    #expect(actual.pointSize == body.pointSize)
    #expect(!actual.fontDescriptor.symbolicTraits.contains(.traitBold))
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
    let storage = NSTextStorage(string: source)
    MarkdownStyle(source: source).apply(to: storage, traits: traits)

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
    let storage = NSTextStorage(string: source)
    let style = MarkdownStyle(source: source)
    style.apply(to: storage, traits: traits)

    let code = storage.value(.font, at: "ignore") as? UIFont
    #expect(code?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
    #expect(storage.value(.backgroundColor, at: "strike") != nil)
    #expect(storage.value(.strikethroughStyle, at: "strike") == nil)
    #expect(storage.value(.foregroundColor, at: "https") as? UIColor != .link)
    #expect(storage.value(.backgroundColor, at: "ignore") != nil)
    #expect(storage.value(.backgroundColor, at: "plain") == nil)
    #expect(storage.value(.backgroundColor, at: "composing") != nil)
  }

  @Test
  func removingDelimitersRestoresBodyAttributes() {
    let storage = NSTextStorage(string: "~~word~~")
    MarkdownStyle(source: storage.string).apply(to: storage, traits: traits)
    #expect(storage.value(.strikethroughStyle, at: "word") != nil)
    storage.deleteCharacters(in: NSRange(0..<2))
    MarkdownStyle(source: storage.string).apply(to: storage, traits: traits)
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
