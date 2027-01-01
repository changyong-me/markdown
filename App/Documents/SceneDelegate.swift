import UIKit

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate,
  @MainActor UIDocumentBrowserViewControllerDelegate
{
  var window: UIWindow?
  private lazy var browser = DocumentBrowser { [weak self] in self?.createDocument() }
  private typealias Session = (file: MarkdownDocument, editor: EditorNavigationController)
  private var session: Session?
  private weak var recoveryAlert: UIAlertController?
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
      perform(.importAndOpen(context.url))
    }
  }

  func sceneDidEnterBackground(_ scene: UIScene) {
    guard let file = session?.file, file.hasUnsavedChanges else { return }
    perform(.edit(file, .save))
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
      perform(
        .importAndOpen(draft) {
          try? FileManager.default.removeItem(at: directory)
        })
    } catch {
      alert("새 문서를 만들 수 없어요", message: error.localizedDescription)
    }
  }

  private enum Request {
    case open(URL)
    case importAndOpen(URL, cleanup: (@MainActor () -> Void)? = nil)
    case edit(MarkdownDocument, Edit)
  }

  private enum Edit: Equatable {
    case close(thenOpen: URL?, discardChanges: Bool = false)
    case save
    case document(EditorViewController.DocumentAction)
    case shareRecoveryCopy
  }

  // Serialize browser taps, incoming Files requests and retries for the same editor.
  private func perform(_ request: Request) {
    transition = Task { [self, previous = transition] in
      await previous?.value
      let url: URL?
      switch request {
      case .open(let target):
        url = await prepareToOpen(target)
      case .importAndOpen(let source, let cleanup):
        defer { cleanup?() }
        do {
          let target = try await browser.revealDocument(at: source, importIfNeeded: true)
          url = await prepareToOpen(target)
        } catch {
          alert("문서를 열 수 없어요", message: error.localizedDescription)
          return
        }
      case .edit(let file, let edit):
        guard let session, session.file === file else { return }
        url = await finish(edit, in: session)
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
        onClose: { [weak self] in self?.perform(.edit(file, .close(thenOpen: nil))) },
        onDocumentAction: { [weak self] in self?.perform(.edit(file, .document($0))) })
      let navigation = EditorNavigationController(editor: editor)
      session = (file, navigation)
      await withCheckedContinuation { continuation in
        browser.present(navigation, animated: true) { continuation.resume() }
      }
      NotificationCenter.default.addObserver(
        self, selector: #selector(documentStateChanged(_:)),
        name: UIDocument.stateChangedNotification, object: file)
      reportDocumentIssues(for: ObjectIdentifier(file))
    }
  }

  private func prepareToOpen(_ url: URL) async -> URL? {
    guard let session else { return url }
    guard url != session.file.fileURL else { return nil }
    return await finish(.close(thenOpen: url), in: session)
  }

  private func finish(_ request: Edit, in session: Session) async -> URL? {
    let (document, editor) = session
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
    case .shareRecoveryCopy:
      share(session, copy: true)
      return nil
    case .save, .document:
      guard await document.saveChanges() else {
        _ = await editor.completeSwipe(documentClosed: false)
        recover(request, in: session)
        return nil
      }
      if case .document(let action) = request {
        await handle(action, in: session)
      }
      return nil
    case .close(let url, let discardChanges):
      let closed =
        discardChanges
        ? await document.discardChangesAndClose() : await document.finishEditing()
      let dismissed = await editor.completeSwipe(documentClosed: closed)
      guard closed else {
        // A background save can already be offering a retry without the new destination.
        if let recoveryAlert, editor.presentedViewController === recoveryAlert {
          await dismiss(recoveryAlert)
        }
        recover(.close(thenOpen: url), in: session)
        return nil
      }
      NotificationCenter.default.removeObserver(
        self, name: UIDocument.stateChangedNotification, object: document)
      self.session = nil
      if !dismissed { await dismiss(editor) }
      return url
    }
  }

  private func handle(_ action: EditorViewController.DocumentAction, in session: Session) async {
    let (document, editor) = session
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
      share(session, copy: false)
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
    guard let file = notification.object as? MarkdownDocument else { return }
    let documentID = ObjectIdentifier(file)
    Task { @MainActor [weak self] in self?.reportDocumentIssues(for: documentID) }
  }

  private func reportDocumentIssues(for documentID: ObjectIdentifier) {
    guard !saving, let session, ObjectIdentifier(session.file) == documentID else { return }
    let document = session.file
    let state = document.documentState
    if state.contains(.inConflict), !document.hasUnsavedChanges {
      alert("다른 버전이 있어요", message: "파일 앱에서 버전 충돌을 해결한 다음 다시 저장해 주세요.")
    } else if state.contains(.savingError) || state.contains(.inConflict) {
      recover(.save, in: session)
    }
  }

  private func recover(_ request: Edit, in session: Session) {
    let (document, editor) = session
    guard editor.presentedViewController == nil else { return }
    let reason =
      document.documentState.contains(.inConflict)
      ? "파일 앱에서 버전 충돌을 해결해 주세요." : "저장 공간과 파일 접근 권한을 확인해 주세요."
    let alert = UIAlertController(
      title: "변경 내용을 저장할 수 없어요",
      message: reason + " 편집 중인 내용을 사본으로 저장하려면 공유 메뉴에서 ‘파일에 저장’을 선택하세요.",
      preferredStyle: .alert)
    alert.addAction(
      UIAlertAction(title: "다시 시도", style: .default) { [weak self] _ in
        self?.perform(.edit(document, request))
      })
    alert.addAction(
      UIAlertAction(title: "사본 저장 또는 공유", style: .default) { [weak self] _ in
        self?.perform(.edit(document, .shareRecoveryCopy))
      })
    if case .close(let url, _) = request {
      alert.addAction(
        UIAlertAction(title: "변경 사항 버리고 닫기", style: .destructive) { [weak self] _ in
          self?.perform(.edit(document, .close(thenOpen: url, discardChanges: true)))
        })
    }
    alert.addAction(UIAlertAction(title: "계속 편집", style: .cancel))
    recoveryAlert = alert
    editor.present(alert, animated: true)
  }

  private func share(_ session: Session, copy: Bool) {
    let (file, editor) = session
    guard editor.presentedViewController == nil else { return }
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
