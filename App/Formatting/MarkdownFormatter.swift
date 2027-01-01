import Foundation
import Markdown

enum MarkdownFormatter {
  private enum Failure: Error {
    case invalidSourceRange, changedStructure
  }

  struct Result {
    let text: String
    fileprivate let positions: [(before: Int, after: Int)]

    func selection(_ range: NSRange) -> NSRange {
      let updated = text as NSString
      func offset(_ position: Int) -> Int {
        guard position != NSNotFound else { return updated.length }
        var lower = 0
        var upper = positions.count
        while lower < upper {
          let mid = (lower + upper) / 2
          if positions[mid].before <= position {
            lower = mid + 1
          } else {
            upper = mid
          }
        }
        // Removed padding collapses at the next token. Never split a composed character.
        let previous = lower > 0 ? positions[lower - 1] : (before: 0, after: 0)
        let limit = lower < positions.count ? positions[lower].after : updated.length
        let mapped = min(previous.after + (position - previous.before), limit)
        guard mapped < updated.length else { return updated.length }
        return updated.rangeOfComposedCharacterSequence(at: mapped).location
      }
      return NSRange(offset(range.location)..<offset(NSMaxRange(range)))
    }
  }

  nonisolated static func format(_ source: String) throws -> Result {
    let content = source.drop(while: { $0 == "\u{FEFF}" })
    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: isLineEnding)
    let first = bodyStart(in: lines)
    guard first < lines.count else { return Result(text: source, positions: []) }

    let body = source[lines[first].startIndex...]
    let input = MarkdownSource(String(body))
    guard !input.document.isEmpty else { return Result(text: source, positions: []) }
    let newline = String(body.first(where: isLineEnding) ?? "\n")
    let hasDefinitions = body.contains("]:")
    var result = ""
    var cursor = body.startIndex
    var alignment = Alignment(input: input, prefixLength: body.startIndex.utf16Offset(in: source))

    // Work in whole lines so indentation and unparsed source between blocks survive.
    var blocks = input.document.children.makeIterator()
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
        let spacing = newline + newline
        alignment.align(gap, with: spacing)
        result += spacing
      } else {
        result += gap
      }
      let original = source[start..<last.endIndex]
      if let replacement = format(
        block, original: original, newline: newline, hasDefinitions: hasDefinitions)
      {
        alignment.align(block, original: original, with: replacement)
        result += replacement.parsed.source
      } else {
        result += original
      }
      cursor = last.endIndex
    }
    result += source[cursor...]
    if result.utf8.elementsEqual(body.utf8) { return Result(text: source, positions: []) }

    // Even individually valid replacements can merge adjacent lists or change references.
    guard input.document.hasSameStructure(as: Document(parsing: result, options: .disableSmartOpts))
    else { throw Failure.changedStructure }
    return Result(text: String(source[..<body.startIndex]) + result, positions: alignment.positions)
  }

  private typealias ParsedBlock = (parsed: MarkdownSource, block: Markup)

  private struct Alignment {
    let input: MarkdownSource
    let prefixLength: Int
    var positions: [(before: Int, after: Int)] = []
    var entities: [Substring: String] = [:]

    private var shift: Int { positions.last.map { $0.after - $0.before } ?? 0 }

    // Copied source keeps the previous displacement. Only record changes to it.
    private mutating func record(_ before: Int, _ after: Int) {
      guard after - before != shift else { return }
      if let last = positions.last, before < last.before || after < last.after { return }
      positions.append((before, after))
    }

    mutating func align(_ gap: Substring, with spacing: String) {
      let start = gap.startIndex.utf16Offset(in: gap.base)
      record(gap.endIndex.utf16Offset(in: gap.base), start + shift + spacing.utf16.count)
    }

    mutating func align(_ block: Markup, original: Substring, with replacement: ParsedBlock) {
      let source = original.base
      let output = replacement.parsed
      let start = original.startIndex.utf16Offset(in: source)
      let end = original.endIndex.utf16Offset(in: source)
      let base = start + shift
      var previous = (before: start, after: 0)

      func anchor(_ before: Int, _ after: Int) {
        guard previous.before <= before, previous.after <= after, before <= end else { return }
        let old = NSRange(previous.before..<before)
        let new = NSRange(previous.after..<after)
        if old.length > 0, new.length > 0,
          let a = Range(old, in: source), let b = Range(new, in: output.source),
          !source[a].utf8.elementsEqual(output.source[b].utf8)
        {
          alignSpelling(source[a], output.source[b], base: base)
        }
        record(before, base + after)
        previous = (before, after)
      }

      // cmark can report continuation text relative to the first line's indentation.
      // Keep those lines with their paragraph instead of trusting a shifted text range.
      func visit(_ before: Markup, _ after: Markup) {
        if before is InlineMarkup,
          before.range?.upperBound.line != before.parent?.range?.lowerBound.line
        {
          return
        }
        let old = input.range(of: before)
        let new = output.range(of: after)
        if let old, let new { anchor(prefixLength + old.location, new.location) }
        // A text range can include the spaces that spell a following hard break.
        if before is Markdown.Text { return }
        for (a, b) in zip(before.children, after.children) { visit(a, b) }
        if let old, let new { anchor(prefixLength + NSMaxRange(old), NSMaxRange(new)) }
      }
      visit(block, replacement.block)
      anchor(end, output.source.utf16.count)
    }

    // swift-markdown combines entities and adjacent prose into a single text node.
    // Match each whole spelling before looking for unchanged text, even when both start with &.
    private mutating func alignSpelling(_ before: Substring, _ after: Substring, base: Int) {
      var old = before.unicodeScalars
      var new = after.unicodeScalars
      func recordStart() {
        let start = old.startIndex.utf16Offset(in: before.base)
        record(start, base + new.startIndex.utf16Offset(in: after.base))
      }
      let candidate = /&[#a-zA-Z0-9]+;/.matchingSemantics(.unicodeScalar)
      let separators = CharacterSet.alphanumerics.inverted
      while let a = old.first, let b = new.first {
        if a == "&", let entity = before[old.startIndex...].prefixMatch(of: candidate)?.0,
          !new.starts(with: entity.unicodeScalars)
        {
          let value =
            entities[entity]
            ?? Document(parsing: String(entity), options: .disableSmartOpts).format()
          entities[entity] = value
          if new.starts(with: value.unicodeScalars) {
            old = old[entity.endIndex...]
            new.removeFirst(value.unicodeScalars.count)
            recordStart()
            continue
          }
        }
        if a == "\\" && old.dropFirst().first == b { old.removeFirst() }
        if old.first == b {
          recordStart()
        } else if a.isASCII && separators.contains(a), b != " ", b != "\t" {
          old.removeFirst()
          continue
        } else if b.isASCII && separators.contains(b) {
          new.removeFirst()
          continue
        }
        old.removeFirst()
        new.removeFirst()
      }
    }
  }

  private static func format(
    _ block: Markup, original: Substring, newline: String, hasDefinitions: Bool
  ) -> ParsedBlock? {
    // Rewriting a separator as --- can create a front matter boundary.
    if block is ThematicBreak { return nil }
    // Definitions may be folded into a paragraph's source range without an AST node.
    guard !original.contains("]:"), !original.contains("\0"), !preserveSource(of: block)
    else { return nil }

    let start = (block as? OrderedList)?.startIndex ?? 1
    let options = MarkupFormatter.Options(
      orderedListNumerals: .incrementing(start: start), thematicBreakLength: 3)
    // Nested quotes can emit a leading newline. The document already handles that gap.
    let formatted = block.detachedFromParent.format(options: options)
      .drop(while: isLineEnding)
      .replacingOccurrences(of: "\n", with: newline)
    guard formatted != original else { return nil }

    // swift-markdown drops list tightness, so structure alone misses blank line changes.
    if containsList(block), blankLines(in: original) != blankLines(in: formatted[...]) {
      return nil
    }

    // A reference link would become an inline link. Check whether the block needs
    // definitions from elsewhere in the document to resolve its links.
    if hasDefinitions, original.contains("["), matching(block, source: String(original)) == nil {
      return nil
    }
    return matching(block, source: formatted)
  }

  private static func matching(_ block: Markup, source: String) -> ParsedBlock? {
    // Check link titles, inline code and literal escapes after printing.
    let parsed = MarkdownSource(source)
    guard parsed.document.childCount == 1, let replacement = parsed.document.child(at: 0),
      block.hasSameStructure(as: replacement)
    else { return nil }
    return (parsed, replacement)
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
