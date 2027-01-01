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
    defer { files.terminate() }
    try openInFiles(file, using: files)
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 15))
    try #require(text.value as? String == source)
    text.tap()
    text.typeText("!")
    app.buttons["editor.close"].tap()
    try #require(text.waitForNonExistence(timeout: 10))
    #expect(try Data(contentsOf: file) == Data((source + "!").utf8))
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["FILES_ROOT"] != nil))
  func retryAfterBackgroundSaveFailureOpensTheRequestedDocument() throws {
    let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["FILES_ROOT"]))
    let suffix = String(UUID().uuidString.prefix(8))
    let first = root.appending(component: "First-\(suffix).md")
    let next = root.appending(component: "Next-\(suffix).md")
    let manager = FileManager.default
    try Data("원문".utf8).write(to: first, options: .withoutOverwriting)
    defer { try? manager.removeItem(at: first) }
    try Data("다음 문서".utf8).write(to: next, options: .withoutOverwriting)
    defer { try? manager.removeItem(at: next) }

    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }
    let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
    defer { files.terminate() }
    try openInFiles(first, using: files)
    let text = app.textViews["editor.text"]
    try #require(text.waitForExistence(timeout: 15))
    try #require(text.value as? String == "원문")
    try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: first.path)
    text.tap()
    text.typeText("!")
    try openInFiles(next, using: files)
    let retry = app.buttons["다시 시도"]
    try #require(retry.waitForExistence(timeout: 10))
    #expect(app.buttons["변경 사항 버리고 닫기"].waitForExistence(timeout: 5))
    #expect(try Data(contentsOf: first) == Data("원문".utf8))
    try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: first.path)
    retry.tap()
    try #require(app.navigationBars["Next-\(suffix)"].waitForExistence(timeout: 10))
    #expect(text.value as? String == "다음 문서")
    #expect(try Data(contentsOf: first) == Data("원문!".utf8))
    app.buttons["editor.close"].tap()
    try #require(text.waitForNonExistence(timeout: 10))
  }

  private func openInFiles(_ url: URL, using files: XCUIApplication) throws {
    files.activate()
    let name = url.deletingPathExtension().lastPathComponent
    let saved = files.cells.matching(NSPredicate(format: "label BEGINSWITH %@", name))
      .firstMatch
    var canTapSavedFile: Bool { saved.exists && saved.isHittable }
    if !canTapSavedFile {
      let browse = files.tabBars.buttons["둘러보기"]
      try #require(browse.wait(for: \.isHittable, toEqual: true, timeout: 5))
      browse.tap()
      // A second tap returns to Locations if Files restored a folder.
      browse.tap()
      files.staticTexts["나의 iPhone"].firstMatch.tap()
      try #require(files.cells.firstMatch.waitForExistence(timeout: 10))
      // Files creates distant cells only as they scroll into view.
      let start = files.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
      let end = files.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
      let deadline = ContinuousClock.now + .seconds(10)
      while !canTapSavedFile && ContinuousClock.now < deadline {
        start.press(
          forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
      }
      try #require(canTapSavedFile)
    }
    saved.tap()
    let markdown = files.buttons["Markdown"]
    if markdown.waitForExistence(timeout: 4) {
      try #require(files.navigationBars[name].waitForExistence(timeout: 5))
      try #require(markdown.wait(for: \.isHittable, toEqual: true, timeout: 5))
      markdown.tap()
    }
  }
}
