import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

#if !READER_CHECKS
  @main
#endif
@MainActor
final class MarginApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let recent = NSMenu(title: "Open Recent")
  static func main() {
    let app = NSApplication.shared
    let delegate = MarginApp()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    _ = NSDocumentController.shared
    app.mainMenu = delegate.menus()
    withExtendedLifetime(delegate) { app.run() }
  }

  func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

  func applicationDidFinishLaunching(_ notification: Notification) {
    #if DEBUG
      if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
    #endif
    NSApp.activate(ignoringOtherApps: true)
    DispatchQueue.main.async { [weak self] in
      if NSDocumentController.shared.documents.isEmpty { self?.home(nil) }
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if !flag && NSDocumentController.shared.documents.isEmpty { home(nil) }
    return true
  }
  private var starts = [ObjectIdentifier: MarginWindow]()
  var terminating = false
  var activeWindow: MarginWindow? {
    NSApp.keyWindow as? MarginWindow ?? NSApp.mainWindow as? MarginWindow
  }
  func applicationWillTerminate(_ notification: Notification) { terminating = true }
  @objc func home(_ sender: Any?) {
    if let existing = activeWindow?.tabGroup?.windows.first(where: {
      ($0 as? MarginWindow)?.isStart == true
    }) ?? starts.values.first {
      existing.makeKeyAndOrderFront(nil)
    } else {
      newTab(activeWindow)
    }
  }
  @objc func newTab(_ sender: Any?) {
    let parent = sender as? MarginWindow ?? activeWindow
    let win = MarginWindow(
      contentRect: NSRect(x: 0, y: 0, width: 990, height: 610),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    win.configureTabs()
    win.isStart = true
    win.minSize = NSSize(width: 770, height: 440)
    win.title = "Welcome to Margin"
    win.tab.title = "New Tab"
    win.isReleasedWhenClosed = false
    let content = NSHostingView(rootView: Welcome(app: self, host: win))
    content.sizingOptions = []
    win.contentView = content
    win.center()
    starts[ObjectIdentifier(win)] = win
    win.present(in: parent)
  }
  func forget(_ window: MarginWindow) { starts.removeValue(forKey: ObjectIdentifier(window)) }
  private weak var panel: NSOpenPanel?
  @objc func choose(_ sender: Any?) {
    if let panel {
      panel.makeKeyAndOrderFront(nil)
      return
    }
    let anchor = sender as? MarginWindow ?? activeWindow
    let dialog = NSOpenPanel()
    panel = dialog
    dialog.allowedContentTypes = [.pdf]
    dialog.canChooseDirectories = false
    dialog.allowsMultipleSelection = true
    dialog.title = "Open a PDF in Margin"
    let completion: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      self?.panel = nil
      if response == .OK { for url in dialog.urls { Self.open(url, from: anchor) } }
    }
    if let anchor {
      dialog.beginSheetModal(for: anchor, completionHandler: completion)
    } else {
      dialog.begin(completionHandler: completion)
    }
  }
  static func open(_ url: URL, scope: URL? = nil, from host: MarginWindow? = nil) {
    guard url.isFileURL else {
      scope?.stopAccessingSecurityScopedResource()
      return
    }
    let anchor = host ?? (NSApp.delegate as? MarginApp)?.activeWindow
    NSDocumentController.shared.openDocument(withContentsOf: url, display: false) {
      document, _, error in
      if let scope {
        if document != nil { FileAccess.remember(url) }
        if let doc = document as? ReaderDocument, doc.scope == nil {
          doc.scope = scope
        } else {
          scope.stopAccessingSecurityScopedResource()
        }
      }
      if let document {
        let fresh = document.windowControllers.isEmpty
        if fresh { document.makeWindowControllers() }
        if let window = document.windowControllers.first?.window as? MarginWindow {
          if fresh {
            window.present(
              in: anchor?.closed == false ? anchor : (NSApp.delegate as? MarginApp)?.activeWindow)
          } else {
            window.makeKeyAndOrderFront(nil)
          }
          if anchor?.isStart == true && anchor?.closed == false { anchor?.close() }
        } else {
          document.showWindows()
        }
      }
      if let error, (error as NSError).code != NSUserCancelledError { NSApp.presentError(error) }
    }
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    for (index, record) in FileAccess.history.enumerated() {
      let item = menu.addItem(withTitle: record.name, action: #selector(reopen), keyEquivalent: "")
      item.tag = index
      item.target = self
    }
    if menu.items.isEmpty {
      menu.addItem(withTitle: "No Recent PDFs", action: nil, keyEquivalent: "")
    }
    menu.addItem(.separator())
    menu.addItem(withTitle: "Clear Menu", action: #selector(clear), keyEquivalent: "").target = self
  }
  @objc func clear() {
    FileAccess.history = []
    NSDocumentController.shared.clearRecentDocuments(nil)
  }
  @objc func reopen(_ item: NSMenuItem) {
    let files = FileAccess.history
    guard files.indices.contains(item.tag) else { return }
    openRecent(files[item.tag])
  }
  func openRecent(_ record: FileAccess.Record, from host: MarginWindow? = nil) {
    guard let url = record.resolve(),
      url.startAccessingSecurityScopedResource()
    else {
      choose(host)
      return
    }
    Self.open(url, scope: url, from: host)
  }

  private var preferences: NSWindow?
  @objc func settings(_ sender: Any?) {
    if preferences == nil {
      let win = NSWindow(contentViewController: NSHostingController(rootView: MarginPreferences()))
      win.styleMask = [.titled, .closable]
      win.title = "Margin Settings"
      win.isReleasedWhenClosed = false
      win.center()
      preferences = win
    }
    preferences?.makeKeyAndOrderFront(nil)
  }
  func menus() -> NSMenu {
    let bar = NSMenu()
    func group(_ name: String) -> NSMenu {
      let m = NSMenu(title: name)
      let item = NSMenuItem()
      bar.addItem(item)
      item.submenu = m
      return m
    }
    func add(
      _ menu: NSMenu, _ title: String, _ action: String, _ key: String = "",
      _ mods: NSEvent.ModifierFlags = .command
    ) {
      let item = menu.addItem(
        withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
      item.keyEquivalentModifierMask = mods
    }
    let app = group("Margin")
    add(app, "About Margin", "orderFrontStandardAboutPanel:")
    app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target =
      self
    app.addItem(.separator())
    add(app, "Hide Margin", "hide:", "h")
    add(app, "Hide Others", "hideOtherApplications:", "h", [.command, .option])
    add(app, "Show All", "unhideAllApplications:")
    app.addItem(.separator())
    add(app, "Quit Margin", "terminate:", "q")
    let file = group("File")
    file.addItem(withTitle: "New Tab", action: #selector(newTab), keyEquivalent: "t").target = self
    file.addItem(withTitle: "Open…", action: #selector(choose), keyEquivalent: "o").target = self
    file.addItem(withTitle: "Welcome to Margin", action: #selector(home), keyEquivalent: "1")
      .target = self
    recent.delegate = self
    file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recent
    file.addItem(.separator())
    add(file, "Close", "performClose:", "w")
    add(file, "Save", "saveDocument:", "s")
    add(file, "Save As…", "saveDocumentAs:", "s", [.command, .shift])
    add(file, "Duplicate", "duplicateDocument:")
    add(file, "Browse All Versions…", "browseDocumentVersions:")
    let edit = group("Edit")
    add(edit, "Undo", "undo:", "z")
    add(edit, "Redo", "redo:", "z", [.shift, .command])
    edit.addItem(.separator())
    add(edit, "Cut", "cut:", "x")
    add(edit, "Copy", "copy:", "c")
    add(edit, "Paste", "paste:", "v")
    add(edit, "Select All", "selectAll:", "a")
    edit.addItem(.separator())
    add(edit, "Find…", "marginFind:", "f")
    add(edit, "Find Next", "marginNext:", "g")
    add(edit, "Find Previous", "marginPrevious:", "g", [.shift, .command])
    let view = group("View")
    add(view, "Toggle Sidebar", "marginSidebar:", "s", [.command, .control])
    add(view, "Toggle Comments", "marginComments:", "c", [.command, .option])
    add(view, "Zoom In", "marginIn:", "=")
    add(view, "Zoom Out", "marginOut:", "-")
    add(view, "Fit Page", "marginFit:", "0")
    add(view, "Enter Full Screen", "toggleFullScreen:", "f", [.control, .command])
    let window = group("Window")
    add(window, "Move Tab to New Window", "moveTabToNewWindow:")
    add(window, "Minimize", "performMiniaturize:", "m")
    add(window, "Zoom", "performZoom:")
    add(window, "Bring All to Front", "arrangeInFront:")
    NSApp.windowsMenu = window
    return bar
  }
}

final class MarginWindow: NSWindow {
  var isStart = false
  private(set) var closed = false
  func configureTabs() {
    tabbingIdentifier = "local.margin.tabs"
    tabbingMode = .preferred
  }
  override func newWindowForTab(_ sender: Any?) {
    (NSApp.delegate as? MarginApp)?.newTab(self)
  }
  override func becomeKey() {
    super.becomeKey()
    DispatchQueue.main.async { [weak self] in
      guard let self, isKeyWindow, !closed, tabGroup?.isTabBarVisible != true else { return }
      toggleTabBar(nil)
    }
  }
  func present(in parent: MarginWindow?) {
    if let parent, !parent.closed, parent !== self { parent.addTabbedWindow(self, ordered: .above) }
    makeKeyAndOrderFront(nil)
  }
  override func close() {
    closed = true
    if isStart { (NSApp.delegate as? MarginApp)?.forget(self) }
    super.close()
  }
}
