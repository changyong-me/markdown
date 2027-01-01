import Foundation
import Markdown

/// A parsed document with swift-markdown's UTF-8 positions mapped to the original TextKit string.
struct MarkdownSource {
  let lines: [Substring]
  let source: String
  let document: Markdown.Document

  init(_ source: String) {
    self.source = source
    document = Markdown.Document(parsing: source, options: .disableSmartOpts)
    lines = source.split(omittingEmptySubsequences: false) {
      $0 == "\n" || $0 == "\r" || $0 == "\r\n"
    }
  }

  private func index(_ position: SourceLocation) -> String.Index? {
    guard lines.indices.contains(position.line - 1) else { return nil }
    return index(in: lines[position.line - 1], byteOffset: position.column - 1)
  }

  private func index(in line: Substring, byteOffset: Int) -> String.Index? {
    guard byteOffset >= 0,
      let byte = line.utf8.index(line.startIndex, offsetBy: byteOffset, limitedBy: line.endIndex)
    else { return nil }
    return byte.samePosition(in: source.unicodeScalars)
  }

  // cmark anchors every row at the header's column, even when the row is indented
  // differently. Its cell offsets are relative to the actual start of that row.
  func tableCell(_ cell: Table.Cell, in row: some TableCellContainer, content: Substring)
    -> Substring?
  {
    guard let origin = row.range?.lowerBound, let span = cell.range,
      origin.line == span.lowerBound.line, origin.line == span.upperBound.line,
      lines.indices.contains(origin.line - 1),
      lines[origin.line - 1].startIndex <= content.startIndex,
      content.endIndex <= lines[origin.line - 1].endIndex,
      let start = index(in: content, byteOffset: span.lowerBound.column - origin.column),
      let end = index(in: content, byteOffset: span.upperBound.column - origin.column),
      start < end
    else { return nil }
    return content[start..<end]
  }

  func lineStart(of node: Markup) -> Int? {
    guard let row = bounds(of: node)?.lowerBound.line, lines.indices.contains(row - 1) else {
      return nil
    }
    return lines[row - 1].startIndex.utf16Offset(in: source)
  }

  private func bounds(of node: Markup?) -> SourceRange? {
    guard let node, let range = node.range else { return nil }
    // cmark can include the line after a quote or list item when its fence ends implicitly.
    if node is CodeBlock, let container = node.parent?.range {
      return range.clamped(to: container)
    }
    var block = node
    while block is InlineMarkup, let parent = block.parent { block = parent }
    if let heading = block as? Heading, let title = heading.range,
      title.lowerBound.line < title.upperBound.line
    {
      return setextBounds(heading, title: title, inline: node is Heading ? nil : range)
    }
    return range
  }

  private func setextBounds(_ heading: Heading, title: SourceRange, inline: SourceRange?)
    -> SourceRange?
  {
    let first = title.lowerBound
    let end = title.upperBound.line
    var children = heading.children.reversed().makeIterator()
    guard (1...2).contains(heading.level), let last = children.next()?.range?.upperBound.line,
      first.line <= last, last < end, end <= lines.count
    else { return nil }

    let marker: Character = heading.level == 1 ? "=" : "-"
    func content(_ line: Int) -> Substring {
      lines[line - 1].drop { $0 == " " || $0 == "\t" || $0 == ">" }
    }
    func isUnderline(_ line: Int) -> Bool {
      guard last < line, content(line).first == marker else { return false }
      return content(line).drop { $0 == marker }.allSatisfy { $0 == " " || $0 == "\t" }
    }

    // cmark normally includes the following line. Only the final block can end on
    // its underline. A following thematic break can itself be a row of dashes.
    let underline: Int
    if let parent = heading.parent, heading.indexInParent + 1 == parent.childCount,
      parent.range?.upperBound.line == end, isUnderline(end)
    {
      underline = end
    } else if isUnderline(end - 1) {
      underline = end - 1
    } else {
      return nil
    }

    // Resolving leading link definitions removes their lines from the inline input
    // without advancing its origin. Align the last inline line just above the underline.
    func adjusted(_ position: SourceLocation) -> SourceLocation {
      var result = position
      result.line += underline - last - 1
      if result.line != first.line {
        let indent = lines[result.line - 1].utf8.count - content(result.line).utf8.count
        result.column += indent + 1 - first.column
      }
      return result
    }
    if let inline {
      guard first.line <= inline.lowerBound.line, inline.upperBound.line <= last else { return nil }
      return adjusted(inline.lowerBound)..<adjusted(inline.upperBound)
    }
    let upper = SourceLocation(
      line: underline, column: lines[underline - 1].utf8.count + 1, source: nil)
    return adjusted(first)..<upper
  }

  func range(of node: Markup?) -> NSRange? {
    guard let bounds = bounds(of: node),
      let start = index(bounds.lowerBound), let end = index(bounds.upperBound), start < end
    else { return nil }
    if node is Heading {
      // ATX ranges can omit trailing spaces.
      return NSRange(start..<lines[bounds.upperBound.line - 1].endIndex, in: source)
    }
    // Only a top-level unfinished fence includes the final empty input line. cmark reports one LF
    // for each code line and excludes a closing fence from the body.
    if let block = node as? CodeBlock, block.parent is Markdown.Document,
      bounds.upperBound.line == lines.count - 1, lines.last?.isEmpty == true,
      source[start...].hasPrefix("```") || source[start...].hasPrefix("~~~"),
      bounds.upperBound.line - bounds.lowerBound.line == block.code.utf8.count(where: { $0 == 10 })
    {
      return NSRange(start..<source.endIndex, in: source)
    }
    return NSRange(start..<end, in: source)
  }

  func fencedContent(of block: CodeBlock) -> NSRange? {
    guard let bounds = bounds(of: block), let start = index(bounds.lowerBound) else { return nil }
    let raw = source[start...]
    guard raw.hasPrefix("```") || raw.hasPrefix("~~~") else { return nil }
    let first = bounds.lowerBound.line
    let last = bounds.upperBound.line
    // cmark includes one LF per body line, even if the source ends without a newline.
    // A closing fence occupies a source line of its own, outside that body.
    let bodyLines = block.code.utf8.count(where: { $0 == 10 })
    guard last - first == bodyLines + 1 else { return nil }
    let closing = lines[last - 1].drop { $0 == " " || $0 == "\t" || $0 == ">" }
    guard closing.hasPrefix(raw.prefix { $0 == raw.first }) else { return nil }
    var bodyStart = lines[first].startIndex
    if bodyLines > 0, start != lines[first - 1].startIndex {
      // Keep the opening line's quote/list prefix exactly once when unwrapping.
      let initial = block.code.prefix { $0 != "\n" }
      guard lines[first].hasSuffix(initial) else { return nil }
      bodyStart = lines[first].suffix(initial.count).startIndex
    }
    let bodyEnd = max(bodyStart, lines[last - 2].endIndex)
    return NSRange(bodyStart..<bodyEnd, in: source)
  }
}
