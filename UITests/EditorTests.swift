import Foundation
import Testing
import XCUIAutomation

@MainActor
@Suite(.serialized)
struct EditorTests {
  @Test
  func createsAnEditableDocumentFromTheLaunchScreen() throws {
    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }
    let create = app.buttons.matching(identifier: "새로운 문서")
    try #require(create.firstMatch.waitForExistence(timeout: 20))
    try #require(create.count == 1)
    try #require(create.element.wait(for: \.isHittable, toEqual: true, timeout: 10))
    #expect(app.staticTexts["Markdown"].exists)
    create.element.tap()
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 15))
    text.tap()
    text.typeText("# Notes")
    #expect(text.value as? String == "# Notes")
    app.buttons["editor.close"].tap()
    try #require(text.waitForNonExistence(timeout: 10))
    try #require(create.element.wait(for: \.isHittable, toEqual: true, timeout: 10))
    create.element.tap()
    try #require(text.waitForExistence(timeout: 15))
    #expect(text.value as? String == "")
    app.buttons["editor.close"].tap()
    try #require(text.waitForNonExistence(timeout: 10))
  }

  @Test
  func editsImportedCopyWithoutChangingOriginal() throws {
    let name = "Note-" + UUID().uuidString.prefix(8)
    let file = URL.temporaryDirectory.appending(component: "\(name).md")
    let source = "# 산책 계획\n\n**만날 곳**은 입구예요.  \n- [ ] 물 챙기기"
    try Data(source.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    // iOS imports the runner's private file. Reopen the resulting document in place.
    let app = XCUIApplication()
    app.open(file)
    defer { app.terminate() }
    let text = app.textViews["editor.text"]
    let saved = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", String(name)))
      .firstMatch
    try #require(text.waitForExistence(timeout: 20))
    #expect(text.value as? String == source)
    text.tap()
    text.typeText("\n")
    #expect(text.value as? String == source + "\n- [ ] ")
    text.typeText("\n")
    #expect(text.value as? String == source + "\n")
    text.typeText("map")
    app.buttons["editor.checklist"].tap()
    let expected = source + "\n- [ ] map"
    #expect(text.value as? String == expected)
    app.buttons["editor.undo"].tap()
    #expect(text.value as? String == source + "\nmap")
    app.buttons["editor.redo"].tap()
    #expect(text.value as? String == expected)
    app.buttons["editor.dismissKeyboard"].tap()

    app.buttons["editor.close"].tap()
    try #require(saved.waitForExistence(timeout: 10))
    saved.tap()
    try #require(text.waitForExistence(timeout: 10))
    #expect(text.value as? String == expected)
    text.tap()
    text.typeText("!")
    app.buttons["editor.close"].tap()
    try #require(saved.waitForExistence(timeout: 10))
    saved.tap()
    try #require(text.waitForExistence(timeout: 10))
    #expect(text.value as? String == expected + "!")
    #expect(try Data(contentsOf: file) == Data(source.utf8))
  }
}
