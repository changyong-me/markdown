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
    guard lines.indices.contains(position.line - 1), position.column > 0 else { return nil }
    let line = lines[position.line - 1]
    guard
      let byte = line.utf8.index(
        line.startIndex, offsetBy: position.column - 1, limitedBy: line.endIndex)
    else { return nil }
    return byte.samePosition(in: source.unicodeScalars)
  }

  func lineStart(of node: Markup) -> Int? {
    guard let row = node.range?.lowerBound.line, lines.indices.contains(row - 1) else { return nil }
    return lines[row - 1].startIndex.utf16Offset(in: source)
  }

  private func bounds(of node: Markup?) -> SourceRange? {
    guard let range = node?.range else { return nil }
    // cmark can include the line after a quote or list item when its fence ends implicitly.
    if node is CodeBlock, let container = node?.parent?.range {
      return range.clamped(to: container)
    }
    return range
  }

  func range(of node: Markup?) -> NSRange? {
    guard let bounds = bounds(of: node),
      let start = index(bounds.lowerBound), let end = index(bounds.upperBound), start < end
    else { return nil }
    if let heading = node as? Heading {
      // ATX ranges can omit trailing spaces. A Setext range can include the next paragraph.
      // The underline is exactly one line after the last inline node.
      let last = heading.childCount > 0 ? heading.child(at: heading.childCount - 1) : nil
      let contentLine = last?.range?.upperBound.line ?? bounds.lowerBound.line
      let line = min(bounds.upperBound.line, contentLine + 1)
      return NSRange(start..<lines[line - 1].endIndex, in: source)
    }
    // An unfinished fence includes the final empty input line. cmark reports one LF
    // for each code line and excludes a closing fence from the body.
    if let block = node as? CodeBlock, bounds.upperBound.line == lines.count - 1,
      lines.last?.isEmpty == true,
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
