import Foundation

/// One plain-text replacement, with a selection in the resulting UTF-16 text.
struct MarkdownEdit {
  enum Command: Equatable {
    case surround(String)
    case lines(LineFormat)
    case link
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
      let range = NSRange(start..<end)
      let lines = Line.parse(text.substring(with: range))
      let remove = lines.allSatisfy { $0.has(format) }
      var updated = ""
      var firstDelta = 0
      for (index, original) in lines.enumerated() {
        var line = original
        line.apply(format, remove: remove, number: index + 1)
        updated += line.source
        if index == 0 { firstDelta = updated.utf16.count - original.source.utf16.count }
      }
      let lower =
        selection.length > 0 && selection.location == start
        ? start : max(start, selection.location + firstDelta)
      let upper = max(lower, NSMaxRange(selection) + updated.utf16.count - range.length)
      return Self(range: range, replacement: updated, selection: NSRange(lower..<upper))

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
      let parsed = Line.parse(text.substring(with: line)).first, !parsed.marker.isEmpty,
      style().canContinueList(markerAt: start + parsed.prefix.utf16.count, caret: contentsEnd)
    else { return crlf ? insert(newline) : nil }

    if parsed.body.isEmpty, parsed.heading.isEmpty {
      return Self(
        range: line, replacement: parsed.quotes,
        selection: NSRange(location: start + parsed.quotes.utf16.count, length: 0))
    }
    var marker = parsed.marker.trimmingCharacters(in: .whitespaces)
    if let number = Int(marker.dropLast()), let delimiter = marker.last {
      marker = "\(number + 1)\(delimiter)"
    }
    let task = parsed.task.isEmpty ? "" : "[ ] "
    return insert(newline + parsed.prefix + marker + " " + task)
  }
}
