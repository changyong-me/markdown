import Foundation
import Testing
import XCUIAutomation

extension EditorTests {
  @Test
  func renamesTheOpenDocumentAndSavesFurtherEdits() throws {
    let suffix = String(UUID().uuidString.prefix(8))
    let name = "Before-" + suffix
    let updated = "After-" + suffix
    let file = URL.temporaryDirectory.appending(component: "\(name).md")
    try Data("한글".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let app = XCUIApplication()
    app.open(file)
    defer { app.terminate() }
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 20))
    text.tap()
    text.typeText("!")
    let title = app.navigationBars.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", name)
    ).firstMatch
    title.tap()
    #expect(app.buttons["공유"].exists)
    app.buttons["이름 변경"].tap()
    let field = app.navigationBars.textFields.firstMatch
    try #require(field.waitForExistence(timeout: 5))
    field.typeText(updated + "\n")
    try #require(app.navigationBars[updated].waitForExistence(timeout: 10))
    text.tap()
    text.typeText("?")
    app.buttons["editor.close"].tap()
    try reopenImportedDocument(updated, in: app)
    #expect(text.value as? String == "한글!?")
    #expect(try Data(contentsOf: file) == Data("한글".utf8))
  }

  @Test
  func cancellingCopyAndMoveKeepsTheCurrentDocument() throws {
    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }
    let create = app.buttons["새로운 문서"]
    try #require(create.waitForExistence(timeout: 20))
    create.tap()
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 15))
    text.tap()
    text.typeText("draft")
    let name = app.navigationBars.containing(.button, identifier: "editor.close")
      .firstMatch.identifier
    let title = app.navigationBars.buttons.matching(
      NSPredicate(format: "label BEGINSWITH %@", name)
    ).firstMatch
    for (command, confirmation) in [("복제", "저장"), ("이동", "이동")] {
      title.tap()
      app.buttons[command].tap()
      let action = app.buttons["DOCPicker.actionButton"]
      try #require(action.waitForExistence(timeout: 10))
      #expect(action.label == confirmation)
      app.buttons["취소"].firstMatch.tap()
      try #require(action.waitForNonExistence(timeout: 10))
      #expect(app.navigationBars[name].exists)
      #expect(text.value as? String == "draft")
    }
    app.buttons["editor.close"].tap()
  }
}
