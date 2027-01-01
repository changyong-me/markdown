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

  @Test
  func malformedRowCannotDropUnrenderedCells() {
    let source = "| A | B |\n| - | - |\n| a | b | c |"
    let context = MarkdownEdit.Context(document: MarkdownSource(source), selection: NSRange(2..<2))
    #expect(context.edit(.addColumn) == nil)
    #expect(context.edit(.removeColumn) == nil)
  }
}
