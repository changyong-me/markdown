import UIKit

@MainActor
final class SceneDelegate: UIResponder, UIWindowSceneDelegate,
  @MainActor UIDocumentBrowserViewControllerDelegate
{
  var window: UIWindow?
  private let browser = UIDocumentBrowserViewController(forOpening: nil)
  private var document: MarkdownDocument?
  private var transition: Task<Void, Never>?
  private var draftPaths: Set<String> = []

  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions
  ) {
    guard let scene = scene as? UIWindowScene else { return }
    browser.delegate = self
    browser.allowsDocumentCreation = true
    browser.localizedCreateDocumentActionTitle = "새 문서"
    let window = UIWindow(windowScene: scene)
    window.rootViewController = browser
    self.window = window
    window.makeKeyAndVisible()
    self.scene(scene, openURLContexts: connectionOptions.urlContexts)
  }

  func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    guard let context = contexts.first, context.url.isFileURL else { return }
    if context.options.openInPlace {
      show(context.url)
    } else {
      browser.revealDocument(at: context.url, importIfNeeded: true) { [weak self] url, error in
        if let url {
          self?.show(url)
        } else if let error {
          self?.alert("문서를 열 수 없어요", message: error.localizedDescription)
        }
      }
    }
  }

  func sceneDidEnterBackground(_ scene: UIScene) {
    guard let document, document.hasUnsavedChanges else { return }
    document.autosave(completionHandler: nil)
  }

  func documentBrowser(
    _ controller: UIDocumentBrowserViewController, didPickDocumentsAt urls: [URL]
  ) {
    if let url = urls.first { show(url) }
  }

  func documentBrowser(
    _ controller: UIDocumentBrowserViewController,
    didRequestDocumentCreationWithHandler importHandler:
      @escaping (URL?, UIDocumentBrowserViewController.ImportMode) -> Void
  ) {
    let directory = URL.temporaryDirectory.appending(component: UUID().uuidString)
    let draft = directory.appending(component: "제목 없음.md")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try Data().write(to: draft)
      draftPaths.insert(draft.standardizedFileURL.path)
      importHandler(draft, .move)
    } catch {
      importHandler(nil, .none)
      alert("새 문서를 만들 수 없어요", message: error.localizedDescription)
    }
  }

  // revealDocument has its own completion and may also trigger these creation callbacks.
  func documentBrowser(
    _ controller: UIDocumentBrowserViewController, didImportDocumentAt sourceURL: URL,
    toDestinationURL destinationURL: URL
  ) {
    guard draftPaths.remove(sourceURL.standardizedFileURL.path) != nil else { return }
    show(destinationURL)
  }

  func documentBrowser(
    _ controller: UIDocumentBrowserViewController, failedToImportDocumentAt documentURL: URL,
    error: (any Error)?
  ) {
    guard draftPaths.remove(documentURL.standardizedFileURL.path) != nil else { return }
    if let error { alert("문서를 가져올 수 없어요", message: error.localizedDescription) }
  }

  // Serialize browser taps and incoming Files requests across presentation and saving.
  private func show(_ url: URL?) {
    transition = Task { [self, previous = transition] in
      await previous?.value
      guard url != document?.fileURL else { return }
      guard await closeEditor(), let url else { return }
      let file = MarkdownDocument(fileURL: url)
      guard await file.openForEditing() else {
        alert("문서를 열 수 없어요", message: "파일에 접근할 수 있는지, UTF-8로 저장했는지 확인해 주세요.")
        return
      }
      if browser.presentedViewController != nil {
        await dismissPresentedController()
      }
      document = file
      let editor = EditorViewController(document: file) { [weak self] in self?.show(nil) }
      let navigation = UINavigationController(rootViewController: editor)
      navigation.modalPresentationStyle = .fullScreen
      await withCheckedContinuation { continuation in
        browser.present(navigation, animated: true) { continuation.resume() }
      }
      NotificationCenter.default.addObserver(
        self, selector: #selector(documentStateChanged(_:)),
        name: UIDocument.stateChangedNotification, object: file)
      reportDocumentIssues()
    }
  }

  private func closeEditor() async -> Bool {
    guard let document else { return true }
    let editor = browser.presentedViewController
    editor?.view.endEditing(true)
    editor?.view.isUserInteractionEnabled = false
    guard await document.finishEditing() else {
      editor?.view.isUserInteractionEnabled = true
      reportSaveFailure()
      return false
    }
    NotificationCenter.default.removeObserver(
      self, name: UIDocument.stateChangedNotification, object: document)
    self.document = nil
    await dismissPresentedController()
    return true
  }

  private func dismissPresentedController() async {
    await withCheckedContinuation { continuation in
      browser.dismiss(animated: true) { continuation.resume() }
    }
  }

  @objc private nonisolated func documentStateChanged(_ notification: Notification) {
    Task { @MainActor [weak self] in self?.reportDocumentIssues() }
  }

  private func reportDocumentIssues() {
    guard let state = document?.documentState else { return }
    if state.contains(.inConflict) {
      alert("다른 버전이 있어요", message: "파일 앱에서 버전 충돌을 해결한 다음 다시 저장해 주세요.")
    } else if state.contains(.savingError) {
      reportSaveFailure()
    }
  }

  private func reportSaveFailure() {
    alert("변경 내용을 저장할 수 없어요", message: "내용은 편집기에 남아 있어요. 저장 공간과 파일 접근 권한을 확인한 뒤 다시 시도해 주세요.")
  }

  private func alert(_ title: String, message: String) {
    let presenter = browser.presentedViewController ?? browser
    guard presenter.presentedViewController == nil, !(presenter is UIAlertController) else {
      return
    }
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "확인", style: .default))
    presenter.present(alert, animated: true)
  }
}
