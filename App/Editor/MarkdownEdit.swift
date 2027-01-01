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
      let bounds = MarkdownEdit.lineBounds(in: text, covering: selection)
      newline = bounds.newline
      syntax = Syntax(source: source, selection: selection, selectedLines: bounds.content)
      lineRange = syntax.setext.map { NSUnionRange(bounds.content, $0.range) } ?? bounds.content
      lines = Line.parse(text.substring(with: lineRange)) { [lineRange, syntax] offset in
        syntax.listMarkers.contains(lineRange.location + offset)
      }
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
        guard !inTable, !syntax.inCodeBlock else { return false }
        if let title = syntax.setext {
          guard title.range == lineRange else { return false }
          if case .heading(let level) = format { return level == title.level }
          if format == .body { return false }
        }
        return lines.allSatisfy { $0.has(format) }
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
        case .link, .image, .surround: guard grid.inCell else { return false }
        default: return grid.canApply(command)
        }
      }
      switch command {
      case .addRow, .removeRow, .addColumn, .removeColumn, .align: return false
      case .lines(let format):
        if let title = syntax.setext {
          guard title.range == lineRange else { return false }
          switch format {
          case .body, .quote, .heading(.h1), .heading(.h2): return true
          case .heading: return lines.count == 2  // ATX needs a single title line.
          default: return false
          }
        }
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
      case .surround(.inlineCode): return !syntax.touchesInlineCode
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
      if syntax.setext != nil, !remove, case .heading(let level) = format,
        level == .h1 || level == .h2, let underline = lines.last?.source
      {
        let end = NSMaxRange(lineRange)
        return MarkdownEdit(
          range: NSRange((end - underline.utf16.count)..<end),
          replacement: underline.replacing(/[=-]/, with: level == .h1 ? "=" : "-"),
          selection: selection)
      }
      let dropUnderline = syntax.setext != nil && format != .quote
      var updated = ""
      var start = lineRange.location
      var lower = selection.location
      var upper = NSMaxRange(selection)
      for (index, original) in lines.dropLast(dropUnderline ? 1 : 0).enumerated() {
        var line = original
        line.apply(format, remove: remove, number: index + 1, syntax: syntax)
        let replacement = line.source
        let length = replacement.utf16.count
        let delta = length - original.source.utf16.count
        if lower >= start { lower = max(start, lower + delta) }
        if upper >= start { upper = max(start, upper + delta) }
        start += length
        updated += replacement
      }
      if dropUnderline {
        updated.removeLast()  // The newline before the underline.
        let end = lineRange.location + updated.utf16.count
        lower = min(lower, end)
        upper = min(upper, end)
      }
      if selection.length > 0 && selection.location == lineRange.location {
        lower = lineRange.location
      }
      return MarkdownEdit(range: lineRange, replacement: updated, selection: NSRange(lower..<upper))
    }
  }

  private static func lineBounds(in text: NSString, covering range: NSRange)
    -> (content: NSRange, newline: String)
  {
    var start = 0
    var end = 0
    var contentsEnd = 0
    text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: range)
    let content = NSRange(start..<contentsEnd)
    // On the last unterminated line, borrow the preceding line's separator.
    if end == contentsEnd, start > 0 {
      text.getLineStart(
        nil, end: &end, contentsEnd: &contentsEnd, for: NSRange((start - 1)..<start))
    }
    let newline = end > contentsEnd ? text.substring(with: NSRange(contentsEnd..<end)) : "\n"
    return (content, newline)
  }

  /// Let UIKit insert ordinary newlines and keep the document's other line endings intact.
  static func lineBreak(
    in source: String, selection: NSRange, style: @autoclosure () -> MarkdownStyle
  ) -> Self? {
    let text = source as NSString
    let (line, newline) = lineBounds(in: text, covering: selection)

    func insert(_ string: String) -> Self {
      Self(
        range: selection, replacement: string,
        selection: NSRange(location: selection.location + string.utf16.count, length: 0))
    }

    guard selection.length == 0, selection.location == NSMaxRange(line),
      let parsed = Line.parse(text.substring(with: line)).first, !parsed.marker.isEmpty,
      style().canContinueList(
        markerAt: line.location + parsed.prefix.utf16.count, caret: NSMaxRange(line))
    else { return newline == "\n" ? nil : insert(newline) }

    if parsed.body.isEmpty, parsed.heading.isEmpty {
      return Self(
        range: line, replacement: parsed.quotes,
        selection: NSRange(location: line.location + parsed.quotes.utf16.count, length: 0))
    }
    var marker = parsed.marker.trimmingCharacters(in: .whitespaces)
    if let number = Int(marker.dropLast()), let delimiter = marker.last {
      marker = "\(number + 1)\(delimiter)"
    }
    let task = parsed.task.isEmpty ? "" : "[ ] "
    return insert(newline + parsed.prefix + marker + " " + task)
  }
}
