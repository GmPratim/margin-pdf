import PDFKit
import SwiftUI

private typealias ViewState<T> = SwiftUI.State<T>

struct Workspace: View {
  @Bindable var state: ReaderSession
  @ViewState private var width: CGFloat = 196
  @ViewState private var dragStart: CGFloat?
  var body: some View {
    Group {
      if state.locked {
        LockView(state: state)
      } else {
        VStack(spacing: 0) {
          NavigationBar(state: state)
            .padding(.horizontal, 14).frame(height: 46)
            .background(.bar)
          Divider()
          MarkupBar(state: state)
          Divider()
          if state.searchVisible {
            searchBar
            Divider()
          }
          GeometryReader { g in
            HStack(spacing: 0) {
              if state.inspector, let kind = state.activeTool {
                StyleInspector(state: state, kind: kind)
                Divider()
              } else if state.sidebar {
                NavigationSidebar(state: state)
                  .frame(width: min(width, g.size.width * 0.36))
                Divider().overlay {
                  Color.clear.frame(width: 7).contentShape(Rectangle())
                    .onHover { inside in
                      if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }.gesture(
                      DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { move in
                        if dragStart == nil { dragStart = width }
                        width = min(350, max(170, (dragStart ?? width) + move.translation.width))
                      }.onEnded { _ in dragStart = nil })
                }.zIndex(2)
              }
              PDFCanvas(state: state).frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                  if let selected = state.selected, !state.editable || !state.inspector {
                    HStack(spacing: 8) {
                      Text(selected.type ?? "Annotation").fontWeight(.medium)
                      if let text = selected.contents, !text.isEmpty {
                        Divider().frame(height: 14)
                        Text(text).lineLimit(2)
                      }
                      Button(action: { state.selected = nil }) {
                        Image(systemName: "xmark.circle.fill")
                      }
                      .buttonStyle(.plain).accessibilityLabel("Dismiss")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(18)
                  }
                }
              if state.showComments {
                Divider()
                CommentPanel(state: state).frame(width: min(302, max(226, g.size.width * 0.27)))
              }
            }
          }
        }
        .onChange(of: state.query) { _, _ in state.refreshSearch() }
      }
    }
    .frame(minWidth: 760, minHeight: 390)
    .tint(.indigo)
    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
      for provider in providers {
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
          guard let url, url.isFileURL, url.pathExtension.lowercased() == "pdf" else { return }
          DispatchQueue.main.async { MarginApp.open(url) }
        }
      }
      return true
    }
  }

  private var searchBar: some View {
    HStack(spacing: 10) {
      Spacer()
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      FindField(state: state).frame(width: 225, height: 23)
      if state.searching { ProgressView().controlSize(.small) }
      if !state.query.isEmpty {
        Text(
          state.total == 0
            ? (state.searching ? "" : "No matches") : "\(state.matchIndex+1) of \(state.total)"
        )
        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
      }
      HStack(spacing: 4) {
        IconButton("chevron.up", "Previous Match") { state.stepMatch(-1) }
        IconButton("chevron.down", "Next Match") { state.stepMatch(1) }
      }.disabled(state.total == 0)
      Button("Done") { state.closeSearch() }.controlSize(.small)
    }.padding(.horizontal, 16).frame(height: 39).background(.bar)
  }
}

struct IconButton: View {
  let icon: String, title: String, active: Bool, bodyAction: () -> Void
  @ViewState private var hover = false
  init(_ icon: String, _ title: String, active: Bool = false, action: @escaping () -> Void) {
    self.icon = icon
    self.title = title
    self.active = active
    self.bodyAction = action
  }
  var body: some View {
    Button(action: bodyAction) {
      Image(systemName: icon).font(.system(size: 15, weight: .medium))
        .foregroundStyle(active ? Color.indigo : Color.primary)
        .frame(width: 30, height: 28)
        .background(
          active ? Color.indigo.opacity(0.14) : Color.primary.opacity(hover ? 0.07 : 0),
          in: RoundedRectangle(cornerRadius: 7)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hover = $0 }.help(title).accessibilityLabel(title)
      .accessibilityAddTraits(active ? .isSelected : [])
  }
}

struct NavigationBar: View {
  @Bindable var state: ReaderSession
  @ViewState private var number = ""
  @ViewState private var percent = ""
  @FocusState private var field: Int?
  var body: some View {
    HStack(spacing: 5) {
      IconButton(
        "sidebar.left", "Toggle Sidebar",
        active: state.sidebar && !(state.inspector && state.activeTool != nil)
      ) { state.toggleSidebar() }
      Menu {
        ForEach(Layout.allCases, id: \.self) { item in
          Button {
            state.changeLayout(item)
          } label: {
            if item == state.layout {
              Label(item.rawValue, systemImage: "checkmark")
            } else {
              Text(item.rawValue)
            }
          }
        }
      } label: {
        Image(
          systemName: state.layout == .spread
            ? "rectangle.split.2x1" : (state.layout == .single ? "doc" : "rectangle.stack")
        )
        .font(.system(size: 15))
      }.menuStyle(.borderlessButton).frame(width: 39).help("Page Layout").accessibilityLabel(
        "Page Layout")
      rule
      IconButton("minus", "Zoom Out") { state.scale(by: 1 / 1.2) }
        .overlay { ZoomCursorArea(inward: false).allowsHitTesting(false) }
      HStack(spacing: 1) {
        TextField("Zoom", text: $percent).textFieldStyle(.plain).focused($field, equals: 2)
          .multilineTextAlignment(.trailing).frame(width: 50)
          .onSubmit {
            if let z = Double(percent.filter { $0.isNumber || $0 == "." }), z > 0 {
              state.setZoom(z / 100)
            }
            finish()
          }
          .onExitCommand { finish() }
        Menu {
          Button("Fit Page") { state.fit() }
          Button("Fit Width") { state.fit(width: true) }
          Divider()
          ForEach([25, 50, 75, 100, 125, 150, 200, 300, 400], id: \.self) { z in
            Button("\(z)%") { state.setZoom(CGFloat(z) / 100) }
          }
        } label: {
          Image(systemName: "chevron.down").font(.caption)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20)
        .accessibilityLabel("Zoom Presets")
      }.frame(height: 26).background(
        Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
      IconButton("plus", "Zoom In") { state.scale(by: 1.2) }
        .overlay { ZoomCursorArea(inward: true).allowsHitTesting(false) }
      IconButton(
        state.atFitWidth ? "arrow.down.right.and.arrow.up.left" : "arrow.left.and.right",
        state.atFitWidth ? "Fit Page" : "Fit Width"
      ) {
        state.fit(width: !state.atFitWidth)
      }
      Spacer()
      Menu {
        Button("Rotate Page Right") { state.rotateCurrentPage(clockwise: true) }
        Button("Rotate Page Left") { state.rotateCurrentPage(clockwise: false) }
      } label: {
        Image(systemName: "rotate.right").font(.system(size: 15))
      }
      .menuStyle(.borderlessButton).frame(width: 36).accessibilityLabel("Rotate Page").help(
        "Rotate Page"
      ).disabled(!state.canRotate)
      IconButton("chevron.left", "Previous Page") { state.canvas?.goToPreviousPage(nil) }.disabled(
        state.page <= 1)
      TextField("Page", text: $number).textFieldStyle(.roundedBorder).frame(width: 49)
        .multilineTextAlignment(.center).focused($field, equals: 1)
        .onSubmit {
          if let n = Int(number) { state.go(n) }
          finish()
        }.onExitCommand { finish() }
      Text("of \(state.count)").foregroundStyle(.secondary).fixedSize()
      IconButton("chevron.right", "Next Page") { state.canvas?.goToNextPage(nil) }.disabled(
        state.page >= state.count)
      Spacer()
      IconButton("hand.raised", "Pan  (Space)", active: state.pan || state.space) {
        state.selectMode()
        state.pan = true
        finish()
      }
      IconButton(
        "text.cursor", "Select Text  (V)",
        active: !state.moveMode && !state.pan && !state.space && state.tool == nil
      ) {
        state.selectMode()
        finish()
      }
      IconButton(
        "arrow.up.and.down.and.arrow.left.and.right", "Move Annotations  (A)",
        active: state.moveMode
      ) {
        if state.moveMode { state.selectMode() } else { state.enableMove() }
        finish()
      }.disabled(!state.canMark)
      rule
      IconButton("magnifyingglass", "Find  (⌘F)", active: state.searchVisible) {
        if state.searchVisible { state.closeSearch() } else { state.find() }
      }
      let pinned = state.pins.contains(state.page)
      IconButton(
        pinned ? "bookmark.fill" : "bookmark", pinned ? "Remove Bookmark" : "Bookmark Page",
        active: pinned
      ) { state.togglePin() }
    }.monospacedDigit()
      .onAppear { sync() }
      .onChange(of: state.page) { _, _ in if field != 1 { number = String(state.page) } }
      .onChange(of: state.zoom) { _, _ in if field != 2 { percent = "\(state.zoom)%" } }
      .onChange(of: field) { _, value in if value == nil { sync() } }
  }
  private var rule: some View { Divider().frame(height: 18).padding(.horizontal, 5) }
  private func sync() {
    number = String(state.page)
    percent = "\(state.zoom)%"
  }
  private func finish() {
    field = nil
    sync()
    state.canvas?.window?.makeFirstResponder(state.canvas)
  }
}

struct NavigationSidebar: View {
  @Bindable var state: ReaderSession
  var body: some View {
    VStack(spacing: 0) {
      Picker("Navigation", selection: $state.panel) {
        Text("Pages").tag(0)
        Text("Bookmarks").tag(1)
      }.labelsHidden().pickerStyle(.segmented).padding(10)
      if state.panel == 0 {
        Thumbnails(state: state)
      } else {
        List {
          Section("Saved Pages") {
            if state.pins.isEmpty {
              Text("Click the bookmark icon to save a page here.").foregroundStyle(.secondary).font(
                .callout)
            }
            ForEach(state.pins.sorted().filter { $0 <= state.count }, id: \.self) { p in
              HStack {
                Button {
                  state.go(p)
                } label: {
                  Label("Page \(p)", systemImage: "bookmark.fill")
                }
                Spacer()
                Button {
                  state.removePin(p)
                } label: {
                  Image(systemName: "xmark").font(.caption)
                }.accessibilityLabel("Remove Bookmark")
              }.buttonStyle(.plain)
            }
          }
          if !state.outline.isEmpty {
            Section("Document Outline") {
              ForEach(state.outline) { item in
                Button(item.title) { state.canvas?.go(to: item.target) }
                  .buttonStyle(.plain).lineLimit(2).padding(
                    .leading, CGFloat(min(item.depth, 5)) * 8)
              }
            }
          }
        }.listStyle(.sidebar).onAppear { state.indexOutline() }
      }
    }.background(.bar)
  }
}

struct LockView: View {
  let state: ReaderSession
  @ViewState private var password = ""
  @ViewState private var failed = false
  @FocusState private var focus: Bool
  var body: some View {
    VStack(spacing: 14) {
      Image(systemName: "lock.doc").font(.system(size: 42)).foregroundStyle(.secondary)
      Text("This PDF is locked").font(.title2.bold())
      SecureField("PDF password", text: $password).focused($focus).onSubmit { submit() }.frame(
        width: 260)
      if failed { Text("Couldn’t unlock this PDF. Check the password.").foregroundStyle(.red) }
      Button("Unlock") { submit() }.keyboardShortcut(.defaultAction).disabled(password.isEmpty)
    }.onAppear { focus = true }.onDisappear { password = "" }
  }
  func submit() {
    failed = !state.unlock(password)
    password = ""
    focus = true
  }
}

// Route focus to this exact field once AppKit has installed the search bar.
// The document toolbar also contains editable page and zoom controls.
private struct FindField: NSViewRepresentable {
  let state: ReaderSession
  func makeCoordinator() -> Handler { Handler(state) }
  func makeNSView(context: Context) -> NSTextField {
    let field = NSTextField()
    field.placeholderString = "Find in document"
    field.setAccessibilityLabel("Find in document")
    field.isBordered = false
    field.drawsBackground = false
    field.usesSingleLineMode = true
    field.lineBreakMode = .byClipping
    field.delegate = context.coordinator
    return field
  }
  func updateNSView(_ field: NSTextField, context: Context) {
    if field.stringValue != state.query && field.currentEditor() == nil {
      field.stringValue = state.query
    }
    let request = state.focusRequest
    guard context.coordinator.lastRequest != request else { return }
    context.coordinator.lastRequest = request
    DispatchQueue.main.async { [weak field, weak state] in
      guard let field, let state, state.searchVisible, request == state.focusRequest else { return }
      field.window?.makeFirstResponder(field)
      field.selectText(nil)
    }
  }
  @MainActor final class Handler: NSObject, NSTextFieldDelegate {
    let state: ReaderSession
    var lastRequest: Int?
    init(_ state: ReaderSession) { self.state = state }
    func controlTextDidChange(_ n: Notification) {
      if let field = n.object as? NSTextField { state.query = field.stringValue }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy cmd: Selector) -> Bool {
      switch cmd {
      case #selector(NSResponder.cancelOperation(_:)): state.closeSearch()
      case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
        state.stepMatch(NSEvent.modifierFlags.contains(.shift) ? -1 : 1)
      default: return false
      }
      return true
    }
  }
}

private struct ZoomCursorArea: NSViewRepresentable {
  let inward: Bool
  final class Area: NSView {
    var cursor = NSCursor.arrow
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func resetCursorRects() {
      super.resetCursorRects()
      addCursorRect(bounds, cursor: cursor)
    }
  }
  func makeNSView(context: Context) -> Area {
    let area = Area()
    area.cursor = CanvasCursor.zoom(inward: inward)
    return area
  }
  func updateNSView(_ area: Area, context: Context) {
    area.window?.invalidateCursorRects(for: area)
  }
}
