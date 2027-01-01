import Foundation

/// One plain-text replacement, with a selection in the resulting UTF-16 text.
struct MarkdownEdit {
  enum Command: Equatable {
    case surround(InlineMark)
    case lines(LineFormat)
    case link, image, thematicBreak, codeBlock
    case table, addRow, removeRow, addColumn, removeColumn
    case align(Alignment)
  }

  let range: NSRange
  let replacement: String
  let selection: NSRange

  struct Context {
    let selection: NSRange
    let text: NSString
    let lineRange: NSRange
    let lines: [Line]
    let syntax: Syntax
    let newline: String
    private let grid: TableEdit?

    var inTable: Bool { syntax.table != nil }

    init(source: String, selection: NSRange) {
      text = source as NSString
      self.selection = selection
      var start = 0
      var end = 0
      var contentsEnd = 0
      text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: selection)
      lineRange = NSRange(start..<contentsEnd)
      lines = Line.parse(text.substring(with: lineRange))
      syntax = Syntax(source: source, selection: selection, firstLine: start)
      newline = MarkdownEdit.newline(in: text, start: start, end: end, contentsEnd: contentsEnd)
      if let table = syntax.table {
        grid = TableEdit(
          text: text, range: table.range, columns: table.columns, selection: selection)
      } else {
        grid = nil
      }
    }

    func isActive(_ command: Command) -> Bool {
      switch command {
      case .lines(let format):
        return !inTable && !syntax.inCodeBlock && lines.allSatisfy { $0.has(format) }
      case .surround(let mark): return !syntax.inCodeBlock && syntax.marks[mark] != nil
      case .codeBlock: return syntax.inCodeBlock
      case .link, .image, .thematicBreak: return false
      case .table: return inTable
      case .align(let alignment): return grid?.alignment == alignment
      case .addRow, .removeRow, .addColumn, .removeColumn: return false
      }
    }

    func canApply(_ command: Command) -> Bool {
      if syntax.inCodeBlock { return command == .codeBlock && syntax.fence != nil }
      if syntax.splitsInlineCode { return false }
      if let code = syntax.marks[.inlineCode], selection != code.outer {
        return command == .surround(.inlineCode)
      }
      if inTable {
        guard let grid else { return false }
        switch command {
        case .link, .image, .surround: if grid.row == 1 { return false }
        default: return grid.canApply(command)
        }
      }
      switch command {
      case .addRow, .removeRow, .addColumn, .removeColumn, .align: return false
      case .lines(let format):
        switch format {
        case .indent, .outdent:
          guard let first = lines.first,
            lines.allSatisfy({
              !$0.marker.isEmpty && $0.prefix == first.prefix
            })
          else { return false }
          return format == .indent ? syntax.previousItem != nil : !first.indent.isEmpty
        case .heading: return lines.allSatisfy { $0.task.isEmpty }
        case .checklist: return lines.allSatisfy { $0.heading.isEmpty }
        default: return true
        }
      case .link: return !syntax.inLink
      default: return true
      }
    }

    func edit(_ command: Command) -> MarkdownEdit? {
      guard canApply(command) else { return nil }
      let selected = text.substring(with: selection)
      switch command {
      case .surround(let mark):
        if let wrapper = syntax.marks[mark] {
          return wrapper.remove(in: text, selection: selection)
        }
        if mark != .inlineCode {
          return wrap(selection, left: mark.rawValue, right: mark.rawValue)
        }
        let ticks = Self.backticks(around: selected, minimum: 1)
        let pad =
          selected.first == "`" || selected.last == "`"
          || (selected.first == " " && selected.last == " " && selected.contains { $0 != " " })
        return wrap(selection, left: ticks + (pad ? " " : ""), right: (pad ? " " : "") + ticks)
      case .lines(let format):
        return apply(format)
      case .link, .image:
        let start = command == .link ? "[" : "!["
        let location = selected.isEmpty ? selection.location : NSMaxRange(selection) + 2
        return MarkdownEdit(
          range: selection, replacement: start + selected + "]()",
          selection: NSRange(location: location + start.utf16.count, length: 0))
      case .codeBlock:
        if let fence = syntax.fence { return fence.remove(in: text, selection: selection) }
        let ticks = Self.backticks(around: text.substring(with: lineRange), minimum: 3)
        return wrap(lineRange, left: ticks + newline, right: newline + ticks)
      case .thematicBreak:
        return insertBlock("---")
      case .table:
        let header = "| 열 1 | 열 2 |" + newline + "| --- | --- |" + newline
        return insertBlock(header + "|  |  |", caret: header.utf16.count + 2)
      case .addRow, .removeRow, .addColumn, .removeColumn, .align:
        return grid?.edit(command, newline: newline)
      }
    }

    private static func backticks(around string: String, minimum: Int) -> String {
      let longest = string.matches(of: /`+/).map { $0.0.count }.max() ?? 0
      return String(repeating: "`", count: max(minimum, longest + 1))
    }

    private func wrap(_ range: NSRange, left: String, right: String) -> MarkdownEdit {
      MarkdownEdit(
        range: range, replacement: left + text.substring(with: range) + right,
        selection: NSRange(
          location: selection.location + left.utf16.count, length: selection.length))
    }

    private func insertBlock(_ block: String, caret: Int? = nil) -> MarkdownEdit {
      let position = NSMaxRange(lineRange)
      let before = text.substring(to: position)
      let prefix =
        before.isEmpty || before.hasSuffix(newline + newline)
        ? "" : (before.hasSuffix(newline) ? newline : newline + newline)
      let replacement = prefix + block + (position == text.length ? newline + newline : newline)
      return MarkdownEdit(
        range: NSRange(location: position, length: 0), replacement: replacement,
        selection: NSRange(
          location: position + (caret.map { prefix.utf16.count + $0 } ?? replacement.utf16.count),
          length: 0))
    }

    private func apply(_ format: LineFormat) -> MarkdownEdit {
      let remove = isActive(.lines(format))
      var updated = ""
      var firstDelta = 0
      for (index, original) in lines.enumerated() {
        var line = original
        line.apply(format, remove: remove, number: index + 1, syntax: syntax)
        updated += line.source
        if index == 0 { firstDelta = updated.utf16.count - original.source.utf16.count }
      }
      let lower =
        selection.length > 0 && selection.location == lineRange.location
        ? lineRange.location : max(lineRange.location, selection.location + firstDelta)
      let upper = max(lower, NSMaxRange(selection) + updated.utf16.count - lineRange.length)
      return MarkdownEdit(range: lineRange, replacement: updated, selection: NSRange(lower..<upper))
    }
  }

  private static func newline(in text: NSString, start: Int, end: Int, contentsEnd: Int) -> String {
    let crlf =
      end - contentsEnd == 2
      || (end == contentsEnd && start >= 2 && text.character(at: start - 2) == 13
        && text.character(at: start - 1) == 10)
    return crlf ? "\r\n" : "\n"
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
    let newline = newline(in: text, start: start, end: end, contentsEnd: contentsEnd)

    func insert(_ string: String) -> Self {
      Self(
        range: selection, replacement: string,
        selection: NSRange(location: selection.location + string.utf16.count, length: 0))
    }

    let line = NSRange(location: start, length: contentsEnd - start)
    guard selection.length == 0, selection.location == contentsEnd,
      let parsed = Line.parse(text.substring(with: line)).first, !parsed.marker.isEmpty,
      style().canContinueList(markerAt: start + parsed.prefix.utf16.count, caret: contentsEnd)
    else { return newline == "\n" ? nil : insert(newline) }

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
