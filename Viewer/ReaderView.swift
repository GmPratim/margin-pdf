import PDFKit
import SwiftUI

final class ReaderView: PDFView {
  var middlePanning = false
  weak var drawing: DrawingInteraction?
  weak var session: ReaderSession?
  var magnifyingCursor: NSCursor?
  private func handleCursor(at location: CGPoint) -> NSCursor? {
    guard let session, session.moveMode || session.tool == .insert,
      let mark = session.selected, let s = Sketch.load(mark), let page = mark.page
    else { return nil }
    let active = drawing?.original === mark
    guard
      let handle = active
        ? drawing?.handle : s.handle(at: convert(location, to: page), scale: scaleFactor)
    else { return nil }
    let corner: CGPoint
    switch handle {
    case .textCorner(let index): corner = s.textCorners[index]
    case .resize: corner = s.frame.corner
    case .move: return active ? .closedHand : .openHand
    default: return .crosshair
    }
    let point = convert(corner, from: page)
    let center = convert(s.frame.centerPoint, from: page)
    let descending = (point.x < center.x) == (isFlipped ? point.y < center.y : point.y > center.y)
    return CanvasCursor.diagonal(descending: descending)
  }
  func updatePointer() {
    guard let window, window.isKeyWindow, let session,
      visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    else { return }
    let location = convert(window.mouseLocationOutsideOfEventStream, from: nil)
    if let bar = drawing?.textBar, !bar.isHidden, bar.frame.contains(location) {
      NSCursor.arrow.set()
      return
    }
    if let draft = drawing?.draft, draft.frame.contains(location) { return }
    if middlePanning {
      NSCursor.closedHand.set()
    } else if let magnifyingCursor {
      magnifyingCursor.set()
    } else if !session.space, let cursor = handleCursor(at: location) {
      cursor.set()
    } else if session.pausedMode != nil && !session.space {
      NSCursor.arrow.set()
    } else if session.pan || session.space {
      NSCursor.openHand.set()
    } else if session.tool == .eraser {
      CanvasCursor.rubber.set()
    } else if session.moveMode {
      NSCursor.openHand.set()
    } else if session.tool?.drawing == true {
      NSCursor.crosshair.set()
    } else {
      NSCursor.iBeam.set()
    }
  }
  override func cursorUpdate(with event: NSEvent) {
    if magnifyingCursor != nil || session?.tool == .insert || middlePanning
      || session?.pausedMode != nil || session?.tool == .eraser
      || session?.moveMode == true
    {
      updatePointer()
    } else {
      super.cursorUpdate(with: event)
    }
  }
  override func perform(_ action: PDFAction) {
    if let link = action as? PDFActionGoTo, link.destination.page?.document === document {
      go(to: link.destination)
    }
  }
  override func menu(for event: NSEvent) -> NSMenu? {
    guard currentSelection != nil, document?.allowsCopying == true else { return nil }
    let menu = NSMenu()
    menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "c").target = self
    return menu
  }
  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    sender.draggingPasteboard.canReadObject(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
  }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard
      let urls = sender.draggingPasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    else { return false }
    let files = urls.filter { $0.pathExtension.lowercased() == "pdf" }
    for file in files { MarginApp.open(file) }
    return !files.isEmpty
  }
}

struct PDFCanvas: NSViewRepresentable {
  let state: ReaderSession
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> ReaderView {
    let view = ReaderView()
    state.canvas = view
    view.session = state
    view.backgroundColor = .underPageBackgroundColor
    view.displayBox = .cropBox
    view.displayMode = state.layout.mode
    view.displaysPageBreaks = true
    view.pageBreakMargins = NSEdgeInsets(top: 7, left: 8, bottom: 7, right: 8)
    view.document = state.pdf
    view.autoScales = true
    view.registerForDraggedTypes([.fileURL])
    context.coordinator.install(view)
    DispatchQueue.main.async { [weak view] in
      view?.session?.updatePosition()
      view?.window?.makeFirstResponder(view)
    }
    return view
  }
  func updateNSView(_ nsView: ReaderView, context: Context) {
    _ = state.selected
    _ = state.tool
    _ = state.layout
    _ = state.moveMode
    _ = state.pausedMode
    _ = state.pan
    nsView.updatePointer()
    context.coordinator.drawing.refresh()
  }
  static func dismantleNSView(_ nsView: ReaderView, coordinator: Coordinator) {
    coordinator.remove()
    nsView.session = nil
    nsView.document = nil
  }
  @MainActor final class Coordinator: NSObject, @preconcurrency PDFViewDelegate {
    weak var view: ReaderView?
    let drawing = DrawingInteraction()
    var monitor: Any?
    var lastPoint: NSPoint?
    var captured = false
    var rightCaptured = false
    var start: TextDrag?
    var moving: MarkDrag?
    func install(_ v: ReaderView) {
      view = v
      v.delegate = self
      drawing.install(v)
      for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged] {
        NotificationCenter.default.addObserver(
          self, selector: #selector(changed), name: name, object: v)
      }
      NotificationCenter.default.addObserver(
        self, selector: #selector(resigned(_:)), name: NSWindow.didResignKeyNotification,
        object: nil)
      monitor = NSEvent.addLocalMonitorForEvents(matching: [
        .otherMouseDown, .otherMouseDragged, .otherMouseUp, .rightMouseDown, .rightMouseUp,
        .magnify, .keyDown, .keyUp, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved,
        .pressure,
      ]) { [weak self] event in
        self?.route(event) == true ? nil : event
      }
    }
    func remove() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
      NotificationCenter.default.removeObserver(self)
      drawing.overlay.updateVisibleText([])
      drawing.cancel()
      drawing.draft?.discard()
      view?.delegate = nil
    }
    @objc func changed() {
      DispatchQueue.main.async { [weak self] in
        self?.view?.session?.updatePosition()
        self?.drawing.refresh()
        self?.view?.updatePointer()
      }
    }
    @objc func resigned(_ n: Notification) {
      guard (n.object as? NSWindow) === view?.window else { return }
      start = nil
      moving = nil
      drawing.cancel()
      view?.magnifyingCursor = nil
      view?.middlePanning = false
      rightCaptured = false
      view?.session?.space = false
      lastPoint = nil
      captured = false
    }
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
    private func pan(to p: NSPoint, in view: ReaderView) {
      if let lastPoint, let clip = view.documentView?.enclosingScrollView?.contentView {
        var o = clip.bounds.origin
        o.x -= p.x - lastPoint.x
        o.y += (p.y - lastPoint.y) * (clip.isFlipped ? 1 : -1)
        clip.scroll(
          to: clip.constrainBoundsRect(NSRect(origin: o, size: clip.bounds.size)).origin)
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
        self.lastPoint = p
        return
      }
    }
    func route(_ e: NSEvent) -> Bool {
      guard let view, let state = view.session, let window = view.window, e.window === window else {
        return false
      }
      let p = e.locationInWindow
      if e.type == .magnify {
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
          view.magnifyingCursor = nil
        } else if e.magnification != 0, view.visibleRect.contains(view.convert(p, from: nil)) {
          view.magnifyingCursor = CanvasCursor.zoom(inward: e.magnification > 0)
        }
        view.updatePointer()
        return false
      }
      if e.type == .rightMouseUp && rightCaptured {
        rightCaptured = false
        return true
      }
      if !drawing.textBar.isHidden,
        drawing.textBar.bounds.contains(drawing.textBar.convert(p, from: nil)), !view.middlePanning,
        drawing.page == nil, !captured, [.leftMouseDown, .leftMouseUp].contains(e.type)
      {
        return false
      }
      if view.middlePanning {
        switch e.type {
        case .otherMouseDragged where e.buttonNumber == 2:
          pan(to: p, in: view)
          return true
        case .otherMouseUp where e.buttonNumber == 2:
          view.middlePanning = false
          lastPoint = nil
          NSCursor.arrow.set()
          view.updatePointer()
          return true
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown: return true
        default: break
        }
      }
      if e.type == .pressure {
        if drawing.kind == .pen {
          drawing.touchPressure = e.stage > 0 ? CGFloat(e.pressure) : nil
          return true
        }
        return false
      }
      if let draft = drawing.draft {
        if e.type == .keyDown {
          if e.keyCode == 53 {
            draft.discard()
            return true
          }
          // Finish the pending edit before closing the document or quitting.
          if e.modifierFlags.contains(.command), [13, 12].contains(e.keyCode) {
            draft.done()
            return window.attachedSheet != nil
          }
          if e.modifierFlags.contains(.command), [36, 76, 1].contains(e.keyCode) {
            draft.done()
            if e.keyCode == 1 {
              if e.modifierFlags.contains(.shift) {
                state.owner?.saveAs(nil)
              } else {
                state.owner?.save(nil)
              }
            }
            return true
          }
        }
        if e.type == .leftMouseDown,
          !draft.bounds.contains(draft.convert(e.locationInWindow, from: nil))
        {
          draft.done()
          return true
        }
        return false
      }
      if e.type == .keyUp, e.keyCode == 49, state.space {
        state.space = false
        NSCursor.arrow.set()
        return true
      }
      if e.type == .keyDown {
        guard !(window.firstResponder is NSTextView),
          e.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        switch e.keyCode {
        case 49:
          state.space = true
          NSCursor.openHand.set()
          return true
        case 53:
          captured = false
          if state.searchVisible { state.closeSearch() }
          start = nil
          moving = nil
          drawing.cancel()
          state.selectMode()
          view.clearSelection()
          return true
        default:
          if [51, 117].contains(e.keyCode), state.editable {
            state.deleteMark()
            return true
          }
          if let kind = MarkTool.allCases.first(where: {
            $0.key == e.charactersIgnoringModifiers?.lowercased()
          }) {
            state.chooseTool(kind)
            return true
          }
          if e.charactersIgnoringModifiers?.lowercased() == "a" {
            state.enableMove()
            return true
          }
          if e.charactersIgnoringModifiers?.lowercased() == "v" {
            state.selectMode()
            return true
          }
          return false
        }
      }
      if e.type == .leftMouseUp || e.type == .leftMouseDragged {
        if drawing.drag(e) {
          view.updatePointer()
          return true
        }
      }
      if let moving, e.type == .leftMouseUp || e.type == .leftMouseDragged {
        let point = view.convert(view.convert(p, from: nil), to: moving.page)
        if e.type == .leftMouseUp {
          self.moving = nil
          captured = false
          drawing.overlay.clear()
          moving.commit(point, state: state)
          view.updatePointer()
        } else {
          NSCursor.closedHand.set()
          drawing.overlay.page = moving.page
          drawing.overlay.guides = moving.translated(point)
          drawing.overlay.needsDisplay = true
        }
        return true
      }
      if let drag = start, e.type == .leftMouseUp || e.type == .leftMouseDragged {
        let local = view.convert(p, from: nil)
        if e.type == .leftMouseDragged && !view.visibleRect.contains(local) {
          view.documentView?.autoscroll(with: e)
        }
        if let end = view.page(for: local, nearest: true) {
          let point = view.convert(local, to: end)
          let click = end === drag.page && drag.anchor.distance(point) * view.scaleFactor < 2
          let selection = click ? nil : drag.selection(to: end, at: point)
          view.setCurrentSelection(selection, animate: false)
          let manual = end === drag.page && !click ? drag.manualMark(at: point) : nil
          if e.type == .leftMouseUp {
            if let tool = drag.tool {
              if let selection {
                state.markSelection(selection, using: tool, fallback: manual.map { (end, $0) })
              } else if let manual, !manual.isEmpty {
                state.propose(tool, lines: [(end, manual)])
              }
            } else if click,
              let link = end.annotations.first(where: {
                $0.bounds.contains(point) && $0.type == "Link"
              })
            {
              if let go = link.action as? PDFActionGoTo {
                view.perform(go)
              } else if MarkPiece.isTextLink(link),
                let url = Sketch.webURL((link.action as? PDFActionURL)?.url?.absoluteString)
              {
                NSWorkspace.shared.open(url)
              }
            }
          } else {
            drawing.overlay.page = end
            drawing.overlay.guides = selection != nil ? [] : manual.map { [$0] } ?? []
            drawing.overlay.needsDisplay = true
          }
        }
        if e.type == .leftMouseUp {
          start = nil
          captured = false
          drawing.overlay.clear()
        }
        return true
      }
      if e.type == .leftMouseUp {
        let consume = captured
        if lastPoint != nil { NSCursor.openHand.set() }
        lastPoint = nil
        captured = false
        return consume
      }
      if e.type == .leftMouseDragged {
        if lastPoint != nil {
          pan(to: p, in: view)
          return true
        }
        return captured
      }
      let local = view.convert(p, from: nil)
      guard view.visibleRect.contains(local), let target = window.contentView?.hitTest(p),
        target.isDescendant(of: view), !(target is NSScroller)
      else { return false }
      if e.type == .otherMouseDown && e.buttonNumber == 2 {
        guard !captured, drawing.kind == nil else { return false }
        lastPoint = p
        view.middlePanning = true
        NSCursor.closedHand.set()
        return true
      }
      if e.type == .rightMouseDown, !captured, drawing.kind == nil {
        rightCaptured = (e.clickCount == 2 && state.resumeTool()) || state.pauseTool()
        view.updatePointer()
        return rightCaptured
      }
      if e.type == .leftMouseDown, e.clickCount == 2, state.resumeTool() {
        captured = true
        view.updatePointer()
        return true
      }
      if e.type == .mouseMoved {
        view.updatePointer()
        if state.pausedMode != nil || state.tool == .eraser || state.tool == .insert
          || state.moveMode
        {
          DispatchQueue.main.async { [weak view] in view?.updatePointer() }
        }
        return false
      }
      guard e.type == .leftMouseDown else { return false }
      window.makeFirstResponder(view)
      if state.pan || state.space {
        captured = true
        lastPoint = p
        NSCursor.closedHand.set()
        return true
      }
      if let page = view.page(for: local, nearest: false),
        drawing.begin(e, on: page, point: view.convert(local, to: page))
      {
        return true
      }
      state.selected = nil
      guard let page = view.page(for: local, nearest: false) else { return false }
      let point = view.convert(local, to: page)
      view.clearSelection()
      captured = true
      if state.moveMode {
        if let a = page.annotations.reversed().first(where: {
          MarkPiece.identity($0) != nil && Sketch.load($0) == nil
            && $0.bounds.insetBy(dx: -1, dy: -1).contains(point)
        }) {
          state.selected = a
          state.inspector = true
          moving = MarkDrag(a, state: state, at: point)
        }
        return true
      }
      let tool = state.canMark ? state.tool : nil
      if e.clickCount >= 2,
        let word = e.clickCount >= 3
          ? page.selectionForLine(at: point) : page.selectionForWord(at: point)
      {
        if let tool {
          state.markSelection(word, using: tool)
        } else {
          view.setCurrentSelection(word, animate: false)
        }
      } else {
        start = TextDrag(page, point, tool, rectangular: e.modifierFlags.contains(.option))
      }
      return true
    }
  }
}

struct Thumbnails: NSViewRepresentable {
  let state: ReaderSession
  func makeNSView(context: Context) -> PDFThumbnailView {
    let strip = PDFThumbnailView()
    strip.thumbnailSize = NSSize(width: 122, height: 154)
    strip.backgroundColor = .clear
    strip.pdfView = state.canvas
    DispatchQueue.main.async { [weak strip, weak state] in strip?.pdfView = state?.canvas }
    return strip
  }
  func updateNSView(_ strip: PDFThumbnailView, context: Context) {
    if strip.pdfView !== state.canvas { strip.pdfView = state.canvas }
  }
  static func dismantleNSView(_ strip: PDFThumbnailView, coordinator: ()) { strip.pdfView = nil }
}
