import Foundation
import Testing

@testable import MarkdownApp

@MainActor
struct MarkdownDocumentTests {
  @Test(arguments: [true, false])
  func editsOnlyTheRequestedText(withBOM: Bool) async throws {
    let url = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    defer { try? FileManager.default.removeItem(at: url) }
    let prefix = withBOM ? Data([0xEF, 0xBB, 0xBF]) : Data()
    let source = "---\r\nkey: value\r\n---\r\n\r\n한글 🧭  \r\n__강조__"
    try (prefix + Data(source.utf8)).write(to: url)

    let file = MarkdownDocument(fileURL: url)
    try #require(await file.openForEditing())
    #expect(file.text == source)
    #expect(!file.hasUnsavedChanges)
    file.replaceText(source + "!")
    #expect(file.hasUnsavedChanges)
    try #require(await file.saveChanges())
    #expect(!file.hasUnsavedChanges)
    #expect(try Data(contentsOf: url) == prefix + Data((source + "!").utf8))

    file.replaceText(source + "?")
    try #require(await file.finishEditing())
    let reopened = MarkdownDocument(fileURL: url)
    try #require(await reopened.openForEditing())
    #expect(reopened.text == source + "?")
    try #require(await reopened.finishEditing())
    #expect(try Data(contentsOf: url) == prefix + Data((source + "?").utf8))
  }

  @Test
  func rejectsInvalidUTF8WithoutRewritingIt() async throws {
    let url = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).markdown")
    defer { try? FileManager.default.removeItem(at: url) }
    let invalid = Data([0xFF, 0xFE, 0x41, 0x00])
    try invalid.write(to: url)
    let file = MarkdownDocument(fileURL: url)
    #expect(await !file.openForEditing())
    #expect(try Data(contentsOf: url) == invalid)
  }

  @Test
  func reloadDoesNotDiscardUnsavedEdits() async throws {
    let url = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data().write(to: url)
    let file = MarkdownDocument(fileURL: url)
    try #require(await file.openForEditing())
    try file.load(fromContents: Data("다른 기기".utf8), ofType: nil)
    #expect(file.text == "다른 기기")
    file.replaceText("아직 저장하지 않은 내용")
    #expect(throws: CocoaError.self) {
      try file.load(fromContents: Data("외부 변경".utf8), ofType: nil)
    }
    #expect(file.text == "아직 저장하지 않은 내용")
    try #require(await file.finishEditing())
  }
}
