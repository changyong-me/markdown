import UIKit

final class DocumentBrowser: UIDocumentBrowserViewController, UISheetPresentationControllerDelegate
{
  let createAction: UIAction
  private let createButton: UIBarButtonItem

  init(onCreate: @escaping @MainActor () -> Void) {
    createAction = UIAction(title: "새로운 문서") { _ in onCreate() }
    createButton = UIBarButtonItem(systemItem: .compose, primaryAction: createAction)
    super.init(forOpening: nil)
    createButton.accessibilityIdentifier = "browser.create"
    createButton.accessibilityLabel = createAction.title
    createButton.sharesBackground = false
    allowsDocumentCreation = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError() }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard let sheet = sheetPresentationController else { return }
    sheet.delegate = self
    updateCreateButton(in: sheet)
  }

  func sheetPresentationControllerDidChangeSelectedDetentIdentifier(
    _ sheetPresentationController: UISheetPresentationController
  ) {
    updateCreateButton(in: sheetPresentationController)
  }

  private func updateCreateButton(in sheet: UISheetPresentationController) {
    // The system document browser supplies its own detents, sorted by height.
    let expanded = sheet.selectedDetentIdentifier == sheet.detents.last?.identifier
    additionalTrailingNavigationBarButtonItems = expanded ? [.flexibleSpace(), createButton] : []
  }
}
