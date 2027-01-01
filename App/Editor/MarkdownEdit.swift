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
    private let selection: NSRange
    private let text: NSString
    private let syntax: Syntax
    private let grid: TableEdit?

    var inTable: Bool { syntax.table != nil }

    init(document: MarkdownSource, selection: NSRange) {
      text = document.source as NSString
      self.selection = selection
      syntax = Syntax(document: document, selection: selection)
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
          guard title.range == syntax.lineRange else { return false }
          if case .heading(let level) = format { return level == title.level }
          if format == .body { return false }
        }
        return syntax.lines.allSatisfy { $0.has(format) }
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
          guard title.range == syntax.lineRange else { return false }
          switch format {
          case .body, .quote, .heading(.h1), .heading(.h2): return true
          case .heading: return syntax.lines.count == 2  // ATX needs a single title line.
          default: return false
          }
        }
        switch format {
        case .indent, .outdent:
          guard let first = syntax.lines.first, let item = first.item,
            syntax.lines.allSatisfy({ $0.item?.prefix == item.prefix })
          else { return false }
          return format == .indent ? syntax.previousItem != nil : !first.indent.isEmpty
        case .quote: return !isActive(command) || syntax.lines.contains(where: \.hasQuoteMarker)
        case .heading: return syntax.lines.allSatisfy { !$0.has(.checklist) }
        case .checklist: return syntax.lines.allSatisfy(\.canApplyChecklist)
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
      let newline = syntax.newline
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
        let ticks = Self.backticks(around: text.substring(with: syntax.lineRange), minimum: 3)
        return wrap(syntax.lineRange, left: ticks + newline, right: newline + ticks)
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
      let newline = syntax.newline
      let position = NSMaxRange(syntax.lineRange)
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
      let lineRange = syntax.lineRange
      let lines = syntax.lines
      let remove = isActive(.lines(format))
      if syntax.setext != nil, !remove, case .heading(let level) = format,
        level == .h1 || level == .h2, let underline = lines.last?.source
      {
        let end = NSMaxRange(lineRange)
        return MarkdownEdit(
          range: NSRange((end - underline.utf16.count)..<end),
          replacement: String(underline).replacing(/[=-]/, with: level == .h1 ? "=" : "-"),
          selection: selection)
      }
      let dropUnderline = syntax.setext != nil && format != .quote
      var toBody = format == .body
      if case .heading = format { toBody = remove }
      var updated = ""
      var next = lineRange.location
      var shift = 0
      var lower = selection.location
      var upper = NSMaxRange(selection)

      // Map each endpoint only across the markers that precede it. A closing ATX
      // delimiter, for example, does not move the selected heading text.
      func replace(_ token: Substring, with replacement: String) {
        let range = NSRange(token.startIndex..<token.endIndex, in: token.base)
        updated += text.substring(with: NSRange(next..<range.location))
        updated += replacement
        next = NSMaxRange(range)
        let position = range.location + shift
        let delta = replacement.utf16.count - range.length
        if lower >= position { lower = max(position, lower + delta) }
        if upper >= position { upper = max(position, upper + delta) }
        shift += delta
      }

      for (index, line) in lines.enumerated() {
        if dropUnderline, index > 0, index == lines.count - 1 {
          let last = lines[index - 1].source
          replace(last.base[last.endIndex..<line.source.endIndex], with: "")
        } else {
          line.apply(format, remove: remove, number: index + 1, syntax: syntax, replace: replace)
        }
        if toBody, let gap = syntax.headingSeparators[line.source.endIndex] {
          let end = gap.startIndex.utf16Offset(in: gap.base)
          updated += text.substring(with: NSRange(next..<end))
          updated += gap
          next = end
          // A caret at the end of the title stays before the new blank line.
          if upper > end + shift { upper += gap.utf16.count }
          shift += gap.utf16.count
        }
      }
      updated += text.substring(with: NSRange(next..<NSMaxRange(lineRange)))
      if selection.length > 0 && selection.location == lineRange.location {
        lower = lineRange.location
      }
      return MarkdownEdit(range: lineRange, replacement: updated, selection: NSRange(lower..<upper))
    }

    /// Let UIKit insert ordinary newlines and keep the document's other line endings intact.
    func lineBreak() -> MarkdownEdit? {
      let newline = syntax.newline
      func insert(_ string: String) -> MarkdownEdit {
        MarkdownEdit(
          range: selection, replacement: string,
          selection: NSRange(location: selection.location + string.utf16.count, length: 0))
      }

      guard selection.length == 0, selection.location == NSMaxRange(syntax.lineRange),
        !syntax.inCodeBlock, syntax.lines.count == 1,
        let line = syntax.lines.first, let item = line.item
      else { return newline == "\n" ? nil : insert(newline) }

      if (item.task ?? item.marker).endIndex == line.source.endIndex {
        let prefix = item.prefix.dropLast(line.indent.count)
        return MarkdownEdit(
          range: syntax.lineRange, replacement: String(prefix),
          selection: NSRange(location: syntax.lineRange.location + prefix.utf16.count, length: 0))
      }
      return insert(newline + item.next)
    }
  }
}
