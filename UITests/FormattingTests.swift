import Foundation
import Testing
import XCUIAutomation

extension EditorTests {
  @Test
  func undoAndRedoKeepChecklistStateAcrossKeyboardDismissal() throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    try Data("map".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let app = XCUIApplication()
    app.open(file)
    defer { app.terminate() }
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 20))
    text.tap()
    app.buttons["editor.list"].tap()
    app.buttons["editor.checklist"].tap()
    #expect(text.value as? String == "- [ ] map")
    app.buttons["editor.menu"].tap()
    app.buttons["editor.undo"].tap()
    #expect(text.value as? String == "map")
    app.buttons["editor.dismissKeyboard"].tap()
    app.buttons["editor.menu"].tap()
    app.buttons["editor.redo"].tap()
    #expect(text.value as? String == "- [ ] map")
    #expect(!app.buttons["editor.dismissKeyboard"].exists)
    app.buttons["editor.close"].tap()
  }

  @Test
  func headingAndQuoteCanBeChangedIndependently() throws {
    let file = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    try Data("주제".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let app = XCUIApplication()
    app.open(file)
    defer { app.terminate() }
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 20))
    text.tap()
    let paragraph = app.buttons["editor.paragraph"]
    try #require(paragraph.waitForExistence(timeout: 10))
    for id in ["paragraph", "character", "list", "code", "insert", "dismissKeyboard"] {
      let button = app.buttons["editor." + id]
      #expect(button.isHittable)
      #expect(button.frame.width >= 44 && button.frame.height >= 44)
    }
    paragraph.tap()
    app.buttons["editor.h2"].tap()
    #expect(text.value as? String == "## 주제")
    paragraph.tap()
    app.buttons["editor.quote"].tap()
    #expect(text.value as? String == "> ## 주제")
    paragraph.tap()
    app.buttons["editor.body"].tap()
    #expect(text.value as? String == "> 주제")

    app.buttons["editor.menu"].tap()
    #expect(app.buttons["editor.find"].label == "찾기")
    #expect(!app.buttons["목차"].exists)
    app.buttons["editor.undo"].tap()
    #expect(text.value as? String == "> ## 주제")
    app.buttons["editor.close"].tap()
  }
}
