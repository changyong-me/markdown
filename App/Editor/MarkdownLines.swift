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

    static func parse(_ content: String) -> [Self] {
      // Keep the spelling and spacing of every prefix the command doesn't touch.
      let lines =
        /(?m)^((?:[ \t]*>[ \t]?)*)([ \t]*)(?:((?:[-+*]|[0-9]{1,9}[.)])[ \t]+)(\[[ xX]\](?:[ \t]+|$))?)?(#{1,6}(?:[ \t]+|$))?(.*\R?)/
      return content.matches(of: lines).map { match in
        let (_, quotes, indent, marker, task, heading, body) = match.output
        return Self(
          quotes: String(quotes), indent: String(indent), marker: String(marker ?? ""),
          task: String(task ?? ""), heading: String(heading ?? ""), body: body)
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

    mutating func apply(_ format: LineFormat, remove: Bool, number: Int) {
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
          task = ""
        } else if !has(format) {
          marker = format == .bullet ? "- " : "\(number). "
        }
      case .checklist:
        if marker.isEmpty { marker = "- " }
        if remove { task = "" } else if task.isEmpty { task = "[ ] " }
      case .indent:
        indent += "  "
      case .outdent:
        indent.removeLast(indent.hasSuffix("  ") ? 2 : min(1, indent.count))
      }
    }
  }
}
