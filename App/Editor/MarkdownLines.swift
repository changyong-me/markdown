import Foundation
import Markdown

extension MarkdownSource {
  func rows(covering selection: NSRange) -> Range<Int> {
    func row(at offset: Int) -> Int {
      let position = String.Index(utf16Offset: offset, in: source)
      var rows = lines.indices
      while rows.count > 1 {
        let middle = rows.lowerBound + rows.count / 2
        rows =
          lines[middle].startIndex <= position
          ? middle..<rows.upperBound : rows.lowerBound..<middle
      }
      return rows.lowerBound
    }

    let first = row(at: selection.location)
    let last = selection.length == 0 ? first : row(at: NSMaxRange(selection) - 1)
    return first..<(last + 1)
  }
}

extension MarkdownEdit {
  enum Heading: Int, CaseIterable {
    case h1 = 1
    case h2, h3, h4, h5, h6
  }

  enum LineFormat: Equatable {
    case body
    case heading(Heading)
    case quote
    case bullet, numbered, checklist, indent, outdent
  }

  struct Item {
    let node: ListItem
    let prefix: Substring
    let marker: Substring
    let startsEmpty: Bool
    let number: Int?
    let task: Substring?

    init?(_ block: Markup?, in document: MarkdownSource) {
      guard let node = block as? ListItem, let row = node.range?.lowerBound.line,
        let range = document.range(of: node)
      else { return nil }
      let line = document.lines[row - 1]
      let start = String.Index(utf16Offset: range.location, in: document.source)
      guard let marker = line[start...].prefixMatch(of: /\S+[ \t]*/)?.0 else { return nil }
      self.node = node
      prefix = line[..<start]
      self.marker = marker
      startsEmpty = marker.endIndex == line.endIndex
      number = node.parent is OrderedList ? Int(marker.prefix(while: \.isNumber)) : nil
      // cmark leaves empty and quoted checkboxes in the item's first paragraph.
      if node.checkbox != nil || node.child(at: 0) is Paragraph {
        task = line[marker.endIndex...].prefixMatch(of: /\[[ xX]\](?:[ \t]+|$)/)?.0
      } else {
        task = nil
      }
    }

    var symbol: Substring { marker.prefix { !$0.isWhitespace } }
    var separator: String { marker.last?.isWhitespace == true ? "" : " " }

    var next: String {
      let next = number.map { String($0 + 1) + symbol.suffix(1) } ?? String(symbol)
      return String(prefix) + next + (task == nil ? " " : " [ ] ")
    }
  }

  struct Line {
    let source: Substring
    private var content: Substring
    private var quote: Substring?
    private var heading: (level: Heading, opening: Substring, closing: Substring?)?
    private(set) var item: Item?
    private(set) var indent: Substring

    private init(_ source: Substring) {
      self.source = source
      content = source
      indent = source.prefix(0)
    }

    static func selected(
      in document: MarkdownSource, rows: Range<Int>, blocks: [(Markup, NSRange)]
    ) -> [Self] {
      var lines = document.lines[rows].map(Self.init)
      // Visit containers in tree order. An inner list replaces the outer list as the
      // command target, while its entire original prefix is retained for Return.
      for (node, outer) in blocks {
        guard let bounds = node.range else { continue }
        let row = bounds.lowerBound.line - 1
        let start = String.Index(utf16Offset: outer.location, in: document.source)
        if node is BlockQuote {
          for quoted in (row..<bounds.upperBound.line).clamped(to: rows) {
            lines[quoted - rows.lowerBound].recordQuote(start: start)
          }
        } else if rows.contains(row) {
          let index = row - rows.lowerBound
          if let item = Item(node, in: document) {
            lines[index].indent = lines[index].content[..<start]
            lines[index].item = item
            lines[index].content = lines[index].source[item.marker.endIndex...]
          } else if let title = node as? Markdown.Heading {
            lines[index].recordHeading(title, start: start, in: document)
          }
        }
      }
      return lines
    }

    var hasQuoteMarker: Bool { quote?.isEmpty == false }
    var canApplyChecklist: Bool { heading == nil && !(item?.node.child(at: 0) is BlockQuote) }

    private mutating func recordQuote(start: String.Index) {
      let rest = source[max(start, content.startIndex)...].drop { $0 == " " || $0 == "\t" }
      // A lazy continuation belongs to the quote but has no marker to delete.
      let marker = rest.prefixMatch(of: />[ \t]?/)?.0 ?? rest.prefix(0)
      if quote == nil { quote = marker }
      content = source[marker.endIndex...]
    }

    private mutating func recordHeading(
      _ title: Markdown.Heading, start: String.Index, in document: MarkdownSource
    ) {
      guard let level = Heading(rawValue: title.level) else { return }
      let body = source[start...].dropFirst(title.level).drop { $0 == " " || $0 == "\t" }
      let opening = source[start..<body.startIndex]
      var closing: Substring?
      if title.childCount == 0 {
        closing = body.prefixMatch(of: /#+(?=[ \t]*$)/)?.0
      } else if let span = document.range(of: title.child(at: title.childCount - 1)),
        let end = Range(span, in: document.source)?.upperBound,
        body.startIndex <= end, end <= source.endIndex
      {
        closing = source[end...].prefixMatch(of: /[ \t]+#+(?=[ \t]*$)/)?.0
      }
      heading = (level, opening, closing)
    }

    func has(_ format: LineFormat) -> Bool {
      switch format {
      case .body: return heading == nil
      case .heading(let level): return heading?.level == level
      case .quote: return quote != nil
      case .bullet: return item?.node.parent is UnorderedList
      case .numbered: return item?.node.parent is OrderedList
      case .checklist: return item?.task != nil
      case .indent, .outdent: return false
      }
    }

    func apply(
      _ format: LineFormat, remove: Bool, number: Int, syntax: Syntax,
      replace: (Substring, String) -> Void
    ) {
      let body = content.drop { $0 == " " || $0 == "\t" }
      switch format {
      case .body, .heading:
        if remove || format == .body {
          guard let heading else { return }
          replace(heading.opening, "")
          if let closing = heading.closing { replace(closing, "") }
        } else if case .heading(let level) = format, !has(format) {
          let hashes = String(repeating: "#", count: level.rawValue)
          if let heading {
            replace(heading.opening.prefix(heading.level.rawValue), hashes)
          } else {
            replace(body.prefix(0), (item?.separator ?? "") + hashes + " ")
          }
        }
      case .quote:
        if remove, let quote {
          replace(quote, "")
        } else if quote == nil {
          replace(source.prefix(0), "> ")
        }
      case .bullet, .numbered:
        if remove, let item {
          replace(item.marker, "")
        } else if !has(format) {
          let marker = format == .bullet ? "-" : "\(number)."
          if let item {
            replace(item.symbol, marker)
          } else {
            replace(body.prefix(0), marker + " ")
          }
        }
      case .checklist:
        if remove, let task = item?.task {
          replace(task, "")
        } else if item?.task == nil {
          let start = item.map { $0.marker.suffix(0) } ?? body.prefix(0)
          let task = body.prefixMatch(of: /\[[ xX]\](?:[ \t]|$)/) == nil ? "[ ] " : ""
          replace(start, (item?.separator ?? "- ") + task)
        }
      case .indent, .outdent:
        guard let item else { return }
        let sibling = format == .indent ? syntax.previousItem : syntax.parentItem
        func nextColumn(_ column: Int, _ character: Character) -> Int {
          column + (character == "\t" ? 4 - column % 4 : 1)
        }
        // A sibling can start beside an ancestor's marker. Align to its column
        // without copying that marker onto the current line.
        var target = sibling?.prefix.reduce(0, nextColumn) ?? 0
        if format == .indent, let sibling {
          let end = target + sibling.symbol.count
          let padded = sibling.marker.reduce(target, nextColumn)
          // CommonMark counts one space for a blank first line or more than four columns.
          target = sibling.startsEmpty || padded > end + 4 ? end + 1 : padded
        }
        var column = item.prefix[..<indent.startIndex].reduce(0, nextColumn)
        var preserved = ""
        for space in indent {
          let next = nextColumn(column, space)
          if next > target { break }
          preserved.append(space)
          column = next
        }
        replace(indent, preserved + String(repeating: " ", count: max(0, target - column)))
        // A nested numbered list has to start at 1 to interrupt the preceding paragraph.
        if item.number != nil {
          let base = format == .outdent ? sibling?.number ?? 0 : 0
          replace(item.marker.prefix(while: \.isNumber), String(base + number))
        }
      }
    }
  }
}
