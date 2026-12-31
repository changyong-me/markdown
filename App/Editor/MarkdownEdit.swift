import Foundation

/// One plain-text replacement, with a selection in the resulting UTF-16 text.
struct MarkdownEdit {
  enum Command {
    case surround(String)
    case lines(LineFormat)
    case link
  }

  enum LineFormat: String {
    case title = "# "
    case subtitle = "## "
    case quote = "> "
    case bullet = "- "
    case numbered = "1. "
    case checklist = "- [ ] "
  }

  private struct Line {
    let original: Substring
    let indent: Substring
    let item: Substring?
    let format: LineFormat?
    let body: Substring

    static func parse(_ content: String) -> [Self] {
      let pattern =
        /(?m)^([ \t]*)(?:(#{1,6}|>)[ \t]+|([-+*]|[0-9]{1,9}[.)])[ \t]+(?:(\[[ xX]\])(?:[ \t]+|$))?)?(.*\R?)/
      return content.matches(of: pattern).map { match in
        let (original, indent, block, item, checkbox, body) = match.output
        let format: LineFormat?
        if checkbox != nil {
          format = .checklist
        } else if let item {
          format = item.first?.isNumber == true ? .numbered : .bullet
        } else {
          format = block.flatMap { LineFormat(rawValue: $0 + " ") }
        }
        return Self(original: original, indent: indent, item: item, format: format, body: body)
      }
    }
  }

  let range: NSRange
  let replacement: String
  let selection: NSRange

  static func apply(_ command: Command, to source: String, selection: NSRange) -> Self {
    let text = source as NSString
    let selected = text.substring(with: selection)
    switch command {
    case .surround(let marker):
      let width = marker.utf16.count

      func wrapped(in delimiter: String) -> NSRange? {
        let count = delimiter.utf16.count
        guard selection.location >= count, NSMaxRange(selection) + count <= text.length else {
          return nil
        }
        let range = NSRange(
          location: selection.location - count, length: selection.length + 2 * count)
        return text.substring(with: range) == delimiter + selected + delimiter ? range : nil
      }

      let boldOnly = marker == "*" && wrapped(in: "**") != nil && wrapped(in: "***") == nil
      if !boldOnly, let extended = wrapped(in: marker) {
        return Self(
          range: extended, replacement: selected,
          selection: NSRange(location: extended.location, length: selection.length))
      }
      return Self(
        range: selection, replacement: marker + selected + marker,
        selection: NSRange(location: selection.location + width, length: selection.length))

    case .lines(let format):
      var start = 0
      var end = 0
      text.getLineStart(&start, end: nil, contentsEnd: &end, for: selection)
      let lines = NSRange(location: start, length: end - start)
      let parsed = Line.parse(text.substring(with: lines))
      let remove = parsed.allSatisfy { $0.format == format }
      let updated = parsed.enumerated().map { index, line in
        if remove { return String(line.indent + line.body) }
        if format == .numbered { return "\(line.indent)\(index + 1). \(line.body)" }
        if line.format == format { return String(line.original) }
        return "\(line.indent)\(format.rawValue)\(line.body)"
      }.joined()
      let size = updated.utf16.count
      let after =
        selection.length == 0
        ? NSRange(location: max(start, selection.location + size - lines.length), length: 0)
        : NSRange(location: start, length: size)
      return Self(range: lines, replacement: updated, selection: after)

    case .link:
      let caret = selected.isEmpty ? selection.location + 1 : NSMaxRange(selection) + 3
      return Self(
        range: selection, replacement: "[\(selected)]()",
        selection: NSRange(location: caret, length: 0))
    }
  }

  /// Let UIKit insert ordinary newlines. Preserve the neighboring line ending on CRLF files.
  static func lineBreak(
    in source: String, selection: NSRange, style: @autoclosure () -> MarkdownStyle
  ) -> Self? {
    let text = source as NSString
    var start = 0
    var end = 0
    var contentsEnd = 0
    text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
    let crlf =
      end - contentsEnd == 2
      || (end == contentsEnd && start >= 2 && text.character(at: start - 2) == 13
        && text.character(at: start - 1) == 10)
    let newline = crlf ? "\r\n" : "\n"

    func insert(_ string: String) -> Self {
      Self(
        range: selection, replacement: string,
        selection: NSRange(location: selection.location + string.utf16.count, length: 0))
    }

    let line = NSRange(location: start, length: contentsEnd - start)
    guard selection.length == 0, selection.location == contentsEnd,
      let parsed = Line.parse(text.substring(with: line)).first, let item = parsed.item,
      style().canContinueList(markerAt: start + parsed.indent.utf16.count, caret: contentsEnd)
    else { return crlf ? insert(newline) : nil }

    if parsed.body.isEmpty {
      return Self(range: line, replacement: "", selection: NSRange(location: start, length: 0))
    }
    var marker = String(item)
    if let number = Int(marker.dropLast()), let delimiter = marker.last {
      marker = "\(number + 1)\(delimiter)"
    }
    let task = parsed.format == .checklist ? "[ ] " : ""
    return insert(newline + parsed.indent + marker + " " + task)
  }
}
