import Foundation

/// One plain-text replacement, with a selection in the resulting UTF-16 text.
struct MarkdownEdit {
  enum Command {
    case surround(String)
    case prefix(String)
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

    case .prefix(let marker):
      var start = 0
      var end = 0
      text.getLineStart(&start, end: nil, contentsEnd: &end, for: selection)
      let lines = NSRange(location: start, length: end - start)
      let content = text.substring(with: lines)
      let updated = content.replacing(
        /(?m)^([ \t]*)(#{1,6}[ \t]+|[-*+][ \t]+(?:\[[ xX]\][ \t]+)?|[0-9]{1,9}[.)][ \t]+|>[ \t]+)?/
      ) { match in
        String(match.1) + (match.2 == marker[...] ? "" : marker)
      }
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
    in source: String, selection: NSRange, insideCode: @autoclosure () -> Bool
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
      let match = text.substring(with: line).wholeMatch(
        of: /^([ \t]*)([-+*]|[0-9]{1,9}[.)])[ \t]+(\[[xX ]\](?:[ \t]+|$))?(.*)$/),
      !insideCode()
    else { return crlf ? insert(newline) : nil }

    if match.4.isEmpty {
      return Self(range: line, replacement: "", selection: NSRange(location: start, length: 0))
    }
    var marker = String(match.2)
    if let number = Int(marker.dropLast()), let delimiter = marker.last {
      marker = "\(number + 1)\(delimiter)"
    }
    let task = match.3 == nil ? "" : "[ ] "
    return insert(newline + match.1 + marker + " " + task)
  }
}
