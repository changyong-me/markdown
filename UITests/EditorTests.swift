import Foundation
import Testing
import XCUIAutomation

@MainActor
struct EditorTests {
  @Test
  func editsPersistAfterReopeningFromFiles() throws {
    let name = "Note-" + UUID().uuidString.prefix(8)
    let file = URL.temporaryDirectory.appending(component: "\(name).md")
    let source = "# 산책 계획\n\n**만날 곳**은 입구예요.  \n- [ ] 물 챙기기"
    try Data(source.utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }

    // iOS imports the runner's private file. Reopen the resulting document in place.
    let app = XCUIApplication()
    app.open(file)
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
  }
}
