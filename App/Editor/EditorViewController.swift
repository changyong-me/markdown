import Observation
import UIKit

final class EditorViewController: UIViewController, UITextViewDelegate {
  private let document: MarkdownDocument
  private let onClose: () -> Void
  private let textView = UITextView(usingTextLayoutManager: true)
  private var style: MarkdownStyle?
  private var rendering: Task<Void, Never>?
  private let history = History()
  private lazy var undoButton = button("실행 취소", "arrow.uturn.backward", "editor.undo") { editor in
    guard editor.textView.isEditable else { return }
    editor.textView.undoManager?.undo()
    editor.history.update(editor.textView.undoManager)
  }
  private lazy var redoButton = button("다시 실행", "arrow.uturn.forward", "editor.redo") { editor in
    guard editor.textView.isEditable else { return }
    editor.textView.undoManager?.redo()
    editor.history.update(editor.textView.undoManager)
  }

  init(document: MarkdownDocument, onClose: @escaping () -> Void) {
    self.document = document
    self.onClose = onClose
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    textView.accessibilityIdentifier = "editor.text"
    textView.accessibilityLabel = "마크다운 본문"
    textView.isEditable = !document.documentState.contains(.editingDisabled)
    textView.isFindInteractionEnabled = true
    textView.smartDashesType = .no
    textView.smartQuotesType = .no
    textView.smartInsertDeleteType = .no
    textView.autocapitalizationType = .none
    textView.autocorrectionType = .no
    textView.spellCheckingType = .no
    textView.keyboardDismissMode = .interactive
    textView.textContainerInset = UIEdgeInsets(top: 20, left: 17, bottom: 50, right: 17)
    textView.delegate = self
    textView.inputAccessoryView = keyboardToolbar()
    textView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(textView)
    NSLayoutConstraint.activate([
      textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      textView.topAnchor.constraint(equalTo: view.topAnchor),
      textView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
    ])

    let close = button("문서 닫기", "chevron.backward", "editor.close") { editor in
      editor.view.endEditing(true)
      editor.onClose()
    }
    navigationItem.leftBarButtonItem = close
    let options = UIBarButtonItem(
      image: UIImage(systemName: "ellipsis"),
      menu: UIMenu(children: [
        UIDeferredMenuElement.uncached { [weak self] complete in
          complete(self?.menuItems() ?? [])
        }
      ]))
    options.accessibilityLabel = "더 보기"
    options.accessibilityIdentifier = "editor.menu"
    navigationItem.rightBarButtonItem = options
    document.onReload = { [weak self] in self?.reload() }
    document.onEditingEnabled = { [weak self] enabled in
      self?.textView.isEditable = enabled
    }
    registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) {
      (editor: EditorViewController, _) in editor.render(afterTyping: false)
    }
    reload()
  }

  private func reload() {
    title = document.fileURL.deletingPathExtension().lastPathComponent
    textView.font = .preferredFont(forTextStyle: .body)
    textView.textColor = .label
    textView.text = document.text
    textView.selectedRanges = [NSRange(location: 0, length: 0)]
    textView.undoManager?.removeAllActions()
    history.update(textView.undoManager)
    render(afterTyping: false)
  }

  private func render(afterTyping: Bool) {
    rendering?.cancel()
    rendering = nil
    style = nil
    guard textView.markedTextRange == nil else { return }
    let source = textView.textStorage.string
    rendering = Task { [weak self] in
      if afterTyping { try? await Task.sleep(for: .milliseconds(80)) }
      guard !Task.isCancelled else { return }
      let style = await Self.parse(source)
      guard !Task.isCancelled, let self else { return }
      rendering = nil
      guard textView.markedTextRange == nil else { return }
      self.style = style
      style.apply(to: textView.textStorage, traits: traitCollection)
      if source.isEmpty {
        textView.typingAttributes = MarkdownStyle.baseAttributes(for: traitCollection)
      }
    }
  }

  @concurrent
  private static func parse(_ source: String) async -> MarkdownStyle {
    MarkdownStyle(source: source)
  }

  func textViewDidChange(_ textView: UITextView) {
    document.replaceText(textView.textStorage.string)
    history.update(textView.undoManager)
    render(afterTyping: true)
  }

  func textViewDidChangeSelection(_ textView: UITextView) {
    // A composition can commit by moving the caret without changing the final characters.
    if style == nil, rendering == nil, textView.markedTextRange == nil {
      render(afterTyping: true)
    }
  }

  func textViewDidEndEditing(_ textView: UITextView) {
    if style == nil { render(afterTyping: false) }
  }

  func textView(
    _ textView: UITextView, shouldChangeTextInRanges ranges: [NSValue], replacementText text: String
  ) -> Bool {
    guard text == "\n", ranges.count == 1, let range = ranges.first?.rangeValue,
      textView.markedTextRange == nil
    else { return true }
    let source = textView.textStorage.string
    guard
      let edit = MarkdownEdit.lineBreak(
        in: source, selection: range,
        insideCode: (style ?? MarkdownStyle(source: source)).isCodeBlock(at: range.location))
    else { return true }
    perform(edit)
    return false
  }

  private func perform(_ edit: MarkdownEdit) {
    guard textView.isEditable, textView.markedTextRange == nil else { return }
    textView.selectedRanges = [edit.range]
    textView.insertText(edit.replacement)
    textView.selectedRanges = [edit.selection]
    textView.scrollRangeToVisible(edit.selection)
  }

  private func menuItems() -> [UIMenuElement] {
    let find = UIAction(title: "찾기 및 대치", image: UIImage(systemName: "magnifyingglass")) {
      [weak self] _ in self?.textView.findInteraction?.presentFindNavigator(showingReplace: true)
    }
    let share = UIAction(title: "공유", image: UIImage(systemName: "square.and.arrow.up")) {
      [weak self] _ in Task { await self?.share() }
    }
    let headings = style?.headings ?? []
    let rows = headings.map { heading in
      let indent = String(repeating: "  ", count: heading.level - 1)
      return UIAction(title: indent + heading.title) { [weak self] _ in
        guard let self, style != nil, NSMaxRange(heading.range) <= textView.textStorage.length
        else { return }
        textView.selectedRanges = [NSRange(location: heading.range.location, length: 0)]
        textView.scrollRangeToVisible(heading.range)
      }
    }
    let outline = UIMenu(title: "목차", image: UIImage(systemName: "list.bullet"), children: rows)
    return rows.isEmpty ? [find, share] : [outline, find, share]
  }

  private func share() async {
    view.endEditing(true)
    let saved = await document.saveChanges()
    guard view.window != nil, presentedViewController == nil else { return }
    guard saved else {
      let alert = UIAlertController(
        title: "문서를 저장할 수 없어요", message: "저장한 후 다시 공유해 주세요.", preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "확인", style: .default))
      present(alert, animated: true)
      return
    }
    let sheet = UIActivityViewController(
      activityItems: [document.fileURL], applicationActivities: nil)
    sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
    present(sheet, animated: true)
  }
}

extension EditorViewController {
  @Observable
  fileprivate final class History {
    var canUndo = false
    var canRedo = false

    @MainActor
    func update(_ manager: UndoManager?) {
      canUndo = manager?.canUndo == true
      canRedo = manager?.canRedo == true
    }
  }

  override func updateProperties() {
    super.updateProperties()
    undoButton.isEnabled = history.canUndo
    redoButton.isEnabled = history.canRedo
  }

  private func button(
    _ label: String, _ symbol: String, _ id: String,
    handler: @escaping (EditorViewController) -> Void
  ) -> UIBarButtonItem {
    let item = UIBarButtonItem(
      primaryAction: UIAction(image: UIImage(systemName: symbol)) { [weak self] _ in
        if let self { handler(self) }
      })
    item.accessibilityIdentifier = id
    item.accessibilityLabel = label
    return item
  }

  private func shortcut(_ label: String, _ symbol: String, _ command: MarkdownEdit.Command)
    -> UIAction
  {
    UIAction(title: label, image: UIImage(systemName: symbol)) { [weak self] _ in
      guard let self, textView.selectedRanges.count == 1,
        let range = textView.selectedRanges.first
      else { return }
      perform(.apply(command, to: textView.textStorage.string, selection: range))
    }
  }

  private func keyboardToolbar() -> UIToolbar {
    let toolbar = UIToolbar()
    toolbar.sizeToFit()
    let emphasis = UIMenu(
      options: .displayInline,
      children: [
        shortcut("굵게", "bold", .surround("**")),
        shortcut("기울임꼴", "italic", .surround("*")),
        shortcut("취소선", "strikethrough", .surround("~~")),
        shortcut("인라인 코드", "chevron.left.forwardslash.chevron.right", .surround("`")),
      ])
    emphasis.preferredElementSize = .small
    let format = UIBarButtonItem(
      image: UIImage(systemName: "textformat"),
      menu: UIMenu(children: [
        emphasis,
        shortcut("제목", "textformat.size.larger", .lines(.title)),
        shortcut("부제목", "textformat.size", .lines(.subtitle)),
        shortcut("글머리 기호", "list.bullet", .lines(.bullet)),
        shortcut("번호 매기기", "list.number", .lines(.numbered)),
        shortcut("인용문", "text.quote", .lines(.quote)),
        shortcut("링크", "link", .link),
      ]))
    format.accessibilityIdentifier = "editor.format"
    format.accessibilityLabel = "서식"
    let checklist = UIBarButtonItem(
      primaryAction: shortcut("체크리스트", "checklist", .lines(.checklist)))
    checklist.accessibilityIdentifier = "editor.checklist"
    let dismiss = button("키보드 닫기", "keyboard.chevron.compact.down", "editor.dismissKeyboard") {
      $0.textView.resignFirstResponder()
    }
    toolbar.items = [
      undoButton, redoButton, .flexibleSpace(), format, checklist, .flexibleSpace(),
      dismiss,
    ]
    return toolbar
  }
}
