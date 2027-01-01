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
  func retriesReadOnlyDocumentAtItsOriginalURL() async throws {
    let files = FileManager.default
    let url = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).md")
    defer { try? files.removeItem(at: url) }
    let original = Data("원문".utf8)
    try original.write(to: url)
    let file = MarkdownDocument(fileURL: url)
    try #require(await file.openForEditing())
    file.replaceText("원문!")

    try files.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
    try #require(await !file.finishEditing())
    #expect(file.fileURL == url)
    #expect(file.hasUnsavedChanges)
    #expect(!file.documentState.contains(.closed))
    #expect(try Data(contentsOf: url) == original)
    let copy = try file.writeRecoveryCopy()
    defer { try? files.removeItem(at: copy) }
    #expect(try Data(contentsOf: copy) == Data("원문!".utf8))

    try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    try #require(await file.finishEditing())
    #expect(file.fileURL == url)
    #expect(file.documentState.contains(.closed))
    #expect(try Data(contentsOf: url) == Data("원문!".utf8))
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

  @Test(arguments: [true, false])
  func failedSaveKeepsEditsUntilRetryOrDiscard(discard: Bool) async throws {
    let files = FileManager.default
    let root = URL.temporaryDirectory.appending(component: UUID().uuidString)
    let folder = root.appending(component: "folder")
    let moved = root.appending(component: "moved")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let url = folder.appending(component: "Note.md")
    let bom = Data([0xEF, 0xBB, 0xBF])
    let original = bom + Data("원문".utf8)
    try original.write(to: url)
    let file = MarkdownDocument(fileURL: url)
    try #require(await file.openForEditing())

    // Block writes even if the system tries to recreate the missing directory.
    try files.moveItem(at: folder, to: moved)
    try Data().write(to: folder)
    let edited = "수정  \r\n**메모**"
    file.replaceText(edited)
    try #require(await !file.finishEditing())
    let copy = try file.writeRecoveryCopy()
    defer { try? files.removeItem(at: copy) }
    #expect(try Data(contentsOf: copy) == bom + Data(edited.utf8))
    #expect(file.hasUnsavedChanges)
    #expect(file.text == edited)
    #expect(!file.documentState.contains(.closed))

    if discard {
      try #require(await file.discardChangesAndClose())
      #expect(try Data(contentsOf: moved.appending(component: "Note.md")) == original)
    } else {
      try files.removeItem(at: folder)
      try files.moveItem(at: moved, to: folder)
      file.replaceText(edited + "!")
      try #require(await file.finishEditing())
      #expect(try Data(contentsOf: url) == bom + Data((edited + "!").utf8))
    }
    #expect(file.documentState.contains(.closed))
    #expect(try Data(contentsOf: copy) == bom + Data(edited.utf8))
  }
}
