import Foundation
import Markdown

extension Character {
  fileprivate var isTablePadding: Bool { isASCII && isWhitespace }
}

extension MarkdownEdit {
  typealias Alignment = Table.ColumnAlignment

  /// Only edit rectangular source tables. GFM may fill missing cells or ignore extra cells
  /// when rendering them, which would lose source text if we rewrote the rendered table.
  struct TableEdit {
    private struct Row {
      var left = ""
      var cells: [String] = []
      var right = ""
      var end = ""

      var text: String { left + cells.joined(separator: "|") + right + end }

      init?(_ row: some TableCellContainer, line: Substring, in document: MarkdownSource) {
        let body = line.drop { $0 == ">" || $0 == " " || $0 == "\t" }
        var rest = line
        for cell in row.cells {
          // Missing cells have no source range. Extra cells remain after the last range.
          guard var content = document.tableCell(cell, in: row, content: body),
            rest.startIndex <= content.startIndex
          else { return nil }
          let before = rest[..<content.startIndex]
          if cells.isEmpty {
            let opening = body[..<content.startIndex]
            guard opening.isEmpty || opening == "|" else { return nil }
            left = String(before)
          } else if before != "|" {
            return nil
          }
          // cmark includes the closing pipe in the range of an empty cell.
          if content.last == "|", content.dropLast().allSatisfy(\.isTablePadding) {
            content = content.dropLast()
          }
          cells.append(String(content))
          rest = rest[content.endIndex...]
        }
        guard rest.isEmpty || (rest.first == "|" && rest.dropFirst().allSatisfy(\.isTablePadding))
        else { return nil }
        right = String(rest)
      }

      // The parser validates the delimiter row but provides no node for its markers.
      init(delimiters line: Substring) {
        let body = line.drop { $0 == ">" || $0.isTablePadding }
        left = String(line[..<body.startIndex])
        cells = body.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        if cells.first == "" {
          left += "|"
          cells.removeFirst()
        }
        if cells.last?.allSatisfy(\.isTablePadding) == true {
          right = "|" + cells.removeLast()
        }
      }

      func start(of column: Int) -> Int {
        left.utf16.count + cells.prefix(column).reduce(0) { $0 + $1.utf16.count + 1 }
      }
    }

    private let range: NSRange
    private let rows: [Row]
    private let row: Int
    private let column: Int
    let inCell: Bool
    let alignment: Alignment?

    init?(_ table: Table, in document: MarkdownSource, selection: NSRange) {
      guard let range = document.range(of: table), let bounds = Range(range, in: document.source),
        selection.location >= range.location, NSMaxRange(selection) <= NSMaxRange(range)
      else { return nil }

      let indices = document.rows(covering: range)
      var lines = Array(document.lines[indices])
      guard lines.count == table.body.childCount + 2 else { return nil }
      let quotes = lines[0][..<bounds.lowerBound].count { $0 == ">" }
      lines[0] = lines[0][bounds.lowerBound...]
      lines[lines.count - 1] = lines[lines.count - 1][..<bounds.upperBound]
      guard let header = Row(table.head, line: lines[0], in: document) else { return nil }
      var rows = [header, Row(delimiters: lines[1])]
      for (node, line) in zip(table.body.rows, lines.dropFirst(2)) {
        guard let body = Row(node, line: line, in: document),
          body.left.count(where: { $0 == ">" }) == quotes
        else { return nil }
        rows.append(body)
      }
      let alignments = table.columnAlignments
      guard !alignments.isEmpty, rows.allSatisfy({ $0.cells.count == alignments.count })
      else { return nil }
      for index in rows.indices.dropLast() {
        rows[index].end = String(document.source[lines[index].endIndex])
      }

      let row = document.rows(covering: selection).lowerBound - indices.lowerBound
      let line = rows[row]
      let position = selection.location - lines[row].startIndex.utf16Offset(in: document.source)
      var column = 0
      var next = line.left.utf16.count
      for cell in line.cells.dropLast() {
        next += cell.utf16.count + 1
        if position < next { break }
        column += 1
      }
      let start = line.start(of: column)
      let withinCell =
        position >= start && position + selection.length <= start + line.cells[column].utf16.count
      guard selection.length == 0 || withinCell else { return nil }
      inCell = row != 1 && withinCell
      alignment = alignments[column]
      self.range = range
      self.rows = rows
      self.row = row
      self.column = column
    }

    func canApply(_ command: Command) -> Bool {
      switch command {
      case .addRow, .addColumn, .align: return true
      case .removeRow:
        return row > 1 && rows[row].cells.allSatisfy { $0.allSatisfy(\.isTablePadding) }
      case .removeColumn:
        return rows[0].cells.count > 1
          && rows.indices.allSatisfy {
            $0 == 1 || rows[$0].cells[column].allSatisfy(\.isTablePadding)
          }
      default: return false
      }
    }

    func edit(_ command: Command, newline: String) -> MarkdownEdit? {
      guard canApply(command) else { return nil }
      var result = rows
      var targetRow = row
      var targetColumn = column
      switch command {
      case .addRow:
        targetRow = max(row, 1) + 1
        var empty = rows[targetRow - 1]
        if !empty.left.hasSuffix("|") { empty.left += "|" }
        empty.right = "|"
        empty.cells = Array(repeating: "  ", count: empty.cells.count)
        if empty.end.isEmpty { result[targetRow - 1].end = newline }
        result.insert(empty, at: targetRow)
      case .removeRow:
        let removed = result.remove(at: row)
        if row == result.count {
          result[row - 1].end = removed.end
          targetRow = row == 2 ? 0 : row - 1
        }
      case .addColumn, .removeColumn:
        let add = command == .addColumn
        for index in result.indices {
          if add {
            // A trailing backslash would escape the new pipe in GFM.
            if result[index].cells[column].hasSuffix("\\") { result[index].cells[column] += " " }
            result[index].cells.insert(index == 1 ? " --- " : "  ", at: column + 1)
          } else {
            result[index].cells.remove(at: column)
          }
          // Outer pipes disambiguate a single column and empty edge cells.
          let cells = result[index].cells
          if !result[index].left.hasSuffix("|")
            && (cells.count == 1 || cells[0].allSatisfy(\.isTablePadding))
          {
            result[index].left += "|"
          }
          if result[index].right.isEmpty
            && (cells.count == 1 || cells.last?.allSatisfy(\.isTablePadding) == true)
          {
            result[index].right = cells.last?.hasSuffix("\\") == true ? " |" : "|"
          }
        }
        targetColumn = add ? column + 1 : min(column, result[0].cells.count - 1)
        if row == 1 { targetRow = 0 }
      case .align(let choice):
        let cell = result[1].cells[column]
        let dashes = cell.filter { $0 == "-" }
        let left = choice != alignment && choice != .right ? ":" : ""
        let right = choice != alignment && choice != .left ? ":" : ""
        result[1].cells[column] = cell.replacing(/\S+/, with: left + dashes + right)
      default: return nil
      }
      // Setext underlines and list markers take precedence over table delimiters.
      let delimiter = result[1]
      if !delimiter.left.hasSuffix("|") {
        let first = delimiter.cells[0]
        let underline =
          delimiter.cells.count == 1 && delimiter.right.isEmpty && !first.contains(":")
        if underline || first.wholeMatch(of: /[ \t]*-[ \t]+/) != nil {
          result[1].left += "|"
        }
      }
      let line = result[targetRow]
      let cell = line.cells[targetColumn]
      let offset =
        result.prefix(targetRow).reduce(0) { $0 + $1.text.utf16.count }
        + line.start(of: targetColumn) + (cell.first == " " ? 1 : 0)
      return MarkdownEdit(
        range: range, replacement: result.map(\.text).joined(),
        selection: NSRange(location: range.location + offset, length: 0))
    }
  }
}
