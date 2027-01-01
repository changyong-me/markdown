import Foundation

extension MarkdownEdit {
  enum Heading: Int, CaseIterable {
    case h1 = 1
    case h2, h3, h4, h5, h6
  }

  enum LineFormat: Equatable {
    case body
    case heading(Heading)
    case quote
    case bullet, numbered, checklist, indent, outdent
  }

  struct Line {
    var quotes: String
    var indent: String
    var marker: String
    var task: String
    var heading: String
    let body: Substring

    var prefix: String { quotes + indent }
    var source: String { prefix + marker + task + heading + body }

    static func parse(_ content: String, isListMarker: (Int) -> Bool = { _ in true }) -> [Self] {
      // Keep the spelling and spacing of every prefix the command doesn't touch.
      let lines =
        /(?m)^((?:[ \t]*>[ \t]?)*)([ \t]*)(?:((?:[-+*]|[0-9]{1,9}[.)])[ \t]+)(\[[ xX]\](?:[ \t]+|$))?)?(#{1,6}(?:[ \t]+|$))?(.*\R?)/
      return content.matches(of: lines).map { match in
        let (_, quotes, indent, marker, task, heading, body) = match.output
        if let marker, !isListMarker(marker.startIndex.utf16Offset(in: content)) {
          return Self(
            quotes: String(quotes), indent: String(indent), marker: "", task: "", heading: "",
            body: content[marker.startIndex..<body.endIndex])
        }
        let title = task == nil ? heading : nil
        let text = task.map { content[$0.endIndex..<body.endIndex] } ?? body
        return Self(
          quotes: String(quotes), indent: String(indent), marker: String(marker ?? ""),
          task: String(task ?? ""), heading: String(title ?? ""), body: text)
      }
    }

    func has(_ format: LineFormat) -> Bool {
      switch format {
      case .body: return heading.isEmpty
      case .heading(let level): return heading.prefix(while: { $0 == "#" }).count == level.rawValue
      case .quote: return !quotes.isEmpty
      case .bullet: return marker.first?.isNumber == false
      case .numbered: return marker.first?.isNumber == true
      case .checklist: return !task.isEmpty
      case .indent, .outdent: return false
      }
    }

    mutating func apply(_ format: LineFormat, remove: Bool, number: Int, syntax: Syntax) {
      switch format {
      case .body:
        heading = ""
      case .heading(let level):
        if remove {
          heading = ""
        } else if !has(format) {
          heading = String(repeating: "#", count: level.rawValue) + " "
        }
      case .quote:
        if remove, let marker = quotes.firstMatch(of: />[ \t]?/) {
          quotes.removeSubrange(marker.range)
        } else if quotes.isEmpty {
          quotes = "> "
        }
      case .bullet, .numbered:
        if remove {
          marker = ""
        } else if !has(format) {
          marker = format == .bullet ? "- " : "\(number). "
        }
      case .checklist:
        if marker.isEmpty { marker = "- " }
        if remove {
          task = ""
        } else if task.isEmpty && body.prefixMatch(of: /\[[ xX]\](?:[ \t]|\R|$)/) == nil {
          task = "[ ] "
        }
      case .indent, .outdent:
        let sibling = format == .indent ? syntax.previousItem : syntax.parentItem
        indent = sibling?.indent ?? ""
        if format == .indent, let sibling {
          indent += String(repeating: " ", count: sibling.marker.count)
        }
        // A nested numbered list has to start at 1 to interrupt the preceding paragraph.
        if has(.numbered), let suffix = marker.firstIndex(where: { !$0.isNumber }) {
          let base =
            format == .outdent ? Int(sibling?.marker.prefix(while: \.isNumber) ?? "") ?? 0 : 0
          marker = String(base + number) + marker[suffix...]
        }
      }
    }
  }
}
