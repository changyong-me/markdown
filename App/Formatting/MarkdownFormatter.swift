import Foundation
import Markdown

enum MarkdownFormatter {
  private enum Failure: Error {
    case invalidSourceRange, changedStructure
  }

  nonisolated static func format(_ source: String) throws -> Result {
    let content = source.drop(while: { $0 == "\u{FEFF}" })
    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: isLineEnding)
    let first = bodyStart(in: lines)
    guard first < lines.count else { return Result(source[...]) }

    let body = source[lines[first].startIndex...]
    let input = Document(parsing: String(body), options: .disableSmartOpts)
    guard !input.isEmpty else { return Result(source[...]) }
    let newline = String(body.first(where: isLineEnding) ?? "\n")
    let hasDefinitions = body.contains("]:")
    let prefix = source[..<body.startIndex]
    var result = Result(prefix)
    var cursor = body.startIndex

    // Work in whole lines so indentation and unparsed source between blocks survive.
    var blocks = input.children.makeIterator()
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
        result.append(gap, as: (newline + newline)[...])
      } else {
        result.append(gap)
      }
      let original = source[start..<last.endIndex]
      if let replacement = format(
        block, original: original, newline: newline, hasDefinitions: hasDefinitions)
      {
        result.append(original, block: block, as: replacement, newline: newline)
      } else {
        result.append(original)
      }
      cursor = last.endIndex
    }
    result.append(source[cursor...])
    if result.text.utf8.elementsEqual(source.utf8) { return Result(source[...]) }

    // Even individually valid replacements can merge adjacent lists or change references.
    let formatted = Document(
      parsing: String(result.text.dropFirst(prefix.count)), options: .disableSmartOpts)
    guard input.hasSameStructure(as: formatted)
    else { throw Failure.changedStructure }
    return result
  }

  fileprivate typealias ParsedBlock = (source: String, block: Markup)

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
    let parsed = Document(parsing: source, options: .disableSmartOpts)
    guard parsed.childCount == 1, let replacement = parsed.child(at: 0),
      block.hasSameStructure(as: replacement)
    else { return nil }
    return (source, replacement)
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

extension MarkdownFormatter {
  struct Result {
    private struct Span {
      let source: Range<Int>
      let output: Range<Int>

      func offset(_ position: Int) -> Int {
        if position >= source.upperBound { return output.upperBound }
        return output.lowerBound + min(max(position - source.lowerBound, 0), output.count)
      }
    }

    private(set) var text = ""
    private var spans: [Span] = []
    private var length = 0

    fileprivate init(_ source: Substring) {
      append(source)
    }

    fileprivate mutating func append(
      _ source: Substring, as replacement: Substring? = nil, at position: Int? = nil
    ) {
      let value = replacement ?? source
      let start = position ?? length
      let end = start + value.utf16.count
      if start == length {
        text.append(contentsOf: value)
        length = end
      }
      guard !source.isEmpty else { return }
      let offset = spans.last?.source.upperBound ?? 0
      spans.append(Span(source: offset..<(offset + source.utf16.count), output: start..<end))
    }

    func selection(_ range: NSRange) -> NSRange {
      let updated = text as NSString
      func boundary(_ index: Int) -> Int {
        guard index < length else { return length }
        return updated.rangeOfComposedCharacterSequence(at: index).location
      }

      var low = 0
      var high = spans.count
      while low < high {
        let mid = (low + high) / 2
        if spans[mid].source.upperBound <= range.location {
          low = mid + 1
        } else {
          high = mid
        }
      }
      guard low < spans.count else { return NSRange(location: length, length: 0) }
      var start = spans[low].offset(range.location)
      var end = start
      // Both halves of an explicit link can print as the same autolink.
      // A selection across them covers the union of the printed portions.
      for span in spans[low...] {
        guard span.source.lowerBound < NSMaxRange(range) else { break }
        start = min(start, span.offset(range.location))
        end = max(end, span.offset(NSMaxRange(range)))
      }
      return NSRange(boundary(start)..<boundary(end))
    }

    fileprivate mutating func append(
      _ source: Substring, block: Markup, as replacement: ParsedBlock, newline: String
    ) {
      let formatted = replacement.source[...]
      var before = Lines(source, block: block)
      var after = Lines(formatted, block: replacement.block)
      var old = source
      var new = formatted
      let spellings = Spellings(in: source)

      func write(to a: String.Index, _ b: String.Index) {
        guard a >= old.startIndex, b >= new.startIndex else { return }
        append(old[..<a], as: new[..<b])
        old = old[a...]
        new = new[b...]
      }

      func writeText(_ text: String, from input: Substring, in output: Substring, quotes: Int = 0) {
        guard output.utf8.starts(with: text.utf8) else { return }
        let end = output.utf8.index(output.startIndex, offsetBy: text.utf8.count)
        write(to: input.startIndex, max(output.startIndex, new.startIndex))
        // A condensed destination shares the output already written for the link label.
        var position = length - formatted[output.startIndex..<new.startIndex].utf16.count
        spellings.read(input, as: output[..<end], newline: newline, quotes: quotes) {
          original, printed in
          append(original, as: printed, at: position)
          position += printed.utf16.count
          old = old[original.endIndex...]
          new = new[max(new.startIndex, printed.endIndex)...]
        }
      }

      func visit(_ a: Markup, _ b: Markup, quotes: Int) {
        if a is LineBreak || a is SoftBreak {
          write(to: before.line.endIndex, after.line.endIndex)
          before.advance(quotes: quotes)
          after.advance(quotes: quotes)
          write(to: before.line.startIndex, after.line.startIndex)
          return
        }
        if let x = before.start(a), let y = after.start(b) {
          write(to: x, y)
          if (a as? ListItem)?.checkbox != nil,
            let box = before.line[x...].firstIndex(of: "["),
            let printed = after.line[y...].firstIndex(of: "[")
          {
            write(to: box, printed)
          }
        }
        let start = new.startIndex
        for (child, printed) in zip(a.children, b.children) {
          visit(child, printed, quotes: quotes + (a is BlockQuote ? 1 : 0))
        }
        guard a is InlineMarkup, let x = before.end(a, quotes: quotes),
          let y = after.end(b, quotes: quotes), x >= old.startIndex, y >= new.startIndex
        else { return }

        let original = old[..<x]
        let printed = new[..<y]
        if let text = a as? Markdown.Text {
          writeText(text.string, from: original, in: printed)
          return
        }
        if let code = a as? InlineCode, let body = printed.range(of: code.code, options: .literal) {
          spellings.code(original, as: printed[body], quotes: quotes) { line, output in
            write(to: line.startIndex, output.startIndex)
            write(to: line.endIndex, output.endIndex)
          }
        } else if a is InlineHTML {
          let lines = Lines.rows(original, quotes: quotes)
          for (line, output) in zip(lines, Lines.rows(printed, quotes: quotes)) {
            write(to: line.startIndex, output.startIndex)
            write(to: line.endIndex, output.endIndex)
          }
        } else if a is Link || a is Image, let delimiter = original.range(of: "](") {
          var address = original[delimiter.upperBound...].drop { $0 == " " || $0 == "\t" }
          if let first = address.first, isLineEnding(first) {
            address = Lines.content(address.dropFirst(), quotes: quotes)
          }
          if address.first == "<" { address = address.dropFirst() }
          if let destination = (a as? Link)?.destination ?? (a as? Image)?.source {
            if let separator = printed.range(of: "](") {
              writeText(destination, from: address, in: printed[separator.upperBound...])
            } else if (a as? Link)?.isAutolink == true, printed == ">" {
              writeText(
                destination, from: address, in: formatted[start..<new.startIndex].dropFirst())
            }
          }
          if let title = (a as? Image)?.title,
            let opener = old[..<x].firstIndex(where: { $0 == "\"" || $0 == "'" || $0 == "(" }),
            let quote = new[..<y].firstIndex(of: "\"")
          {
            let value = title.replacingOccurrences(of: "\n", with: newline)
            writeText(
              value, from: old[opener..<x].dropFirst(), in: new[quote..<y].dropFirst(),
              quotes: quotes)
          }
        }
        write(to: x, y)
      }
      visit(block, replacement.block, quotes: 0)
      append(old, as: new)
    }
  }

  private struct Spellings {
    let entities: [Substring: String]

    // Resolve distinct references together using the same entity table as the document parser.
    init(in source: Substring) {
      let names = Array(Set(source.matches(of: /&[#a-zA-Z0-9]+;/).map { $0.0 }))
      guard !names.isEmpty else {
        entities = [:]
        return
      }
      let document = Document(parsing: names.joined(separator: "\n"), options: .disableSmartOpts)
      let values = document.children.flatMap {
        $0.children.compactMap { ($0 as? Markdown.Text)?.string }
      }
      entities = Dictionary(uniqueKeysWithValues: zip(names, values))
    }

    func read(
      _ source: Substring, as printed: Substring, newline: String, quotes: Int,
      emit: (Substring, Substring) -> Void
    ) {
      var old = source
      var new = printed
      let token = /\\[\x21-\x2F\x3A-\x40\x5B-\x60\x7B-\x7E]|&[#a-zA-Z0-9]+;|\r\n?|\n/
        .matchingSemantics(.unicodeScalar)
      for match in source.matches(of: token) {
        let literal = old[..<match.range.lowerBound]
        guard new.utf8.starts(with: literal.utf8) else { break }
        let start = new.utf8.index(new.startIndex, offsetBy: literal.utf8.count)
        let escaped = match.0.first == "\\"
        let lineBreak = match.0.first.map(isLineEnding) == true
        let decoded = escaped ? String(match.0.dropFirst()) : entities[match.0] ?? String(match.0)
        let value = lineBreak || decoded == "\n" ? newline : decoded
        guard new[start...].utf8.starts(with: value.utf8) else { break }
        let end = new.utf8.index(start, offsetBy: value.utf8.count)
        emit(literal, new[..<start])
        if escaped { emit(match.0.prefix(1), new[start..<start]) }
        emit(escaped ? match.0.dropFirst() : match.0, new[start..<end])
        old = old[match.range.upperBound...]
        new = new[end...]
        // Only physical breaks have continuation prefixes. A reference can also print as a newline.
        if lineBreak {
          let content = Lines.content(old, quotes: quotes)
          emit(old[..<content.startIndex], new.prefix(0))
          old = content
        }
      }
      // The range of Text can include the following hard break's spaces.
      if old.utf8.starts(with: new.utf8) {
        emit(old[..<old.utf8.index(old.startIndex, offsetBy: new.utf8.count)], new)
      }
    }

    func code(
      _ original: Substring, as printed: Substring, quotes: Int,
      emit: (Substring, Substring) -> Void
    ) {
      let ticks = original.prefix { $0 == "`" }.count
      var content = original.dropFirst(ticks).dropLast(ticks)
      // CommonMark folds line endings to spaces and strips a single pair of padding spaces.
      if let first = content.first, let last = content.last,
        first == " " || isLineEnding(first), last == " " || isLineEnding(last),
        !content.allSatisfy({ $0 == " " })
      {
        content = content.dropFirst().dropLast()
      }
      var rest = printed
      for line in Lines.rows(content, quotes: quotes) {
        guard rest.utf8.starts(with: line.utf8) else { break }
        let end = rest.utf8.index(rest.startIndex, offsetBy: line.utf8.count)
        emit(line, rest[..<end])
        rest = rest[end...].dropFirst()
      }
    }
  }

  private struct Lines {
    let lines: [Substring]
    let first: Int
    var line: Substring
    var row = 0
    var blockColumn = 1
    var column: Int? = 1

    init(_ text: Substring, block: Markup) {
      lines = text.split(omittingEmptySubsequences: false) {
        $0 == "\n" || $0 == "\r" || $0 == "\r\n"
      }
      first = block.range?.lowerBound.line ?? 1
      line = lines[0]
    }

    // cmark reports continuation columns relative to the opening line and doesn't
    // advance the reported row on a backslash break. Rebase at each physical break.
    mutating func advance(quotes: Int) {
      guard row + 1 < lines.count else { return }
      row += 1
      line = Self.content(lines[row], quotes: quotes)
      column = nil
    }

    static func rows(_ text: Substring, quotes: Int) -> [Substring] {
      var rows = text.split(omittingEmptySubsequences: false, whereSeparator: isLineEnding)
      for index in rows.indices.dropFirst() {
        rows[index] = content(rows[index], quotes: quotes)
      }
      return rows
    }

    static func content(_ row: Substring, quotes: Int) -> Substring {
      var line = row.drop { $0 == " " || $0 == "\t" }
      for _ in 0..<quotes where line.first == ">" {
        line = line.dropFirst().drop { $0 == " " || $0 == "\t" }
      }
      return line
    }

    mutating func start(_ node: Markup) -> String.Index? {
      guard let start = node.range?.lowerBound else { return nil }
      if !(node is InlineMarkup) {
        guard lines.indices.contains(start.line - first) else { return nil }
        row = start.line - first
        blockColumn = start.column
        line = lines[row]
        column = 1
      }
      if column == nil { column = start.column }
      return index(start.column)
    }

    mutating func end(_ node: Markup, quotes: Int) -> String.Index? {
      guard let span = node.range else { return nil }
      // Multiline literals end relative to their final line. The next inline resumes
      // at the block's column. Link and image attributes instead count each LF as a byte.
      if node is InlineCode || node is InlineHTML, span.lowerBound.line < span.upperBound.line {
        for _ in span.lowerBound.line..<span.upperBound.line { advance(quotes: quotes) }
        column = 1
        defer { column = blockColumn }
        return index(span.upperBound.column)
      }
      while let start = column, span.upperBound.column > start + line.utf8.count,
        row + 1 < lines.count
      {
        let next = start + line.utf8.count + 1
        advance(quotes: quotes)
        column = next
      }
      return index(span.upperBound.column)
    }

    private func index(_ position: Int) -> String.Index? {
      guard let column, position >= column,
        let byte = line.utf8.index(
          line.startIndex, offsetBy: position - column, limitedBy: line.endIndex)
      else { return nil }
      return byte.samePosition(in: line.base.unicodeScalars)
    }
  }
}
