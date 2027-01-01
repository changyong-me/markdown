import Foundation
import Testing
import XCUIAutomation

extension EditorTests {
  @Test
  func typingAfterFormatStaysBetweenTheSameCharacters() throws {
    try withImportedText("#   제목") { app, text, _ in
      text.tap()
      text.typeKey(.leftArrow, modifierFlags: [])
      text.typeText("!")
      try #require(text.value as? String == "#   제!목")
      try format(in: app, expecting: "# 제!목")
      text.typeText("?")
      #expect(text.value as? String == "# 제!?목")
      app.buttons["editor.close"].tap()
    }
  }

  @Test
  func typingAfterFormatReplacesTheSelectionIncludingLeadingPunctuation() throws {
    try withImportedText("앞\n   __!주의__") { app, text, _ in
      text.tap()
      for _ in "__" { text.typeKey(.leftArrow, modifierFlags: []) }
      for _ in "!주의" { text.typeKey(.leftArrow, modifierFlags: [.shift]) }
      try format(in: app, expecting: "앞\n**!주의**")
      text.typeText("?")
      #expect(text.value as? String == "앞\n**?**")
      app.buttons["editor.close"].tap()
    }
  }

  @Test(arguments: [false, true])
  func replacingSelectedTextAfterFormatHistory(redo: Bool) throws {
    try withImportedText("#   한글") { app, text, _ in
      text.tap()
      text.typeKey(.leftArrow, modifierFlags: [])
      text.typeKey(.leftArrow, modifierFlags: [.shift])
      try format(in: app, expecting: "# 한글")
      app.buttons["editor.menu"].tap()
      app.buttons["editor.undo"].tap()
      try #require(text.value as? String == "#   한글")
      if redo {
        app.buttons["editor.menu"].tap()
        app.buttons["editor.redo"].tap()
        try #require(text.value as? String == "# 한글")
      }
      text.typeText("!")
      #expect(text.value as? String == (redo ? "# !글" : "#   !글"))
      app.buttons["editor.close"].tap()
    }
  }

  @Test
  func editsAQuotedHeadingInAListThroughTheKeyboardToolbar() throws {
    try withImportedText("- > ## 제목") { app, text, _ in
      text.tap()
      let paragraph = app.buttons["editor.paragraph"]
      try #require(paragraph.waitForExistence(timeout: 10))
      paragraph.tap()
      app.buttons["editor.body"].tap()
      #expect(text.value as? String == "- > 제목")
      paragraph.tap()
      app.buttons["editor.quote"].tap()
      #expect(text.value as? String == "- 제목")
      app.buttons["editor.menu"].tap()
      app.buttons["editor.undo"].tap()
      #expect(text.value as? String == "- > 제목")
      app.buttons["editor.close"].tap()
    }
  }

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

  @Test
  func formatsTheWholeDocumentWithoutOpeningTheKeyboardAndUndoesInOneStep() throws {
    let source = "*   __하나__\n*   _둘_\n\n\n#   셋"
    let expected = "- **하나**\n- *둘*\n\n# 셋"
    try withImportedText(source) { app, text, name in
      try format(in: app, expecting: expected)
      #expect(!app.buttons["editor.dismissKeyboard"].exists)

      text.tap()
      app.buttons["editor.menu"].tap()
      app.buttons["editor.undo"].tap()
      #expect(text.value as? String == source)
      app.buttons["editor.dismissKeyboard"].tap()
      app.buttons["editor.menu"].tap()
      app.buttons["editor.redo"].tap()
      #expect(text.value as? String == expected)
      app.buttons["editor.close"].tap()
      try reopenImportedDocument(name, in: app)
      #expect(text.value as? String == expected)
      app.buttons["editor.close"].tap()
    }
  }

  @Test
  func typingAfterUndoingFormatResumesAtTheOriginalCaret() throws {
    let source = "#   제목"
    try withImportedText(source) { app, text, _ in
      text.tap()
      text.typeText("!")
      try format(in: app, expecting: "# 제목!")
      app.buttons["editor.menu"].tap()
      app.buttons["editor.undo"].tap()
      #expect(text.value as? String == source + "!")
      text.typeText("?")
      #expect(text.value as? String == source + "!?")
      app.buttons["editor.close"].tap()
    }
  }

  private func withImportedText(
    _ source: String, check: (XCUIApplication, XCUIElement, String) throws -> Void
  ) throws {
    let name = "Format-" + String(UUID().uuidString.prefix(8))
    let file = URL.temporaryDirectory.appending(component: "\(name).md")
    try Data(source.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let app = XCUIApplication()
    app.open(file)
    defer { app.terminate() }
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 20))
    #expect(text.value as? String == source)
    try check(app, text, name)
  }

  private func format(in app: XCUIApplication, expecting expected: String) throws {
    app.buttons["editor.menu"].tap()
    app.buttons["editor.format"].tap()
    let formatted = app.textViews.matching(NSPredicate(format: "value == %@", expected)).firstMatch
    try #require(formatted.waitForExistence(timeout: 10))
  }
}
