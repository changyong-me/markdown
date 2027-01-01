import Foundation
import Markdown

extension MarkdownEdit {
  enum InlineMark: String, CaseIterable {
    case bold = "**"
    case italic = "*"
    case strikethrough = "~"
    case inlineCode = "`"

    fileprivate func emptyPair(in text: NSString, at selection: NSRange) -> Wrapper? {
      let width = rawValue.utf16.count
      guard selection.length == 0, selection.location >= width,
        selection.location + width <= text.length
      else { return nil }
      let outer = NSRange(location: selection.location - width, length: width * 2)
      guard text.substring(with: outer) == rawValue + rawValue else { return nil }
      return Wrapper(outer: outer, content: selection)
    }

    fileprivate func wrapper(in text: NSString, range: NSRange) -> Wrapper? {
      let raw = text.substring(with: range)
      let delimiter: String
      switch self {
      case .bold, .italic:
        delimiter = raw.first == "_" ? String(repeating: "_", count: rawValue.count) : rawValue
      case .strikethrough: delimiter = raw.hasPrefix("~~") ? "~~" : rawValue
      case .inlineCode: delimiter = String(raw.prefix { $0 == "`" })
      }
      var width = delimiter.utf16.count
      guard width > 0, range.length >= width * 2, raw.hasPrefix(delimiter), raw.hasSuffix(delimiter)
      else { return nil }
      let inside = raw.dropFirst(width).dropLast(width)
      if self == .inlineCode, inside.first == " ", inside.last == " ",
        inside.contains(where: { $0 != " " })
      {
        width += 1
      }
      let content = NSRange((range.location + width)..<(NSMaxRange(range) - width))
      return Wrapper(outer: range, content: content)
    }
  }

  struct Wrapper {
    let outer: NSRange
    let content: NSRange

    func remove(in text: NSString, selection: NSRange) -> MarkdownEdit {
      func offset(_ index: Int) -> Int {
        outer.location + min(content.length, max(0, index - content.location))
      }
      return MarkdownEdit(
        range: outer, replacement: text.substring(with: content),
        selection: NSRange(offset(selection.location)..<offset(NSMaxRange(selection))))
    }
  }

  /// Syntax that intersects the selection and its containing lines.
  struct Syntax {
    private(set) var marks: [InlineMark: Wrapper] = [:]
    private(set) var splitsInlineCode = false
    private(set) var touchesInlineCode = false
    private(set) var lines: [Line] = []
    private(set) var lineRange: NSRange
    private(set) var headingSeparators: [String.Index: Substring] = [:]
    let newline: String
    var inLink = false
    var inCodeBlock = false
    var fence: Wrapper?
    var previousItem: Item?
    var parentItem: Item?
    var table: (range: NSRange, columns: Int)?
    var setext: (range: NSRange, level: Heading)?

    init(document: MarkdownSource, selection: NSRange) {
      let rows = document.rows(covering: selection)
      let first = document.lines[rows.lowerBound]
      let last = document.lines[rows.upperBound - 1]
      let selectedLines = NSRange(first.startIndex..<last.endIndex, in: document.source)
      lineRange = selectedLines
      if last.endIndex < document.source.endIndex {
        newline = String(document.source[last.endIndex])
      } else if rows.upperBound > 1 {
        // An unterminated final line borrows the preceding line's separator.
        newline = String(document.source[document.lines[rows.upperBound - 2].endIndex])
      } else {
        newline = "\n"
      }

      let text = document.source as NSString
      var blocks: [(Markup, NSRange)] = []

      // Empty pairs have no inline node until text is typed between the markers.
      var pending: (mark: InlineMark, wrapper: Wrapper)?
      for mark in InlineMark.allCases {
        if let pair = mark.emptyPair(in: text, at: selection) {
          pending = (mark, pair)
          break
        }
      }

      func record(_ mark: InlineMark, in outer: NSRange) {
        guard let wrapper = mark.wrapper(in: text, range: outer) else { return }
        if let pair = pending?.wrapper, NSIntersectionRange(outer, pair.outer).length > 0,
          pair.outer.location < wrapper.content.location
            || NSMaxRange(pair.outer) > NSMaxRange(wrapper.content)
        {
          pending = nil
        }
        if selection == outer
          || (selection.location >= wrapper.content.location
            && NSMaxRange(selection) <= NSMaxRange(wrapper.content))
        {
          marks[mark] = wrapper
        } else if mark == .inlineCode {
          // Formatting around a complete span is safe. Never split one of its delimiters.
          let interior = (outer.location + 1)..<NSMaxRange(outer)
          if interior.contains(selection.location) || interior.contains(NSMaxRange(selection)) {
            splitsInlineCode = true
          } else if selection.location == NSMaxRange(outer)
            || NSMaxRange(selection) == outer.location
          {
            touchesInlineCode = true
          }
        }
      }

      func visit(_ node: Markup) {
        guard let outer = document.range(of: node) else { return }
        let start = outer.location
        let end = NSMaxRange(outer)
        // Block ranges can omit leading indentation and trailing whitespace.
        guard selectedLines.location <= end, NSMaxRange(selectedLines) >= start else { return }
        // A sibling rule made of consecutive dashes can become a Setext underline.
        // Keep the actual line ending and container prefix only for adjacent blocks.
        if node is Markdown.Heading, node.childCount > 0,
          let rule = node.parent?.child(at: node.indexInParent + 1) as? ThematicBreak,
          let row = rule.range?.lowerBound.line, row > 1,
          let range = document.range(of: rule), let marker = Range(range, in: document.source),
          document.source[marker].wholeMatch(of: /-+[ \t]*/) != nil
        {
          let previous = document.lines[row - 2].endIndex
          if previous.utf16Offset(in: document.source) == end {
            headingSeparators[previous] = document.source[previous..<marker.lowerBound]
          }
        }
        // Only Setext headings span multiple lines. Include any quote prefix on the first.
        if let heading = node as? Markdown.Heading, let bounds = heading.range,
          bounds.lowerBound.line < bounds.upperBound.line,
          let level = Heading(rawValue: heading.level), let line = document.lineStart(of: heading),
          selectedLines.location == line || NSMaxRange(selection) > line
        {
          let range = NSRange(line..<end)
          setext = (range, level)
          lineRange = NSUnionRange(lineRange, range)
        } else if node is ListItem || node is BlockQuote || node is Markdown.Heading {
          blocks.append((node, outer))
        }
        if let code = node as? CodeBlock {
          inCodeBlock = true
          if selection.location >= start, NSMaxRange(selection) <= end,
            let body = document.fencedContent(of: code)
          {
            fence = Wrapper(outer: outer, content: body)
          }
          return
        }
        switch node {
        case let node as Table: table = (outer, node.head.childCount)
        case is Link, is Image:
          if selection.location < end, NSMaxRange(selection) > start { inLink = true }
        case is Strong: record(.bold, in: outer)
        case is Emphasis: record(.italic, in: outer)
        case is Strikethrough: record(.strikethrough, in: outer)
        case is InlineCode: record(.inlineCode, in: outer)
        default: break
        }
        for child in node.children { visit(child) }
      }
      for child in document.document.children { visit(child) }
      let editedRows = setext == nil ? rows : document.rows(covering: lineRange)
      lines = Line.selected(in: document, rows: editedRows, blocks: blocks)
      if let node = lines.first?.item?.node {
        if node.indexInParent > 0 {
          previousItem = Item(node.parent?.child(at: node.indexInParent - 1), in: document)
        }
        parentItem = Item(node.parent?.parent, in: document)
      }
      if let pending, !inCodeBlock, !splitsInlineCode, marks[.inlineCode] == nil,
        marks[pending.mark] == nil
      {
        marks[pending.mark] = pending.wrapper
      }
    }
  }
}
