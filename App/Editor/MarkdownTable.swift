import Foundation

extension MarkdownEdit {
  enum Alignment: String, CaseIterable {
    case left = ":---"
    case center = ":---:"
    case right = "---:"
  }

  /// Only edit rectangular source tables. GFM may fill missing cells or ignore extra cells
  /// when rendering them, which would lose source text if we rewrote the rendered table.
  struct TableEdit {
    private struct Row {
      var left = ""
      var cells: [String] = []
      var right = ""
      var end: String

      var text: String { left + cells.joined(separator: "|") + right + end }

      init(_ line: Substring, end: String) {
        self.end = end
        var start = line.startIndex
        var escaped = false
        for index in line.indices {
          if line[index] == "|", !escaped {
            cells.append(String(line[start..<index]))
            start = line.index(after: index)
          }
          escaped = !escaped && line[index] == "\\"
        }
        cells.append(String(line[start...]))
        if cells.count > 1 && cells[0].allSatisfy(\.isWhitespace) {
          left = cells.removeFirst() + "|"
        }
        if cells.count > 1 && cells.last?.allSatisfy(\.isWhitespace) == true {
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

    init?(text: NSString, range: NSRange, columns: Int, selection: NSRange) {
      guard columns > 0, selection.location >= range.location,
        NSMaxRange(selection) <= NSMaxRange(range)
      else { return nil }
      let raw = text.substring(with: range)
      let lines = raw.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
      let rows = lines.map { line in
        Row(line, end: line.endIndex == raw.endIndex ? "" : String(raw[line.endIndex]))
      }
      guard rows.count >= 2, rows.allSatisfy({ $0.cells.count == columns }),
        rows[1].cells.allSatisfy({ $0.wholeMatch(of: /[ \t]*:?-+:?[ \t]*/) != nil })
      else { return nil }
      let offset = selection.location - range.location
      guard let row = lines.lastIndex(where: { $0.startIndex.utf16Offset(in: raw) <= offset })
      else { return nil }
      let line = rows[row]
      let position = offset - lines[row].startIndex.utf16Offset(in: raw)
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
      self.range = range
      self.rows = rows
      self.row = row
      self.column = column
    }

    var alignment: Alignment? {
      let marker = rows[1].cells[column].trimmingCharacters(in: .whitespaces)
      if marker.hasPrefix(":") { return marker.hasSuffix(":") ? .center : .left }
      return marker.hasSuffix(":") ? .right : nil
    }

    func canApply(_ command: Command) -> Bool {
      switch command {
      case .addRow, .addColumn, .align: return true
      case .removeRow:
        return row > 1 && rows[row].cells.allSatisfy { $0.allSatisfy(\.isWhitespace) }
      case .removeColumn:
        return rows[0].cells.count > 1
          && rows.indices.allSatisfy {
            $0 == 1 || rows[$0].cells[column].allSatisfy(\.isWhitespace)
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
        empty.left = "|"
        empty.right = "|"
        empty.cells = Array(repeating: "  ", count: empty.cells.count)
        result[targetRow - 1].end = newline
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
            result[index].cells.insert(index == 1 ? " --- " : "  ", at: column + 1)
          } else {
            result[index].cells.remove(at: column)
          }
          // Outer pipes disambiguate a single column and empty edge cells.
          let cells = result[index].cells
          if result[index].left.isEmpty && (cells.count == 1 || cells[0].allSatisfy(\.isWhitespace))
          {
            result[index].left = "|"
          }
          if result[index].right.isEmpty
            && (cells.count == 1 || cells.last?.allSatisfy(\.isWhitespace) == true)
          {
            result[index].right = "|"
          }
        }
        targetColumn = add ? column + 1 : min(column, result[0].cells.count - 1)
        if row == 1 { targetRow = 0 }
      case .align(let choice):
        let marker = alignment == choice ? "---" : choice.rawValue
        result[1].cells[column] = result[1].cells[column].replacing(/:?-+:?/, with: marker)
      default: return nil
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
