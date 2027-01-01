import Foundation
import Testing

@testable import MarkdownApp

struct MarkdownTableTests {
  @Test(arguments: ["\n", "\r\n", "\r"])
  func insertsTableBelowTextAndStartsInTheFirstCell(newline: String) throws {
    let source = "설명" + newline
    let end = NSRange(location: source.utf16.count, length: 0)
    let edit = try #require(
      MarkdownEdit.Context(document: MarkdownSource(source), selection: end).edit(.table))
    let result = source + edit.replacement
    let lines = ["설명", "", "| 열 1 | 열 2 |", "| --- | --- |", "|  |  |", "", ""]
    #expect(result == lines.joined(separator: newline))
    #expect((result as NSString).substring(from: edit.selection.location).hasPrefix(" |  |"))
    let context = MarkdownEdit.Context(document: MarkdownSource(result), selection: edit.selection)
    #expect(context.inTable)
    #expect(!context.canApply(.table))
    #expect(context.canApply(.removeRow))
    #expect(!context.canApply(.removeColumn))
  }

  @Test(arguments: [MarkdownEdit.Command.addRow, .addColumn])
  func addsAndRemovesOnlyEmptyCells(command: MarkdownEdit.Command) throws {
    let source = "앞\r\n\r\n| 구분 | 가격 |\r\n| --- | ---: |\r\n| 🍊\\|🍐 | 500 |\r\n\r\n뒤"
    let selection = (source as NSString).range(of: "500")
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: selection)
    #expect(context.isActive(.align(.right)))
    #expect(context.edit(.removeRow) == nil)
    #expect(context.edit(.removeColumn) == nil)
    let edit = try #require(context.edit(command))
    let result = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    let inserted = MarkdownEdit.Context(document: MarkdownSource(result), selection: edit.selection)
    let undo = try #require(inserted.edit(command == .addRow ? .removeRow : .removeColumn))
    #expect(
      (result as NSString).replacingCharacters(in: undo.range, with: undo.replacement) == source)
  }

  @Test
  func onlyInsertsInlineContentInsideTableCells() {
    let header = "| A | B |"
    let source = header + "\n| --- | --- |"
    for edge in [0, header.utf16.count] {
      let outside = MarkdownEdit.Context(
        document: MarkdownSource(source), selection: NSRange(edge..<edge))
      let position = edge == 0 ? edge + 1 : edge - 1
      let inside = MarkdownEdit.Context(
        document: MarkdownSource(source), selection: NSRange(position..<position))
      for command in [MarkdownEdit.Command.link, .image, .surround(.bold)] {
        #expect(!outside.canApply(command))
        #expect(outside.edit(command) == nil)
        #expect(inside.edit(command) != nil)
      }
      #expect(outside.edit(.addRow) != nil)
      #expect(outside.edit(.addColumn) != nil)
    }
  }

  @Test
  func alignmentOnlyChangesTheCurrentColumnDelimiter() throws {
    let source = "상품 | 지역\n--- | :---\n사과 | 대구"
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "대구"))
    #expect(context.isActive(.align(.left)))
    let edit = try #require(context.edit(.align(.center)))
    #expect(edit.replacement == "상품 | 지역\n--- | :---:\n사과 | 대구")
    let after = MarkdownEdit.Context(
      document: MarkdownSource(edit.replacement), selection: edit.selection)
    #expect(after.isActive(.align(.center)))
    #expect(after.edit(.align(.center))?.replacement == "상품 | 지역\n--- | ---\n사과 | 대구")
  }

  @Test(arguments: [
    ("| A |\n:---:", MarkdownEdit.Command.align(.center), "| A |\n|---"),
    ("A | B\n-: | ---", .align(.right), "A | B\n|- | ---"),
  ])
  func clearsAlignment(source: String, command: MarkdownEdit.Command, expected: String) throws {
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "A"))
    let edit = try #require(context.edit(command))
    #expect(edit.replacement == expected)
    let after = MarkdownEdit.Context(
      document: MarkdownSource(edit.replacement), selection: edit.selection)
    #expect(after.inTable)
  }

  @Test
  func escapedTablePipeBelongsToTheFirstColumn() throws {
    let source = "가|나\n---|---:\na\\\\|b|c"
    let document = MarkdownSource(source)
    let text = source as NSString
    let second = MarkdownEdit.Context(document: document, selection: text.range(of: "c"))
    #expect(second.isActive(.align(.right)))
    let edit = try #require(second.edit(.align(.left)))
    let after = text.replacingCharacters(in: edit.range, with: edit.replacement)
    #expect(after == "가|나\n---|:---\na\\\\|b|c")
    #expect(
      edit.selection == NSRange(location: (after as NSString).range(of: "c").location, length: 0))
    let first = MarkdownEdit.Context(document: document, selection: text.range(of: "a\\\\|b"))
    let bold = try #require(first.edit(.surround(.bold)))
    #expect(
      text.replacingCharacters(in: bold.range, with: bold.replacement)
        == "가|나\n---|---:\n**a\\\\|b**|c")
    let both = MarkdownEdit.Context(document: document, selection: text.range(of: "b|c"))
    #expect(both.edit(.surround(.bold)) == nil)
  }

  @Test
  func addingARowToAListTablePreservesItsIndentation() throws {
    let source = "- | A | B |\n  |---|---|\n  | x | y |"
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "x"))
    let edit = try #require(context.edit(.addRow))
    let after = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    #expect(after == source + "\n  |  |  |")
    #expect((after as NSString).substring(from: edit.selection.location) == " |  |")
    let inserted = MarkdownEdit.Context(document: MarkdownSource(after), selection: edit.selection)
    let undo = try #require(inserted.edit(.removeRow))
    #expect(
      (after as NSString).replacingCharacters(in: undo.range, with: undo.replacement) == source)
  }

  @Test
  func quotedTableKeepsMarkerWidthsPaddingAndLineEndings() throws {
    let source = "> A | B\r\n> :----\t|  -:  \n> x | y"
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "B"))
    #expect(context.isActive(.align(.right)))
    let edit = try #require(context.edit(.align(.center)))
    let after = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    #expect(after == "> A | B\r\n> :----\t|  :-:  \n> x | y")
    let add = try #require(context.edit(.addRow))
    let inserted = (source as NSString).replacingCharacters(in: add.range, with: add.replacement)
    #expect(inserted == "> A | B\r\n> :----\t|  -:  \n> |  |  |\n> x | y")
    let added = MarkdownEdit.Context(document: MarkdownSource(inserted), selection: add.selection)
    let undo = try #require(added.edit(.removeRow))
    #expect(
      (inserted as NSString).replacingCharacters(in: undo.range, with: undo.replacement) == source)
  }

  @Test
  func indentedEmptyRowCanBeRemoved() throws {
    let source = "b | c\n-- | --\n  |     | |"
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "     "))
    let edit = try #require(context.edit(.removeRow))
    #expect(edit.replacement == "b | c\n-- | --")
  }

  @Test(arguments: [("", "  "), ("  ", "")])
  func locatesUnicodeCellsWhenIndentationChanges(header: String, body: String) throws {
    let source = "\(header)가 | 나\n\(header)-- | --:\n\(body)| 🥒 | 사과 |"
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "사과"))
    #expect(context.isActive(.align(.right)))
    let edit = try #require(context.edit(.align(.center)))
    let after = (source as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    #expect(after == "\(header)가 | 나\n\(header)-- | :--:\n\(body)| 🥒 | 사과 |")
    #expect((after as NSString).substring(from: edit.selection.location) == "사과 |")
  }

  @Test
  func emptyColumnBetweenAdjacentPipesCanBeRemoved() throws {
    let source = "| A || C |\n|----|:-|---|\n| x || z |"
    let position = (source as NSString).range(of: "||").location + 1
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: NSRange(position..<position))
    #expect(context.isActive(.align(.left)))
    let edit = try #require(context.edit(.removeColumn))
    #expect(edit.replacement == "| A | C |\n|----|---|\n| x | z |")
  }

  @Test
  func nonbreakingSpaceIsCellContent() {
    let source = "| | B |\n|-|-|\n|\u{a0}| |"
    let context = MarkdownEdit.Context(
      document: MarkdownSource(source), selection: (source as NSString).range(of: "\u{a0}"))
    #expect(context.canApply(.addColumn))
    #expect(context.edit(.removeRow) == nil)
    #expect(context.edit(.removeColumn) == nil)
  }

  @Test(arguments: ["| a | b | c |", "| a | b ||", "| a |"])
  func malformedRowCannotDropUnrenderedCells(row: String) {
    let source = "| A | B |\n| - | - |\n" + row
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(2..<2))
    #expect(context.inTable)
    #expect(context.edit(.addColumn) == nil)
    #expect(context.edit(.removeColumn) == nil)
    #expect(context.edit(.addRow) == nil)
    #expect(context.edit(.align(.left)) == nil)
  }

  @Test(arguments: ["abc", ""])
  func removesInlineCodeOnlyInAValidCell(content: String) {
    let header = "| `\(content)` | B |\n| - | - |\n"
    let caret = NSRange(3..<3)
    let command = MarkdownEdit.Command.surround(.inlineCode)
    let valid = MarkdownEdit.Context(
      document: MarkdownSource(header + "| a | b |"), selection: caret)
    let malformed = MarkdownEdit.Context(
      document: MarkdownSource(header + "| a | b | c |"), selection: caret)
    #expect(valid.edit(command)?.replacement == content)
    #expect(!malformed.canApply(command))
    #expect(malformed.edit(command) == nil)
  }
}
