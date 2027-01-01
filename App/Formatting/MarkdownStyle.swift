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
  private let blockBoundaries: IndexSet
  private let length: Int

  nonisolated init(source: String) {
    var parser = Parser(index: MarkdownSource(source))
    let text = source as NSString
    length = text.length
    var boundaries = IndexSet(integer: length)
    for block in Document(parsing: source, options: .disableSmartOpts).children {
      if let start = parser.index.lineStart(of: block) { boundaries.insert(start) }
      if let range = parser.index.range(of: block), NSMaxRange(range) < length {
        // Include the separator in the next fragment, even for a single Return.
        var end = 0
        text.getLineStart(nil, end: nil, contentsEnd: &end, for: range)
        boundaries.insert(end)
      }
      parser.visit(block)
    }
    blockBoundaries = boundaries
    headings = parser.headings
    spans = parser.spans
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

    let index: MarkdownSource
    var headings: [Heading] = []
    var spans: [(Effect, NSRange)] = []

    private mutating func content(of node: Markup, in range: NSRange) -> NSRange {
      guard let first = index.range(of: node.child(at: 0)),
        let last = index.range(of: node.child(at: node.childCount - 1)),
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
        let range = index.range(of: text), let substring = Range(range, in: index.source),
        let links = Self.links
      else { return }
      let prose = String(index.source[substring])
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
      if let range = index.range(of: node) {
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
        case is CodeBlock: spans.append((.codeBlock, range))
        case is InlineCode: spans.append((.inlineCode, range))
        case is Link, is Image: spans.append((.link, range))
        case is ThematicBreak, is BlockQuote: spans.append((.marker, range))
        case is Table: spans.append((.table, range))
        case is Table.Head: spans.append((.strong, range))
        case let item as ListItem:
          let body = index.range(of: item.child(at: 0))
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
  private typealias Attributes = [NSAttributedString.Key: Any]

  @MainActor
  private struct Theme {
    let traits: UITraitCollection
    let base: Attributes
    let mono: UIFont

    init(_ traits: UITraitCollection) {
      self.traits = traits
      let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits)
      mono = UIFont.monospacedSystemFont(ofSize: body.pointSize * 0.92, weight: .regular)
      let paragraph = NSMutableParagraphStyle()
      paragraph.lineSpacing = body.pointSize * 0.26
      paragraph.paragraphSpacing = body.pointSize * 0.12
      base = [.font: body, .foregroundColor: UIColor.label, .paragraphStyle: paragraph]
    }

    func attributes(for effect: Effect, over font: UIFont) -> Attributes {
      switch effect {
      case .heading(let level):
        let styles: [UIFont.TextStyle] = [
          .title1, .title2, .title3, .headline, .body, .subheadline,
        ]
        let title = UIFont.preferredFont(forTextStyle: styles[level - 1], compatibleWith: traits)
        return [.font: title.adding(.traitBold)]
      case .strong: return [.font: font.adding(.traitBold)]
      case .emphasis: return [.font: font.adding(.traitItalic)]
      case .marker, .listMarker: return [.foregroundColor: UIColor.secondaryLabel]
      case .strike: return [.strikethroughStyle: NSUnderlineStyle.single.rawValue]
      case .inlineCode, .codeBlock:
        return [.font: mono, .backgroundColor: UIColor.secondarySystemFill]
      case .table: return [.font: mono]
      case .link: return [.foregroundColor: UIColor.link]
      }
    }
  }

  @MainActor
  private func typingAttributes(at caret: Int, theme: Theme) -> Attributes {
    var attributes = theme.base
    for (effect, range) in spans {
      let end = NSMaxRange(range)
      guard (range.location...end).contains(caret) else { continue }
      switch effect {
      case .marker, .listMarker: continue
      case .link, .inlineCode:
        guard range.location < caret, caret < end else { continue }
      default: break
      }
      guard let font = attributes[.font] as? UIFont else { continue }
      attributes.merge(theme.attributes(for: effect, over: font)) { _, new in new }
    }
    return attributes
  }

  @MainActor
  func apply(to storage: NSTextStorage, traits: UITraitCollection) {
    guard length == storage.length else { return }
    apply(to: storage, offset: 0, theme: Theme(traits))
  }

  @MainActor
  private func apply(to storage: NSTextStorage, offset: Int, theme: Theme) {
    guard length > 0 else { return }
    storage.beginEditing()
    defer { storage.endEditing() }
    storage.setAttributes(theme.base, range: NSRange(location: offset, length: length))
    for (effect, local) in spans {
      let range = NSRange(location: offset + local.location, length: local.length)
      storage.enumerateAttribute(.font, in: range) { value, run, _ in
        guard let font = value as? UIFont else { return }
        storage.addAttributes(theme.attributes(for: effect, over: font), range: run)
      }
    }
  }
}

extension MarkdownStyle {
  @MainActor
  final class Renderer: NSObject, @MainActor NSTextStorageDelegate {
    private static let synchronousLimit = 2048
    private(set) var rendering: Task<Void, Never>?
    private let view: UITextView
    private var document: MarkdownStyle?
    private var unchanged: (prefix: Int, suffix: Int)?
    private var fragment: (offset: Int, style: MarkdownStyle)?

    /// Only a complete, up-to-date parse can answer outline and list queries.
    var current: MarkdownStyle? { unchanged == nil ? document : nil }

    init(_ view: UITextView) {
      self.view = view
      super.init()
      view.textStorage.delegate = self
    }

    func textStorage(
      _ storage: NSTextStorage, didProcessEditing actions: NSTextStorage.EditActions,
      range edited: NSRange, changeInLength delta: Int
    ) {
      guard actions.contains(.editedCharacters) else { return }
      rendering?.cancel()
      rendering = nil
      // Keep both ends in the last complete snapshot's coordinates across rapid edits and IME.
      unchanged = (
        min(unchanged?.prefix ?? Int.max, edited.location),
        min(unchanged?.suffix ?? Int.max, storage.length - NSMaxRange(edited))
      )
      fragment = nil
    }

    func render(afterTyping: Bool = false) {
      guard view.markedTextRange == nil, rendering == nil else { return }
      if let current {
        if !afterTyping { display(current, at: 0) }
        return
      }
      let source = view.textStorage.string
      if view.textStorage.length <= Self.synchronousLimit {
        apply(MarkdownStyle(source: source))
        return
      }
      if afterTyping { preview() }
      rendering = Task { [weak self] in
        if afterTyping { try? await Task.sleep(for: .milliseconds(80)) }
        guard !Task.isCancelled else { return }
        let style = await Self.parse(source)
        guard !Task.isCancelled, let self else { return }
        rendering = nil
        guard view.markedTextRange == nil else { return }
        apply(style)
      }
    }

    @concurrent
    private static func parse(_ source: String) async -> MarkdownStyle {
      MarkdownStyle(source: source)
    }

    private func apply(_ style: MarkdownStyle) {
      document = style
      unchanged = nil
      fragment = nil
      display(style, at: 0)
    }

    private func preview() {
      let text = view.textStorage.mutableString
      // Never start partway through a fence, list or paragraph. Leave oversized blocks to
      // the background render instead of presenting a guessed interpretation of their tail.
      guard let document, let unchanged else { return }
      let start = document.blockBoundaries.integerLessThan(unchanged.prefix) ?? 0
      // A change such as an opening fence can affect subsequent blocks too.
      let delta = text.length - document.length
      let limit = start + Self.synchronousLimit - delta
      guard limit >= 0, let oldEnd = document.blockBoundaries.integerLessThanOrEqualTo(limit),
        oldEnd >= document.length - unchanged.suffix
      else { return }
      let end = oldEnd + delta
      let style = MarkdownStyle(source: text.substring(with: NSRange(start..<end)))
      fragment = (start, style)
      display(style, at: start)
    }

    private func display(_ style: MarkdownStyle, at offset: Int) {
      let theme = Theme(view.traitCollection)
      style.apply(to: view.textStorage, offset: offset, theme: theme)
      updateTyping(theme: theme)
    }

    func updateSelection() {
      // An IME can commit by moving the caret without changing the final characters.
      if current == nil && rendering == nil {
        render(afterTyping: true)
      } else {
        updateTyping(theme: Theme(view.traitCollection))
      }
    }

    private func updateTyping(theme: Theme) {
      guard view.markedTextRange == nil, view.selectedRanges.count == 1,
        let range = view.selectedRanges.first, range.length == 0
      else { return }
      let caret = range.location
      if let current, caret <= current.length {
        view.typingAttributes = current.typingAttributes(at: caret, theme: theme)
      } else if let (start, style) = fragment, (start...start + style.length).contains(caret) {
        view.typingAttributes = style.typingAttributes(at: caret - start, theme: theme)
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
