import Foundation
import Markdown

enum MarkdownFormatter {
  private enum Failure: Error {
    case invalidSourceRange, changedStructure
  }

  nonisolated static func format(_ source: String) throws -> String {
    let content = source.drop(while: { $0 == "\u{FEFF}" })
    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: isLineEnding)
    let first = bodyStart(in: lines)
    guard first < lines.count else { return source }

    let body = source[lines[first].startIndex...]
    let document = Document(parsing: String(body), options: .disableSmartOpts)
    guard !document.isEmpty else { return source }
    let newline = String(body.first(where: isLineEnding) ?? "\n")
    let hasDefinitions = body.contains("]:")
    var result = ""
    var cursor = body.startIndex

    // Work in whole lines so indentation and unparsed source between blocks survive.
    var blocks = document.children.makeIterator()
    var next = blocks.next()
    while let block = next {
      next = blocks.next()
      guard let range = block.range else { throw Failure.invalidSourceRange }
      let lower = first + range.lowerBound.line - 1
      // A Setext heading's reported range can include the next block's first line.
      let nextLine = next?.range?.lowerBound.line ?? (lines.count - first + 1)
      let upper = first + min(range.upperBound.line, nextLine - 1) - 1
      guard lower >= first, lower <= upper, upper < lines.count,
        lines[lower].startIndex >= cursor,
        let last = lines[lower...upper].last(where: { !$0.allSatisfy(isBlank) })
      else { throw Failure.invalidSourceRange }

      let start = lines[lower].startIndex
      let gap = source[cursor..<start]
      if cursor != body.startIndex && gap.allSatisfy(isBlank) {
        result += newline + newline
      } else {
        result += gap
      }
      let original = source[start..<last.endIndex]
      result += format(block, original: original, newline: newline, hasDefinitions: hasDefinitions)
      cursor = last.endIndex
    }
    result += source[cursor...]
    if result.utf8.elementsEqual(body.utf8) { return source }

    // Even individually valid replacements can merge adjacent lists or change references.
    guard document.hasSameStructure(as: Document(parsing: result, options: .disableSmartOpts))
    else { throw Failure.changedStructure }
    return String(source[..<body.startIndex]) + result
  }

  private static func format(
    _ block: Markup, original: Substring, newline: String, hasDefinitions: Bool
  ) -> String {
    // Rewriting a separator as --- can create a front matter boundary.
    if block is ThematicBreak { return String(original) }
    // Definitions may be folded into a paragraph's source range without an AST node.
    guard !original.contains("]:"), !original.contains("\0"), !preserveSource(of: block)
    else { return String(original) }

    let start = (block as? OrderedList)?.startIndex ?? 1
    let options = MarkupFormatter.Options(
      orderedListNumerals: .incrementing(start: start), thematicBreakLength: 3)
    // Nested quotes can emit a leading newline. The document already handles that gap.
    let formatted = block.detachedFromParent.format(options: options)
      .drop(while: isLineEnding)
      .replacingOccurrences(of: "\n", with: newline)
    guard formatted != original else { return String(original) }

    // swift-markdown drops list tightness, so structure alone misses blank line changes.
    if containsList(block), blankLines(in: original) != blankLines(in: formatted[...]) {
      return String(original)
    }

    // A reference link would become an inline link. Check whether the block needs
    // definitions from elsewhere in the document to resolve its links.
    if hasDefinitions && original.contains("[") && !matches(block, source: String(original)) {
      return String(original)
    }
    return matches(block, source: formatted) ? formatted : String(original)
  }

  private static func matches(_ block: Markup, source: String) -> Bool {
    // Check link titles, inline code and literal escapes after printing.
    let parsed = Document(parsing: source, options: .disableSmartOpts)
    guard parsed.childCount == 1, let replacement = parsed.child(at: 0) else { return false }
    return block.hasSameStructure(as: replacement)
  }

  private static func containsList(_ block: Markup) -> Bool {
    if block is ListItemContainer { return true }
    return block is BlockQuote && block.children.contains(where: containsList)
  }

  private static func blankLines(in source: Substring) -> [Int] {
    let lines = source.split(omittingEmptySubsequences: false, whereSeparator: isLineEnding)
    return lines.indices.filter { lines[$0].allSatisfy { isBlank($0) || $0 == ">" } }
  }

  private static func preserveSource(of node: Markup) -> Bool {
    // Extra table cells disappear during parsing. The formatter trims empty
    // lines from code and HTML blocks, including those nested inside lists.
    switch node {
    case is Table, is CodeBlock, is HTMLBlock:
      return true
    default:
      return node.children.contains(where: preserveSource)
    }
  }

  private static func bodyStart(in lines: [Substring]) -> Int {
    guard let marker = lines.first?.trimmingCharacters(in: .whitespaces),
      marker == "---" || marker == "+++"
    else { return 0 }
    for index in lines.indices.dropFirst() {
      // An indented separator can be part of a YAML multiline value.
      guard lines[index].first?.isWhitespace == false else { continue }
      let line = lines[index].trimmingCharacters(in: .whitespaces)
      guard line == marker || (marker == "---" && line == "...") else { continue }

      // A marker inside a fence or raw HTML belongs to that block, not the header.
      let prefix = lines[...index].joined(separator: "\n")
      let document = Document(parsing: prefix, options: .disableSmartOpts)
      var blocks = document.children.reversed().makeIterator()
      let last = blocks.next()
      return last is CodeBlock || last is HTMLBlock ? 0 : index + 1
    }
    return 0
  }

  private static func isLineEnding(_ character: Character) -> Bool {
    character == "\n" || character == "\r" || character == "\r\n"
  }

  private static func isBlank(_ character: Character) -> Bool {
    character == " " || character == "\t" || isLineEnding(character)
  }
}
