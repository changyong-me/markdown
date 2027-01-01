import Foundation
import Testing
import XCUIAutomation

@MainActor
@Suite(.serialized)
struct EditorTests {
  @Test
  func createsDocumentsFromTheLaunchScreenAndExpandedBrowser() throws {
    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }
    let create = app.buttons.matching(identifier: "새로운 문서")
    try #require(create.firstMatch.waitForExistence(timeout: 20))
    try #require(create.count == 1)
    try #require(create.element.wait(for: \.isHittable, toEqual: true, timeout: 10))
    let pencil = app.buttons["browser.create"]
    #expect(!pencil.exists)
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

    // Drag the sheet header so a populated file list doesn't scroll instead.
    let header = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.51))
    let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.08))
    header.press(forDuration: 0.15, thenDragTo: top)
    try #require(pencil.wait(for: \.isHittable, toEqual: true, timeout: 10))
    #expect(pencil.label == "새로운 문서")
    pencil.tap()
    try #require(text.waitForExistence(timeout: 15))
    #expect(text.value as? String == "")
    text.tap()
    text.typeText("Second")
    #expect(text.value as? String == "Second")
    app.buttons["editor.close"].tap()
    try #require(text.waitForNonExistence(timeout: 10))

    try #require(pencil.wait(for: \.isHittable, toEqual: true, timeout: 10))
    let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.7))
    top.press(forDuration: 0.15, thenDragTo: bottom)
    try #require(pencil.waitForNonExistence(timeout: 10))
    #expect(create.element.wait(for: \.isHittable, toEqual: true, timeout: 10))
  }

  @Test
  func editsImportedCopyWithoutChangingOriginal() throws {
    let name = "Note-" + String(UUID().uuidString.prefix(8))
    let file = URL.temporaryDirectory.appending(component: "\(name).md")
    let source = "# 산책 계획\n\n**만날 곳**은 입구예요.  \n- [ ] 물 챙기기"
    try Data(source.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    // iOS imports the runner's private file. Reopen the resulting document in place.
    let app = XCUIApplication()
    app.open(file)
    defer { app.terminate() }
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 20))
    #expect(text.value as? String == source)
    text.tap()
    text.typeText("\n")
    #expect(text.value as? String == source + "\n- [ ] ")
    text.typeText("\n")
    #expect(text.value as? String == source + "\n")
    text.typeText("map")
    app.buttons["editor.list"].tap()
    app.buttons["editor.checklist"].tap()
    let expected = source + "\n- [ ] map"
    #expect(text.value as? String == expected)
    app.buttons["editor.menu"].tap()
    app.buttons["editor.undo"].tap()
    #expect(text.value as? String == source + "\nmap")
    app.buttons["editor.dismissKeyboard"].tap()
    app.buttons["editor.menu"].tap()
    app.buttons["editor.redo"].tap()
    #expect(text.value as? String == expected)

    app.buttons["editor.close"].tap()
    try reopenImportedDocument(name, in: app)
    #expect(text.value as? String == expected)
    text.tap()
    text.typeText("!")
    app.buttons["editor.close"].tap()
    try reopenImportedDocument(name, in: app)
    #expect(text.value as? String == expected + "!")
    #expect(try Data(contentsOf: file) == Data(source.utf8))
  }

  func reopenImportedDocument(_ name: String, in app: XCUIApplication) throws {
    let text = app.textViews["editor.text"]
    try #require(text.waitForNonExistence(timeout: 10))
    let recents = app.tabBars.buttons["최근 항목"]
    try #require(recents.waitForExistence(timeout: 10))
    if !recents.isSelected { recents.tap() }
    let saved = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    try #require(saved.waitForExistence(timeout: 10))
    saved.tap()
    try #require(text.waitForExistence(timeout: 10))
  }
}
