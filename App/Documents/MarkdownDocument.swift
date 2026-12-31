import Synchronization
import UIKit

@MainActor
final class MarkdownDocument: UIDocument {
  private nonisolated static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

  // UIDocument may request a snapshot from a file coordination queue.
  private struct State: Sendable {
    var text = ""
    var hasByteOrderMark = false
    var onMove: (@MainActor () -> Void)?
    var onReload: (@MainActor () -> Void)?
    var onEditingEnabled: (@MainActor (Bool) -> Void)?
  }

  private nonisolated let state = Mutex(State())

  var text: String { state.withLock { $0.text } }

  var onMove: (@MainActor () -> Void)? {
    get { state.withLock { $0.onMove } }
    set { state.withLock { $0.onMove = newValue } }
  }

  nonisolated override func presentedItemDidMove(to newURL: URL) {
    super.presentedItemDidMove(to: newURL)
    if let onMove = state.withLock({ $0.onMove }) { DispatchQueue.main.async(execute: onMove) }
  }

  var onReload: (@MainActor () -> Void)? {
    get { state.withLock { $0.onReload } }
    set { state.withLock { $0.onReload = newValue } }
  }

  var onEditingEnabled: (@MainActor (Bool) -> Void)? {
    get { state.withLock { $0.onEditingEnabled } }
    set { state.withLock { $0.onEditingEnabled = newValue } }
  }

  func replaceText(_ text: String) {
    state.withLock { $0.text = text }
    updateChangeCount(.done)
  }

  nonisolated override func load(fromContents contents: Any, ofType typeName: String?) throws {
    guard let data = contents as? Data else { throw CocoaError(.fileReadCorruptFile) }
    let hasBOM = data.starts(with: Self.byteOrderMark)
    let bytes = data.dropFirst(hasBOM ? Self.byteOrderMark.count : 0)
    guard let source = String(validating: bytes, as: UTF8.self) else {
      throw CocoaError(.fileReadInapplicableStringEncoding)
    }
    guard !hasUnsavedChanges else { throw CocoaError(.fileReadUnknown) }
    let reload = state.withLock {
      $0.text = source
      $0.hasByteOrderMark = hasBOM
      return $0.onReload
    }
    if let reload { DispatchQueue.main.async(execute: reload) }
  }

  nonisolated override func contents(forType typeName: String) throws -> Any {
    guard !documentState.contains(.inConflict) else { throw CocoaError(.fileWriteFileExists) }
    return snapshot()
  }

  nonisolated override func autosave(completionHandler: (@Sendable (Bool) -> Void)?) {
    // UIDocument can import a read-only file and change fileURL before requesting contents.
    if hasUnsavedChanges, !FileManager.default.isWritableFile(atPath: fileURL.path) {
      completionHandler?(false)
      return
    }
    super.autosave(completionHandler: completionHandler)
  }

  private nonisolated func snapshot() -> Data {
    let (source, hasBOM) = state.withLock { ($0.text, $0.hasByteOrderMark) }
    var data = hasBOM ? Self.byteOrderMark : Data()
    data.append(contentsOf: source.utf8)
    return data
  }

  func writeRecoveryCopy() throws -> URL {
    let name = "복구 사본-\(UUID().uuidString.prefix(8)).\(fileURL.pathExtension)"
    let url = URL.temporaryDirectory.appending(component: name)
    try snapshot().write(to: url, options: .withoutOverwriting)
    return url
  }

  nonisolated override func disableEditing() { notifyEditor(enabled: false) }
  nonisolated override func enableEditing() { notifyEditor(enabled: true) }

  private nonisolated func notifyEditor(enabled: Bool) {
    if let callback = state.withLock({ $0.onEditingEnabled }) {
      DispatchQueue.main.async { callback(enabled) }
    }
  }

  // Call UIDocument on the main queue so its completion callbacks share the editor’s isolation.
  func openForEditing() async -> Bool {
    await withCheckedContinuation { continuation in
      open { continuation.resume(returning: $0) }
    }
  }

  func finishEditing() async -> Bool {
    guard await saveChanges() else { return false }
    return await closeDocument()
  }

  func discardChangesAndClose() async -> Bool {
    // UIDocument.close autosaves unless its change count is clear.
    let hadChanges = hasUnsavedChanges
    updateChangeCount(.cleared)
    let closed = await closeDocument()
    if !closed && hadChanges { updateChangeCount(.done) }
    return closed
  }

  private func closeDocument() async -> Bool {
    await withCheckedContinuation { continuation in
      close { continuation.resume(returning: $0) }
    }
  }

  func saveChanges() async -> Bool {
    await withCheckedContinuation { continuation in
      autosave { continuation.resume(returning: $0) }
    }
  }
}
