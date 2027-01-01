import UIKit

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate,
  @MainActor UIDocumentBrowserViewControllerDelegate
{
  var window: UIWindow?
  private lazy var browser = DocumentBrowser { [weak self] in self?.createDocument() }
  private var session: (file: MarkdownDocument, editor: EditorNavigationController)?
  private var document: MarkdownDocument? { session?.file }
  private var transition: Task<Void, Never>?
  private var saving = false

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let scene = scene as? UIWindowScene else { return }
    let root = UIDocumentViewController(document: nil)
    root.launchOptions.browserViewController = browser
    browser.delegate = self
    root.launchOptions.primaryAction = browser.createAction
    LaunchHeader.configure(root.launchOptions)

    let window = UIWindow(windowScene: scene)
    window.rootViewController = root
    self.window = window
    window.makeKeyAndVisible()
    self.scene(scene, openURLContexts: connectionOptions.urlContexts)
  }

  func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    guard let context = contexts.first, context.url.isFileURL else { return }
    if context.options.openInPlace {
      perform(.open(context.url))
    } else {
      importAndOpen(context.url)
    }
  }

  private func importAndOpen(_ source: URL, cleanup: (@MainActor () -> Void)? = nil) {
    browser.revealDocument(at: source, importIfNeeded: true) { [weak self] url, error in
      cleanup?()
      if let url {
        self?.perform(.open(url))
      } else if let error {
        self?.alert("문서를 열 수 없어요", message: error.localizedDescription)
      }
    }
  }

  func sceneDidEnterBackground(_ scene: UIScene) {
    guard let document, document.hasUnsavedChanges else { return }
    perform(.save, for: document)
  }

  func documentBrowser(
    _ controller: UIDocumentBrowserViewController, didPickDocumentsAt urls: [URL]
  ) {
    if let url = urls.first { perform(.open(url)) }
  }

  private func createDocument() {
    let directory = URL.temporaryDirectory.appending(component: UUID().uuidString)
    let draft = directory.appending(component: "제목 없음.md")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try Data().write(to: draft)
      importAndOpen(draft) {
        try? FileManager.default.removeItem(at: directory)
      }
    } catch {
      alert("새 문서를 만들 수 없어요", message: error.localizedDescription)
    }
  }

  private enum Request: Equatable {
    case open(URL?)
    case discardAndOpen(URL?)
    case save
    case document(EditorViewController.DocumentAction)
  }

  // Serialize browser taps, incoming Files requests and retries for the same editor.
  private func perform(_ request: Request, for expected: MarkdownDocument? = nil) {
    transition = Task { [self, previous = transition] in
      await previous?.value
      if let expected, expected !== document { return }
      if case .open(let url) = request, url == document?.fileURL { return }
      if await !finish(request) { return }
      let url: URL?
      switch request {
      case .open(let target), .discardAndOpen(let target): url = target
      case .save, .document: return
      }
      guard let url else { return }
      let file = MarkdownDocument(fileURL: url)
      guard await file.openForEditing() else {
        alert("문서를 열 수 없어요", message: "파일에 접근할 수 있는지, UTF-8로 저장했는지 확인해 주세요.")
        return
      }
      if let presented = browser.presentedViewController {
        await dismiss(presented)
      }
      let editor = EditorViewController(
        document: file,
        onClose: { [weak self] in self?.perform(.open(nil), for: file) },
        onDocumentAction: { [weak self] in self?.perform(.document($0), for: file) })
      let navigation = EditorNavigationController(editor: editor)
      session = (file, navigation)
      await withCheckedContinuation { continuation in
        browser.present(navigation, animated: true) { continuation.resume() }
      }
      NotificationCenter.default.addObserver(
        self, selector: #selector(documentStateChanged(_:)),
        name: UIDocument.stateChangedNotification, object: file)
      reportDocumentIssues()
    }
  }

  private func finish(_ request: Request) async -> Bool {
    guard let (document, editor) = session else { return true }
    saving = true
    defer { saving = false }
    if request != .save {
      editor.view.endEditing(true)
      editor.view.isUserInteractionEnabled = false
    }
    defer {
      if request != .save { editor.view.isUserInteractionEnabled = true }
    }
    switch request {
    case .save, .document:
      guard await document.saveChanges() else {
        _ = await editor.completeSwipe(documentClosed: false)
        recover(request, for: document)
        return false
      }
      if case .document(let action) = request {
        await handle(action, for: document, in: editor)
      }
      return true
    case .open(let url), .discardAndOpen(let url):
      let closed =
        request == .discardAndOpen(url)
        ? await document.discardChangesAndClose() : await document.finishEditing()
      let dismissed = await editor.completeSwipe(documentClosed: closed)
      guard closed else {
        recover(.open(url), for: document)
        return false
      }
      NotificationCenter.default.removeObserver(
        self, name: UIDocument.stateChangedNotification, object: document)
      session = nil
      if !dismissed { await dismiss(editor) }
      return true
    }
  }

  private func handle(
    _ action: EditorViewController.DocumentAction, for document: MarkdownDocument,
    in editor: UINavigationController
  ) async {
    switch action {
    case .rename(let title):
      do {
        _ = try await browser.renameDocument(at: document.fileURL, proposedName: title)
      } catch {
        alert("이름을 변경할 수 없어요", message: error.localizedDescription)
      }
    case .move, .duplicate:
      let picker = UIDocumentPickerViewController(
        forExporting: [document.fileURL], asCopy: action == .duplicate)
      picker.directoryURL = document.fileURL.deletingLastPathComponent()
      editor.present(picker, animated: true)
    case .share:
      share(document, copy: false)
    }
  }

  private func dismiss(_ presented: UIViewController) async {
    if presented.presentedViewController != nil {
      await withCheckedContinuation { continuation in
        presented.dismiss(animated: false) { continuation.resume() }
      }
    }
    await withCheckedContinuation { continuation in
      presented.dismiss(animated: true) { continuation.resume() }
    }
  }

  @objc private nonisolated func documentStateChanged(_ notification: Notification) {
    Task { @MainActor [weak self] in self?.reportDocumentIssues() }
  }

  private func reportDocumentIssues() {
    guard !saving, let document else { return }
    let state = document.documentState
    if state.contains(.inConflict), !document.hasUnsavedChanges {
      alert("다른 버전이 있어요", message: "파일 앱에서 버전 충돌을 해결한 다음 다시 저장해 주세요.")
    } else if state.contains(.savingError) || state.contains(.inConflict) {
      recover(.save, for: document)
    }
  }

  private func recover(_ request: Request, for document: MarkdownDocument) {
    guard let editor = session?.editor, editor.presentedViewController == nil
    else { return }
    let reason =
      document.documentState.contains(.inConflict)
      ? "파일 앱에서 버전 충돌을 해결해 주세요." : "저장 공간과 파일 접근 권한을 확인해 주세요."
    let alert = UIAlertController(
      title: "변경 내용을 저장할 수 없어요",
      message: reason + " 편집 중인 내용을 사본으로 저장하려면 공유 메뉴에서 ‘파일에 저장’을 선택하세요.",
      preferredStyle: .alert)
    alert.addAction(
      UIAlertAction(title: "다시 시도", style: .default) { [weak self] _ in
        self?.perform(request, for: document)
      })
    alert.addAction(
      UIAlertAction(title: "사본 저장 또는 공유", style: .default) { [weak self] _ in
        self?.share(document, copy: true)
      })
    if case .open(let url) = request {
      alert.addAction(
        UIAlertAction(title: "변경 사항 버리고 닫기", style: .destructive) { [weak self] _ in
          self?.perform(.discardAndOpen(url), for: document)
        })
    }
    alert.addAction(UIAlertAction(title: "계속 편집", style: .cancel))
    editor.present(alert, animated: true)
  }

  private func share(_ file: MarkdownDocument, copy: Bool) {
    guard file === document, let editor = session?.editor,
      editor.presentedViewController == nil
    else { return }
    do {
      let url = copy ? try file.writeRecoveryCopy() : file.fileURL
      let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
      if copy {
        sheet.completionWithItemsHandler = { _, _, _, _ in
          try? FileManager.default.removeItem(at: url)
        }
      }
      sheet.popoverPresentationController?.barButtonItem =
        editor.topViewController?.navigationItem.rightBarButtonItem
      editor.present(sheet, animated: true)
    } catch {
      alert("사본을 만들 수 없어요", message: error.localizedDescription)
    }
  }

  private func alert(_ title: String, message: String) {
    let presenter = session?.editor ?? browser.presentedViewController ?? browser
    guard presenter.presentedViewController == nil, !(presenter is UIAlertController) else {
      return
    }
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "확인", style: .default))
    presenter.present(alert, animated: true)
  }
}
