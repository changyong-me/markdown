import Foundation
import Testing
import XCUIAutomation

extension EditorTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["FILES_ROOT"] != nil))
  func editsOriginalFromFiles() throws {
    let root = try #require(ProcessInfo.processInfo.environment["FILES_ROOT"])
    let name = "Original-" + UUID().uuidString
    let file = URL(filePath: root).appending(component: "\(name).md")
    let source = "원본"
    try Data(source.utf8).write(to: file, options: .withoutOverwriting)
    defer { try? FileManager.default.removeItem(at: file) }

    let app = XCUIApplication()
    // Xcode installs the document handler on its first launch.
    app.launch()
    defer { app.terminate() }
    let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
    files.launch()
    defer { files.terminate() }
    let browse = files.tabBars.buttons["둘러보기"]
    browse.tap()
    // A second tap returns to Locations if Files restored a folder.
    browse.tap()
    files.staticTexts["나의 iPhone"].firstMatch.tap()
    let saved = files.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name))
      .firstMatch
    try #require(saved.waitForExistence(timeout: 10))
    saved.tap()
    if files.buttons["Markdown"].waitForExistence(timeout: 4) {
      files.buttons["Markdown"].tap()
    }
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 15))
    try #require(text.value as? String == source)
    text.tap()
    text.typeText("!")
    app.buttons["editor.close"].tap()
    try #require(text.waitForNonExistence(timeout: 10))
    #expect(try Data(contentsOf: file) == Data((source + "!").utf8))
  }
}
