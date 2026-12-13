import PDFKit
import SwiftUI

enum Layout: String, CaseIterable {
  case single = "Single Page"
  case continuous = "Continuous"
  case spread = "Two-Up"
  var mode: PDFDisplayMode {
    switch self {
    case .single: .singlePage
    case .continuous: .singlePageContinuous
    case .spread: .twoUp
    }
  }
}
struct OutlineItem: Identifiable {
  let id: Int
  let title: String
  let depth: Int
  let target: PDFDestination
}
@MainActor @Observable final class ReaderSession: NSObject, @preconcurrency PDFDocumentDelegate {
  let pdf: PDFDocument
  @ObservationIgnored weak var canvas: ReaderView?
  var locked: Bool
  var count: Int
  var page = 1
  var zoom = 100
  var sidebar = true
  var panel = 0
  var layout = Layout.continuous
  var pan = false
  var moveMode = false
  var space = false
  var pins = Set<Int>()
  var outline = [OutlineItem]()
  @ObservationIgnored weak var owner: ReaderDocument?
  @ObservationIgnored let localUndo = UndoManager()
  @ObservationIgnored var groups = [String: [MarkPiece]]()
  @ObservationIgnored var changedPages = Set<Int>()
  var signedInput = false
  @ObservationIgnored var reviewTask: Task<Void, Never>?
  var showComments = false { didSet { indexComments() } }
  var indexing = false
  var comments = [CommentEntry]()
  var reviewFilter = ReviewFilter()
  enum PausedMode {
    case annotation(MarkTool)
    case move, pan
  }
  var pausedMode: PausedMode?
  var tool: MarkTool?
  var inspector = false
  var styles =
    (try? JSONDecoder().decode(
      [String: MarkStyle].self, from: UserDefaults.standard.data(forKey: "toolStyles") ?? Data()))
    ?? [:]
  var previewStyle: MarkStyle?
  var selected: PDFAnnotation?
  var searchVisible = false
  var focusRequest = 0
  var query = ""
  var matchIndex = 0
  var total = 0
  var searching = false
  @ObservationIgnored private var key = ""
  @ObservationIgnored private var hits = [PDFSelection]()
  @ObservationIgnored private var pending: Task<Void, Never>?
  @ObservationIgnored private var accepting = false
  @ObservationIgnored private var outlineTask: Task<Void, Never>?
  init(_ pdf: PDFDocument) {
    self.pdf = pdf
    locked = pdf.isLocked
    count = pdf.isLocked ? 0 : pdf.pageCount
    super.init()
    pdf.delegate = self
  }
  func pauseTool() -> Bool {
    if pausedMode != nil { return true }
    let previous: PausedMode
    if let tool {
      previous = .annotation(tool)
    } else if moveMode {
      previous = .move
    } else if pan {
      previous = .pan
    } else {
      return false
    }
    selectMode()
    pausedMode = previous
    canvas?.clearSelection()
    return true
  }
  func resumeTool() -> Bool {
    guard let previous = pausedMode else { return false }
    pausedMode = nil
    canvas?.clearSelection()
    switch previous {
    case .annotation(let kind): chooseTool(kind)
    case .move: enableMove()
    case .pan: pan = true
    }
    return true
  }
  var canRotate: Bool { canMark && pdf.allowsDocumentAssembly }
  func rotateCurrentPage(clockwise: Bool) {
    guard canRotate, let current = canvas?.currentPage ?? pdf.page(at: page - 1) else { return }
    canvas?.drawing?.draft?.done()
    setRotation((current.rotation + (clockwise ? 90 : 270)) % 360, on: current)
  }
  private func setRotation(_ angle: Int, on target: PDFPage) {
    let old = target.rotation
    let undo = owner?.undoManager ?? localUndo
    undo.registerUndo(withTarget: self) { session in
      MainActor.assumeIsolated { session.setRotation(old, on: target) }
    }
    undo.setActionName("Rotate Page")
    target.rotation = angle
    changedPages.insert(pdf.index(for: target))
    canvas?.layoutDocumentView()
    canvas?.go(to: target)
    canvas?.drawing?.refresh()
    updatePosition()
  }
  func unlock(_ password: String) -> Bool {
    guard pdf.unlock(withPassword: password), !pdf.isLocked, pdf.pageCount > 0 else { return false }
    count = pdf.pageCount
    locked = false
    return true
  }
  func loadBookmarks(for url: URL?) {
    key = FileAccess.pageKey(url)
    pins = Set(UserDefaults.standard.array(forKey: key) as? [Int] ?? [])
  }
  func removePin(_ p: Int) {
    pins.remove(p)
    UserDefaults.standard.set(pins.sorted(), forKey: key)
  }
  func togglePin() {
    guard !locked else { return }
    if !pins.insert(page).inserted { pins.remove(page) }
    UserDefaults.standard.set(pins.sorted(), forKey: key)
  }
  func indexOutline() {
    guard outlineTask == nil, let root = pdf.outlineRoot else { return }
    outlineTask = Task { [weak self] in
      var stack: [(PDFOutline, Int, Int)] = [(root, 0, 0)]
      var items: [OutlineItem] = []
      var seen = Set<ObjectIdentifier>()
      var visits = 0
      while let (parent, index, depth) = stack.popLast(), !Task.isCancelled {
        guard index < parent.numberOfChildren else { continue }
        stack.append((parent, index + 1, depth))
        visits += 1
        if visits % 64 == 0 {
          self?.outline = items
          await Task.yield()
        }
        guard let node = parent.child(at: index), seen.insert(ObjectIdentifier(node)).inserted
        else { continue }
        if let target = node.destination ?? (node.action as? PDFActionGoTo)?.destination,
          target.page?.document === self?.pdf
        {
          items.append(
            OutlineItem(
              id: items.count, title: node.label ?? "Section", depth: depth, target: target))
        }
        if depth < 64 { stack.append((node, 0, depth + 1)) }
      }
      self?.outline = items
    }
  }
  func stop() {
    accepting = false
    pending?.cancel()
    outlineTask?.cancel()
    reviewTask?.cancel()
    comments.removeAll()
    groups.removeAll()
    localUndo.removeAllActions()
    pdf.delegate = nil
    pdf.cancelFindString()
    hits.removeAll()
    canvas?.document = nil
  }
  func updatePosition() {
    guard let v = canvas, v.document === pdf else { return }
    if let p = v.currentPage {
      let i = pdf.index(for: p)
      if i < count, i + 1 != page {
        page = i + 1
        selected = nil
      }
    }
    let z = Int((v.scaleFactor * 100).rounded())
    if z != zoom { zoom = z }
  }
  func go(_ number: Int) {
    guard number >= 1, number <= count, let p = pdf.page(at: number - 1) else { return }
    canvas?.go(to: p)
    updatePosition()
  }
  func changeLayout(_ choice: Layout) {
    guard let v = canvas else { return }
    let anchor = v.currentPage
    layout = choice
    v.displayMode = choice.mode
    if let anchor { v.go(to: anchor) }
    updatePosition()
  }
  func setZoom(_ value: CGFloat) {
    guard let v = canvas, value.isFinite else { return }
    v.autoScales = false
    v.scaleFactor = min(max(value, 0.1), 10)
    updatePosition()
  }
  func scale(by factor: CGFloat) { if let canvas { setZoom(canvas.scaleFactor * factor) } }
  var atFitWidth: Bool {
    _ = zoom
    guard let canvas, let target = fitScale(width: true) else { return false }
    return abs(canvas.scaleFactor - target) < 0.006
  }
  private func fitScale(width: Bool) -> CGFloat? {
    guard let v = canvas, let p = v.currentPage else { return nil }
    var size = p.bounds(for: v.displayBox).size
    if abs(p.rotation) % 180 == 90 { size = CGSize(width: size.height, height: size.width) }
    guard size.width > 0, size.height > 0 else { return nil }
    let w = (v.bounds.width - 28) / (size.width * (layout == .spread ? 2 : 1))
    return min(10, max(0.1, width ? w : min(w, (v.bounds.height - 26) / size.height)))
  }
  func fit(width: Bool = false) {
    guard let v = canvas, let p = v.currentPage, let target = fitScale(width: width) else { return }
    setZoom(target)
    v.go(to: p)
    updatePosition()
  }

  func toggleSidebar() {
    if inspector && activeTool != nil {
      inspector = false
      sidebar = true
    } else {
      sidebar.toggle()
    }
  }
  func find() {
    guard !locked else { return }
    searchVisible = true
    focusRequest += 1
  }
  func closeSearch() {
    searchVisible = false
    query = ""
    refreshSearch()
    canvas?.window?.makeFirstResponder(canvas)
  }
  func refreshSearch() {
    pending?.cancel()
    accepting = false
    if pdf.isFinding { pdf.cancelFindString() }
    hits.removeAll()
    total = 0
    matchIndex = 0
    canvas?.highlightedSelections = nil
    canvas?.clearSelection()
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    searching = !term.isEmpty
    guard searching else { return }
    pending = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(200))
      while self?.pdf.isFinding == true && !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(25))
      }
      guard !Task.isCancelled, let self else { return }
      accepting = true
      pdf.beginFindString(term, withOptions: .caseInsensitive)
    }
  }
  func didMatchString(_ instance: PDFSelection) {
    guard accepting else { return }
    instance.color = NSColor.systemYellow.withAlphaComponent(0.5)
    hits.append(instance)
    if hits.count == 1 || hits.count % 50 == 0 {
      total = hits.count
      if total == 1 { stepMatch(0) }
    }
  }
  func documentDidEndDocumentFind(_ notification: Notification) {
    guard accepting else { return }
    total = hits.count
    searching = false
    accepting = false
    if hits.count <= 1000 { canvas?.highlightedSelections = hits }
  }
  func stepMatch(_ delta: Int) {
    guard !hits.isEmpty else {
      find()
      return
    }
    matchIndex = (matchIndex + delta + hits.count) % hits.count
    let hit = hits[matchIndex]
    canvas?.go(to: hit)
    canvas?.setCurrentSelection(hit, animate: false)
    updatePosition()
  }
}
