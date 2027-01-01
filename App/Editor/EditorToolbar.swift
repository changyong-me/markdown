import UIKit

@MainActor
struct EditorToolbar {
  let context: () -> MarkdownEdit.Context?
  let apply: (MarkdownEdit.Command) -> Void
  let dismiss: () -> Void

  private enum Group {
    case paragraph, character, list, code, insert
  }

  func makeView() -> UIView {
    let accessory = UIView(frame: CGRect(x: 0, y: 0, width: 320, height: 64))
    accessory.autoresizingMask = .flexibleWidth
    let glass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    glass.cornerConfiguration = .capsule()
    glass.translatesAutoresizingMaskIntoConstraints = false
    accessory.addSubview(glass)

    let done = button("키보드 닫기", "checkmark", "dismissKeyboard")
    done.addAction(UIAction { [dismiss] _ in dismiss() }, for: .primaryActionTriggered)
    let stack = UIStackView(arrangedSubviews: [
      menuButton("문단 서식", "paragraphsign", "paragraph", .paragraph),
      menuButton("글자 서식", "textformat", "character", .character),
      menuButton("목록", "list.bullet", "list", .list),
      menuButton("코드", "chevron.left.forwardslash.chevron.right", "code", .code),
      menuButton("삽입", "plus", "insert", .insert),
      done,
    ])
    stack.distribution = .fillEqually
    stack.addInteraction(UILargeContentViewerInteraction())
    stack.translatesAutoresizingMaskIntoConstraints = false
    glass.contentView.addSubview(stack)

    let safe = accessory.safeAreaLayoutGuide
    let width = glass.widthAnchor.constraint(equalToConstant: 396)
    width.priority = .defaultHigh
    NSLayoutConstraint.activate([
      width,
      glass.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -24),
      glass.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
      glass.centerYAnchor.constraint(equalTo: accessory.centerYAnchor),
      glass.heightAnchor.constraint(equalToConstant: 48),
      stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 6),
      stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -6),
      stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
      stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
    ])
    return accessory
  }

  private func button(_ label: String, _ symbol: String, _ id: String) -> UIButton {
    var configuration = UIButton.Configuration.plain()
    configuration.image = UIImage(systemName: symbol)
    configuration.preferredSymbolConfigurationForImage = .init(pointSize: 19, weight: .medium)
    configuration.contentInsets = .zero
    let button = UIButton(configuration: configuration)
    button.accessibilityLabel = label
    button.accessibilityIdentifier = "editor." + id
    button.showsLargeContentViewer = true
    button.largeContentTitle = label
    button.largeContentImage = configuration.image
    return button
  }

  private func menuButton(_ label: String, _ symbol: String, _ id: String, _ group: Group)
    -> UIButton
  {
    let button = button(label, symbol, id)
    button.tintColor = .label
    button.showsMenuAsPrimaryAction = true
    button.preferredMenuElementOrder = .fixed
    button.menu = UIMenu(children: [
      UIDeferredMenuElement.uncached { complete in complete(items(for: group)) }
    ])
    return button
  }

  private func items(for group: Group) -> [UIMenuElement] {
    let selection = context()
    func action(_ label: String, _ symbol: String?, _ id: String, _ command: MarkdownEdit.Command)
      -> UIAction
    {
      let item = UIAction(
        title: label, image: symbol.flatMap { UIImage(systemName: $0) },
        attributes: selection?.canApply(command) == true ? [] : .disabled,
        state: selection?.isActive(command) == true ? .on : .off
      ) { [apply] _ in apply(command) }
      item.accessibilityIdentifier = "editor." + id
      return item
    }

    func section(_ children: [UIMenuElement]) -> UIMenu {
      UIMenu(options: .displayInline, children: children)
    }

    switch group {
    case .paragraph:
      let body = action("본문", nil, "body", .lines(.body))
      let headings = MarkdownEdit.Heading.allCases.map { level in
        action("제목 \(level.rawValue)", nil, "h\(level.rawValue)", .lines(.heading(level)))
      }
      return [
        UIMenu(options: [.displayInline, .singleSelection], children: [body] + headings),
        section([action("인용문", "text.quote", "quote", .lines(.quote))]),
      ]
    case .character:
      return [
        action("굵게", "bold", "bold", .surround(.bold)),
        action("기울임꼴", "italic", "italic", .surround(.italic)),
        action("취소선", "strikethrough", "strike", .surround(.strikethrough)),
      ]
    case .list:
      return [
        section([
          action("글머리 기호", "list.bullet", "bullet", .lines(.bullet)),
          action("번호 매기기", "list.number", "numbered", .lines(.numbered)),
        ]),
        section([action("체크리스트", "checklist", "checklist", .lines(.checklist))]),
        section([
          action("들여쓰기", "increase.indent", "indent", .lines(.indent)),
          action("내어쓰기", "decrease.indent", "outdent", .lines(.outdent)),
        ]),
      ]
    case .code:
      return [
        action(
          "인라인 코드", "chevron.left.forwardslash.chevron.right", "inlineCode", .surround(.inlineCode)),
        action("코드 블록", "curlybraces", "codeBlock", .codeBlock),
      ]
    case .insert:
      let table: UIMenuElement
      if selection?.inTable == true {
        table = UIMenu(
          title: "표 편집", image: UIImage(systemName: "tablecells"),
          children: [
            section([
              action("아래에 행 추가", "plus", "addRow", .addRow),
              action("빈 행 삭제", "minus", "removeRow", .removeRow),
            ]),
            section([
              action("오른쪽에 열 추가", "plus", "addColumn", .addColumn),
              action("빈 열 삭제", "minus", "removeColumn", .removeColumn),
            ]),
            section([
              action("왼쪽 정렬", "text.alignleft", "alignLeft", .align(.left)),
              action("가운데 정렬", "text.aligncenter", "alignCenter", .align(.center)),
              action("오른쪽 정렬", "text.alignright", "alignRight", .align(.right)),
            ]),
          ])
      } else {
        table = action("표", "tablecells", "table", .table)
      }
      return [
        action("링크", "link", "link", .link),
        action("이미지", "photo", "image", .image),
        table,
        action("구분선", "minus", "thematicBreak", .thematicBreak),
      ]
    }
  }
}
