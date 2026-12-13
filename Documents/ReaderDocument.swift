import CryptoKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import os

@MainActor enum FileAccess {
  struct Record: Codable {
    let name: String
    let data: Data
    func resolve() -> URL? {
      var stale = false
      return try? URL(
        resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
        relativeTo: nil, bookmarkDataIsStale: &stale)
    }
  }
  static var history: [Record] {
    get {
      guard let data = UserDefaults.standard.data(forKey: "recentFiles") else { return [] }
      return (try? PropertyListDecoder().decode([Record].self, from: data)) ?? []
    }
    set {
      UserDefaults.standard.set(try? PropertyListEncoder().encode(newValue), forKey: "recentFiles")
    }
  }
  static func remember(_ url: URL) {
    guard
      let data = try? url.bookmarkData(
        options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    else { return }
    var files = history
    files.removeAll { $0.resolve()?.standardizedFileURL == url.standardizedFileURL }
    files.insert(Record(name: url.lastPathComponent, data: data), at: 0)
    history = Array(files.prefix(12))
  }
  static func pageKey(_ url: URL?) -> String {
    let name = url?.standardizedFileURL.path ?? UUID().uuidString
    return "pages." + SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

// Keep unmodified copies byte-identical, even after unlocking the display copy.
enum ReaderStorage {
  static func decode(_ bytes: Data) throws -> PDFDocument {
    guard let pdf = PDFDocument(data: bytes), pdf.isLocked || pdf.pageCount > 0 else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return pdf
  }
  static func validatedCopy(_ bytes: Data) throws -> Data {
    _ = try decode(bytes)
    return bytes
  }
}

@objc(MarginPDFDocument)
final class ReaderDocument: NSDocument {
  var scope: URL?
  private nonisolated let original = OSAllocatedUnfairLock(initialState: Data())
  private(set) var model: ReaderSession?
  // NSDocument tracks undo groups and asks to save on close. Only explicit
  // Save and Save As operations write an edited PDF to its destination.
  nonisolated override class var autosavesInPlace: Bool { false }
  override func save(_ sender: Any?) {
    model?.canvas?.drawing?.draft?.done()
    super.save(sender)
  }
  override func saveAs(_ sender: Any?) {
    model?.canvas?.drawing?.draft?.done()
    super.saveAs(sender)
  }
  override func save(
    to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType,
    completionHandler: @escaping (Error?) -> Void
  ) {
    super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
      if error == nil && saveOperation == .saveAsOperation {
        FileAccess.remember(url)
        self?.model?.loadBookmarks(for: url)
      }
      completionHandler(error)
    }
  }
  nonisolated override class var preservesVersions: Bool { true }
  override func read(from data: Data, ofType typeName: String) throws {
    // NSDocument serializes reads on the main thread unless concurrent reading is opted into.
    try MainActor.assumeIsolated {
      let pdf = try ReaderStorage.decode(data)
      original.withLock { $0 = data }
      model?.stop()
      let next = ReaderSession(pdf)
      next.owner = self
      next.signedInput = data.range(of: Data("/ByteRange".utf8)) != nil
      if data.range(of: Data("/MarginOpacity".utf8)) != nil { next.restorePaint() }
      model = next
      for wc in windowControllers {
        (wc as? ReaderWindow)?.display(next, url: fileURL)
      }
    }
  }
  override func data(ofType typeName: String) throws -> Data {
    // NSDocument defaults to synchronous writing. Only touch the live PDF on the main actor.
    guard Thread.isMainThread else { throw CocoaError(.fileWriteUnknown) }
    return try MainActor.assumeIsolated {
      guard let model, !model.changedPages.isEmpty else {
        return try ReaderStorage.validatedCopy(original.withLock { $0 })
      }
      guard model.canMark else { throw CocoaError(.fileWriteNoPermission) }
      return try model.checkedData(original: original.withLock { $0 })
    }
  }
  override func makeWindowControllers() {
    guard let model else { return }
    let w = MarginWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1130, height: 765),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered, defer: false)
    w.configureTabs()
    w.minSize = NSSize(width: 770, height: 440)
    w.titlebarSeparatorStyle = .none
    w.acceptsMouseMovedEvents = true
    w.isReleasedWhenClosed = false

    let wc = ReaderWindow(window: w)
    addWindowController(wc)
    wc.display(model, url: fileURL)
    let screen = w.screen?.visibleFrame.size ?? NSSize(width: 1200, height: 860)
    w.setContentSize(
      NSSize(width: min(1130, screen.width * 0.90), height: min(775, screen.height * 0.90)))
    w.center()
    w.setFrameAutosaveName("ReaderWindowV1")
    if let fileURL { FileAccess.remember(fileURL) }
  }
  override func close() {
    model?.stop()
    super.close()
    DispatchQueue.main.async {
      guard NSDocumentController.shared.documents.isEmpty,
        let app = NSApp.delegate as? MarginApp, !app.terminating
      else { return }
      app.home(nil)
    }
    scope?.stopAccessingSecurityScopedResource()
    scope = nil
    model = nil
    original.withLock { $0 = Data() }
  }
}

final class ReaderWindow: NSWindowController {
  private weak var state: ReaderSession?
  func display(_ session: ReaderSession, url: URL?) {
    session.loadBookmarks(for: url)
    state = session
    let host = NSHostingController(rootView: Workspace(state: session))
    host.sizingOptions = [.minSize]
    window?.contentViewController = host
  }
  @objc func marginFind(_ sender: Any?) { state?.find() }
  @objc func marginNext(_ sender: Any?) { state?.stepMatch(1) }
  @objc func marginPrevious(_ sender: Any?) { state?.stepMatch(-1) }
  @objc func marginIn(_ sender: Any?) { state?.scale(by: 1.2) }
  @objc func marginOut(_ sender: Any?) { state?.scale(by: 1 / 1.2) }
  @objc func marginFit(_ sender: Any?) { state?.fit() }
  @objc func marginComments(_ sender: Any?) { state?.showComments.toggle() }
  @objc func marginSidebar(_ sender: Any?) { state?.toggleSidebar() }
}
