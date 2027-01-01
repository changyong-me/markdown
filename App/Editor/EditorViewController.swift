import UIKit

private final class EditorTextView: UITextView {
  override var supportsTextReplacement: Bool { false }
}

final class EditorViewController: UIViewController, UITextViewDelegate {
  private let document: MarkdownDocument
  private let onClose: () -> Void
  private let onDocumentAction: (DocumentAction) -> Void
  private let textView = EditorTextView(usingTextLayoutManager: true)
  private(set) lazy var styles = MarkdownStyle.Renderer(textView)
  private var formatting: Task<Void, Never>?

  init(
    document: MarkdownDocument, onClose: @escaping () -> Void,
    onDocumentAction: @escaping (DocumentAction) -> Void
  ) {
    self.document = document
    self.onClose = onClose
    self.onDocumentAction = onDocumentAction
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
    textView.inputAccessoryView = EditorToolbar(
      context: { [weak self] in self?.commandContext() },
      apply: { [weak self] in self?.apply($0) },
      dismiss: { [weak self] in self?.textView.resignFirstResponder() }
    ).makeView()
    textView.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(textView)
    NSLayoutConstraint.activate([
      textView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
      textView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
      textView.topAnchor.constraint(equalTo: view.topAnchor),
      textView.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
    ])

    let close = UIBarButtonItem(
      primaryAction: UIAction(image: UIImage(systemName: "chevron.backward")) { [weak self] _ in
        self?.requestClose()
      })
    close.accessibilityIdentifier = "editor.close"
    close.accessibilityLabel = "문서 닫기"
    navigationItem.leftBarButtonItem = close
    navigationItem.style = .editor
    navigationItem.renameDelegate = self
    navigationItem.titleMenuProvider = { [weak self] suggested in
      self?.documentMenu(suggested)
    }
    document.onMove = { [weak self] in self?.updateTitle() }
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
      (editor: EditorViewController, _) in editor.styles.render()
    }
    reload()
  }

  func requestClose() {
    cancelFormatting()
    // Commit the navigation bar's pending rename before queuing a close.
    navigationController?.view.endEditing(true)
    onClose()
  }

  private func updateTitle() {
    title = document.fileURL.deletingPathExtension().lastPathComponent
    navigationItem.documentProperties = UIDocumentProperties(url: document.fileURL)
  }

  private func reload() {
    cancelFormatting()
    updateTitle()
    textView.font = .preferredFont(forTextStyle: .body)
    textView.textColor = .label
    textView.text = document.text
    textView.selectedRanges = [NSRange(location: 0, length: 0)]
    textView.undoManager?.removeAllActions()
    styles.render()
  }

  func textViewDidChange(_ textView: UITextView) {
    cancelFormatting()
    document.replaceText(textView.textStorage.string)
    styles.render(afterTyping: true)
  }

  func textViewDidChangeSelection(_ textView: UITextView) {
    styles.updateSelection()
  }

  func textViewDidEndEditing(_ textView: UITextView) {
    styles.updateSelection()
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
        style: styles.current ?? MarkdownStyle(source: source))
    else { return true }
    perform(edit)
    return false
  }

  private func commandContext() -> MarkdownEdit.Context? {
    guard textView.isEditable, textView.selectedRanges.count == 1,
      let selection = textView.selectedRanges.first, selection.location != NSNotFound,
      NSMaxRange(selection) <= textView.textStorage.length
    else { return nil }
    return MarkdownEdit.Context(source: textView.textStorage.string, selection: selection)
  }

  private func apply(_ command: MarkdownEdit.Command) {
    // Commit any composing syllable before resolving the current selection again.
    if textView.markedTextRange != nil { textView.unmarkText() }
    guard let edit = commandContext()?.edit(command) else { return }
    perform(edit)
  }

  private func perform(_ edit: MarkdownEdit) {
    guard textView.isEditable, textView.markedTextRange == nil else { return }
    textView.selectedRanges = [edit.range]
    textView.insertText(edit.replacement)
    textView.selectedRanges = [edit.selection]
    textView.scrollRangeToVisible(edit.selection)
  }

  private func menuItems() -> [UIMenuElement] {
    let manager = textView.undoManager
    let undo = UIAction(
      title: "실행 취소", image: UIImage(systemName: "arrow.uturn.backward"),
      attributes: textView.isEditable && manager?.canUndo == true ? [] : .disabled
    ) { [weak self] _ in
      guard let self, textView.isEditable else { return }
      textView.undoManager?.undo()
    }
    undo.accessibilityIdentifier = "editor.undo"
    let redo = UIAction(
      title: "다시 실행", image: UIImage(systemName: "arrow.uturn.forward"),
      attributes: textView.isEditable && manager?.canRedo == true ? [] : .disabled
    ) { [weak self] _ in
      guard let self, textView.isEditable else { return }
      textView.undoManager?.redo()
    }
    redo.accessibilityIdentifier = "editor.redo"
    let history = UIMenu(options: .displayInline, children: [undo, redo])
    history.preferredElementSize = .small
    let find = UIAction(title: "찾기", image: UIImage(systemName: "magnifyingglass")) {
      [weak self] _ in self?.textView.findInteraction?.presentFindNavigator(showingReplace: false)
    }
    find.accessibilityIdentifier = "editor.find"
    let format = UIAction(
      title: "포맷", image: UIImage(systemName: "wand.and.stars"),
      attributes: textView.isEditable && textView.hasText && formatting == nil ? [] : .disabled
    ) { [weak self] _ in self?.formatDocument() }
    format.accessibilityIdentifier = "editor.format"
    return [history, find, format]
  }

  private func cancelFormatting() {
    formatting?.cancel()
    formatting = nil
  }

  @concurrent
  private static func formatted(_ source: String) async -> String? {
    guard !Task.isCancelled else { return nil }
    return try? MarkdownFormatter.format(source)
  }

  private func formatDocument() {
    guard formatting == nil, textView.isEditable else { return }
    if textView.markedTextRange != nil { textView.unmarkText() }
    let source = textView.textStorage.string
    formatting = Task { [weak self] in
      let result = await Self.formatted(source)
      guard !Task.isCancelled, let self else { return }
      formatting = nil
      guard textView.isEditable, textView.markedTextRange == nil, view.window != nil,
        navigationController?.view.isUserInteractionEnabled != false,
        textView.textStorage.string.utf8.elementsEqual(source.utf8),
        document.text.utf8.elementsEqual(source.utf8)
      else { return }
      guard let result else {
        let alert = UIAlertController(
          title: "문서를 포맷할 수 없어요",
          message: "마크다운 구조가 달라질 수 있어 원문을 그대로 뒀어요.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "확인", style: .default))
        present(alert, animated: true)
        return
      }
      guard !result.utf8.elementsEqual(source.utf8) else { return }

      // A shortened document can put an old UTF-16 offset inside a composed character.
      let updated = result as NSString
      func offset(_ position: Int) -> Int {
        guard position < updated.length, position < source.utf16.count else {
          return updated.length
        }
        return updated.rangeOfComposedCharacterSequence(at: position).location
      }
      let selection = textView.selectedRanges.map {
        NSRange(offset($0.location)..<offset(NSMaxRange($0)))
      }
      replaceDocument(with: result, selection: selection)
    }
  }

  private func replaceDocument(with text: String, selection: [NSRange]) {
    cancelFormatting()
    // Selecting all for insertText also selects the entire restored document on undo.
    let storage = textView.textStorage
    let previous = storage.string
    let previousSelection = textView.selectedRanges
    textView.undoManager?.registerUndo(withTarget: self) { editor in
      editor.replaceDocument(with: previous, selection: previousSelection)
    }
    textView.undoManager?.setActionName("포맷")
    storage.replaceCharacters(in: NSRange(0..<storage.length), with: text)
    textView.selectedRanges = selection
    document.replaceText(text)
    styles.render()
  }
}

extension EditorViewController: UINavigationItemRenameDelegate {
  enum DocumentAction: Equatable {
    case rename(String)
    case move, duplicate, share
  }

  func navigationItem(_ navigationItem: UINavigationItem, didEndRenamingWith title: String) {
    let previous = document.fileURL.deletingPathExtension().lastPathComponent
    // UIKit has already set the proposed title. Wait for the file presenter to confirm the move.
    navigationItem.title = previous
    guard title != previous, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return }
    onDocumentAction(.rename(title))
  }

  private func documentMenu(_ suggested: [UIMenuElement]) -> UIMenu {
    func item(_ title: String, _ symbol: String, _ action: DocumentAction) -> UIAction {
      UIAction(title: title, image: UIImage(systemName: symbol)) { [weak self] _ in
        self?.onDocumentAction(action)
      }
    }
    return UIMenu(
      children: suggested + [
        item("이동", "folder", .move),
        item("복제", "plus.square.on.square", .duplicate),
        item("공유", "square.and.arrow.up", .share),
      ])
  }
}
