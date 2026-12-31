import Foundation
import Markdown
import UIKit

struct MarkdownStyle: Sendable {
  struct Heading: Sendable {
    let title: String
    let level: Int
    let range: NSRange
  }

  private enum Effect: Sendable {
    case heading(Int)
    case marker, listMarker, strong, emphasis, strike, inlineCode, codeBlock, link, table
  }

  let headings: [Heading]
  private let spans: [(effect: Effect, range: NSRange)]
  private let length: Int

  nonisolated init(source: String) {
    var parser = Parser(source: source)
    parser.visit(Document(parsing: source, options: .disableSmartOpts))
    headings = parser.headings
    spans = parser.spans
    length = source.utf16.count
  }

  func canContinueList(markerAt marker: Int, caret: Int) -> Bool {
    var hasMarker = false
    for (effect, range) in spans {
      switch effect {
      case .listMarker where range.location == marker: hasMarker = true
      case .codeBlock where (range.location...NSMaxRange(range)).contains(caret): return false
      default: break
      }
    }
    return hasMarker
  }

  private struct Parser {
    private static let links = try? NSDataDetector(
      types: NSTextCheckingResult.CheckingType.link.rawValue)

    let source: String
    let lineStarts: [Int]
    var headings: [Heading] = []
    var spans: [(Effect, NSRange)] = []

    init(source: String) {
      self.source = source
      var starts = [0]
      var afterCR = false
      for (offset, byte) in source.utf8.enumerated() {
        if byte == 10 && afterCR {
          starts[starts.count - 1] = offset + 1
        } else if byte == 10 || byte == 13 {
          starts.append(offset + 1)
        }
        afterCR = byte == 13
      }
      lineStarts = starts
    }

    // swift-markdown reports 1-based UTF-8 byte columns. TextKit uses UTF-16 offsets.
    private func offset(_ position: SourceLocation) -> Int? {
      guard position.line > 0, position.line <= lineStarts.count, position.column > 0 else {
        return nil
      }
      let byte = lineStarts[position.line - 1] + position.column - 1
      let end = position.line < lineStarts.count ? lineStarts[position.line] : source.utf8.count
      guard byte <= end else { return nil }
      let index = source.utf8.index(source.startIndex, offsetBy: byte)
      return index.samePosition(in: source.unicodeScalars)?.utf16Offset(in: source)
    }

    private func range(of node: Markup?) -> NSRange? {
      guard let range = node?.range,
        let lower = offset(range.lowerBound), let upper = offset(range.upperBound),
        lower < upper
      else { return nil }
      return NSRange(lower..<upper)
    }

    private mutating func content(of node: Markup, in range: NSRange) -> NSRange {
      guard let first = self.range(of: node.child(at: 0)),
        let last = self.range(of: node.child(at: node.childCount - 1)),
        range.location <= first.location, NSMaxRange(last) <= NSMaxRange(range),
        first.location <= NSMaxRange(last)
      else { return range }
      if first.location > range.location {
        spans.append((.marker, NSRange(range.location..<first.location)))
      }
      if NSMaxRange(last) < NSMaxRange(range) {
        spans.append((.marker, NSRange(NSMaxRange(last)..<NSMaxRange(range))))
      }
      return NSRange(first.location..<NSMaxRange(last))
    }

    private mutating func detectLinks(in text: Markdown.Text) {
      // swift-markdown doesn't enable GFM's bare URL extension. Scan prose, never code.
      guard
        text.string.contains("://") || text.string.contains("www.") || text.string.contains("@"),
        let range = range(of: text), let substring = Range(range, in: source),
        let links = Self.links
      else { return }
      let prose = String(source[substring])
      for match in links.matches(in: prose, range: NSRange(0..<range.length)) {
        spans.append(
          (
            .link,
            NSRange(location: range.location + match.range.location, length: match.range.length)
          ))
      }
    }

    mutating func visit(_ node: Markup) {
      if let text = node as? Markdown.Text {
        detectLinks(in: text)
        return
      }
      if let range = range(of: node) {
        switch node {
        case let heading as Markdown.Heading:
          let title = heading.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
          if !title.isEmpty {
            headings.append(Heading(title: title, level: heading.level, range: range))
          }
          spans.append((.heading(heading.level), range))
          _ = content(of: node, in: range)
        case is Strong: spans.append((.strong, content(of: node, in: range)))
        case is Emphasis: spans.append((.emphasis, content(of: node, in: range)))
        case is Strikethrough: spans.append((.strike, content(of: node, in: range)))
        case is InlineCode: spans.append((.inlineCode, range))
        case is CodeBlock: spans.append((.codeBlock, range))
        case is Link, is Image: spans.append((.link, range))
        case is ThematicBreak, is BlockQuote: spans.append((.marker, range))
        case is Table: spans.append((.table, range))
        case is Table.Head: spans.append((.strong, range))
        case let item as ListItem:
          let body = self.range(of: item.child(at: 0))
          let end = body?.location ?? NSMaxRange(range)
          if range.location < end {
            spans.append((.listMarker, NSRange(range.location..<end)))
          }
          if item.checkbox == .checked, let body {
            spans.append((.strike, body))
          }
        default: break
        }
      }
      for child in node.children { visit(child) }
    }
  }
}

extension MarkdownStyle {
  @MainActor
  static func baseAttributes(for traits: UITraitCollection) -> [NSAttributedString.Key: Any] {
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = body.pointSize * 0.26
    paragraph.paragraphSpacing = body.pointSize * 0.12
    return [.font: body, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
  }

  @MainActor
  func apply(to storage: NSTextStorage, traits: UITraitCollection) {
    guard length == storage.length, length > 0 else { return }
    storage.beginEditing()
    defer { storage.endEditing() }
    storage.setAttributes(Self.baseAttributes(for: traits), range: NSRange(0..<length))
    let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
    let mono = UIFont.monospacedSystemFont(ofSize: body.pointSize * 0.92, weight: .regular)
    for (effect, range) in spans {
      switch effect {
      case .heading(let level):
        let styles: [UIFont.TextStyle] = [
          .title1, .title2, .title3, .headline, .body, .subheadline,
        ]
        let font = UIFont.preferredFont(forTextStyle: styles[level - 1], compatibleWith: traits)
        storage.addAttribute(.font, value: font.adding(.traitBold), range: range)
      case .strong, .emphasis:
        let trait: UIFontDescriptor.SymbolicTraits
        if case .strong = effect { trait = .traitBold } else { trait = .traitItalic }
        storage.enumerateAttribute(.font, in: range) { value, range, _ in
          guard let font = value as? UIFont else { return }
          storage.addAttribute(.font, value: font.adding(trait), range: range)
        }
      case .marker, .listMarker:
        storage.addAttribute(.foregroundColor, value: UIColor.secondaryLabel, range: range)
      case .strike:
        storage.addAttribute(
          .strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
      case .inlineCode, .codeBlock, .table:
        storage.addAttribute(.font, value: mono, range: range)
        if case .table = effect { continue }
        storage.addAttribute(.backgroundColor, value: UIColor.secondarySystemFill, range: range)
      case .link:
        storage.addAttribute(.foregroundColor, value: UIColor.link, range: range)
      }
    }
  }
}

extension UIFont {
  fileprivate func adding(_ trait: UIFontDescriptor.SymbolicTraits) -> UIFont {
    let traits = fontDescriptor.symbolicTraits.union(trait)
    guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
    return UIFont(descriptor: descriptor, size: pointSize)
  }
}
