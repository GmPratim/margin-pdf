import AppKit
import PDFKit

enum Handle {
  case move, resize, tip, bend
  case textCorner(Int)
}

extension Sketch {
  func handle(at p: CGPoint, scale: CGFloat) -> Handle? {
    let d = 9 / max(0.1, scale)
    if let tip {
      if tip.distance(p) < d { return .tip }
      if elbow.distance(p) < d { return .bend }
    }
    if insertedText == true,
      let corner = textCorners.indices.min(by: {
        textCorners[$0].distance(p) < textCorners[$1].distance(p)
      }), textCorners[corner].distance(p) < d
    {
      return .textCorner(corner)
    }
    if frame.corner.distance(p) < d { return .resize }
    return hit(p, pad: 4 / scale) ? .move : nil
  }
  func transformed(_ handle: Handle, from start: CGPoint, to end: CGPoint, in page: CGRect)
    -> Sketch
  {
    let dx = end.x - start.x
    let dy = end.y - start.y
    var next = self
    switch handle {
    case .tip: next.tip = end.limited(page)
    case .bend: next.bend = end.limited(page)
    case .move:
      next.frame = frame.offsetBy(dx: dx, dy: dy).within(page)
      next.points = points.map {
        $0.moved(next.frame.minX - frame.minX, next.frame.minY - frame.minY)
      }
    case .textCorner(let index):
      let anchor = textCorners[3 - index]
      let corner = textCorners[index]
      let x = corner.x - anchor.x
      let y = corner.y - anchor.y
      let requested = 1 + (dx * x + dy * y) / max(1, x * x + y * y)
      var type = style.typography ?? Typography()
      let maxX = x > 0 ? page.maxX - anchor.x : anchor.x - page.minX
      let maxY = y > 0 ? page.maxY - anchor.y : anchor.y - page.minY
      let scale = max(
        4 / type.size, min(200 / type.size, requested, maxX / frame.width, maxY / frame.height))
      type.size *= scale
      next.style.typography = type
      let opposite = anchor.moved(x * scale, y * scale)
      next.frame = CGRect(
        x: min(anchor.x, opposite.x), y: min(anchor.y, opposite.y), width: abs(x * scale),
        height: abs(y * scale)
      ).within(page)
    case .resize:
      var width = max(kind.ink ? 1 : kind == .note ? 14 : 60, frame.width + dx)
      var height = max(kind.ink ? 1 : kind == .note ? 14 : 30, frame.height - dy)
      if kind == .note {
        width = min(80, width)
        height = width
      }
      next.frame = CGRect(x: frame.minX, y: frame.maxY - height, width: width, height: height)
        .within(page)
      next.points = points.map { p in
        CGPoint(
          x: next.frame.minX + (p.x - frame.minX) * next.frame.width / max(frame.width, 0.01),
          y: next.frame.minY + (p.y - frame.minY) * next.frame.height / max(frame.height, 0.01))
      }
    }
    return next
  }
}

@MainActor extension ReaderSession {
  func erase(_ marks: [PDFAnnotation]) {
    var seen = Set<String>()
    var remove = [MarkPiece]()
    for a in marks {
      guard let (id, _) = MarkPiece.identity(a), seen.insert(id).inserted else { continue }
      remove.append(contentsOf: group(a))
    }
    if !remove.isEmpty { commit(remove, [], "Erase Markup") }
  }
  func editDrawing(_ a: PDFAnnotation) {
    guard let sketch = Sketch.load(a), !sketch.kind.ink, let page = a.page else { return }
    canvas?.drawing?.edit(sketch, page: page, old: a)
  }
}

@MainActor final class DrawingOverlay: NSView {
  weak var host: ReaderView?
  var preview: Sketch?
  weak var page: PDFPage?
  var text = ""
  // Render editable text at the canvas backing resolution instead of enlarging
  // the PDFKit annotation surface. The independent PDF writer retains its AP.
  private var liveText = [PDFAnnotation]()
  func updateVisibleText(_ pages: [PDFPage]) {
    let next = pages.flatMap { page in
      page.annotations.filter { a in
        guard a.type == "FreeText", a.shouldDisplay || liveText.contains(where: { $0 === a }) else {
          return false
        }
        return Sketch.load(a)?.kind.box == true
      }
    }
    let nextIDs = Set(next.map(ObjectIdentifier.init))
    for a in liveText where !nextIDs.contains(ObjectIdentifier(a)) { a.shouldDisplay = true }
    liveText = next
    for a in next where a.shouldDisplay { a.shouldDisplay = false }
    needsDisplay = true
  }
  var removing = [PDFAnnotation]()
  var guides = [CGRect]()
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override var isOpaque: Bool { false }
  func clear() {
    preview = nil
    page = nil
    text = ""
    guides.removeAll()
    removing.removeAll()
    needsDisplay = true
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let v = host, let c = NSGraphicsContext.current?.cgContext else { return }
    func drawSketch(_ s: Sketch, _ page: PDFPage, _ contents: String) {
      func local(_ p: CGPoint) -> CGPoint { convert(v.convert(p, from: page), from: v) }
      let a = local(.zero)
      let b = local(CGPoint(x: 1, y: 0))
      let d = local(CGPoint(x: 0, y: 1))
      c.saveGState()
      c.concatenate(
        CGAffineTransform(a: b.x - a.x, b: b.y - a.y, c: d.x - a.x, d: d.y - a.y, tx: a.x, ty: a.y))
      c.clip(to: page.bounds(for: .cropBox))
      s.render(c, text: contents, screenText: true)
      c.restoreGState()
    }
    for a in liveText {
      guard let page = a.page, let s = Sketch.load(a),
        convert(v.convert(s.bounds, from: page), from: v).intersects(dirtyRect),
        !(v.drawing?.original === a && preview != nil)
      else { continue }
      drawSketch(s, page, a.contents ?? "")
    }
    if let s = preview, let page { drawSketch(s, page, text) }
    if let page {
      for rect in guides {
        let r = convert(v.convert(rect, from: page), from: v)
        c.setFillColor(NSColor.systemIndigo.withAlphaComponent(0.15).cgColor)
        c.fill(r)
        c.setStrokeColor(NSColor.systemIndigo.cgColor)
        c.setLineWidth(1)
        c.stroke(r)
      }
    }
    if let state = v.session, state.moveMode, let a = state.selected, let page = a.page,
      Sketch.load(a) == nil, guides.isEmpty
    {
      let r = convert(v.convert(a.bounds, from: page), from: v)
      c.setStrokeColor(NSColor.systemIndigo.cgColor)
      c.setLineWidth(1.4)
      c.stroke(r.insetBy(dx: -2, dy: -2))
    }
    for a in removing {
      guard let page = a.page else { continue }
      let r = convert(v.convert(a.bounds, from: page), from: v)
      c.setFillColor(NSColor.systemRed.withAlphaComponent(0.18).cgColor)
      c.fill(r.insetBy(dx: -2, dy: -2))
    }
    if let state = v.session, let a = state.selected, let page = a.page, let s = Sketch.load(a),
      preview == nil, state.moveMode || (s.insertedText == true && state.tool == .insert)
    {
      let r = convert(v.convert(s.frame, from: page), from: v)
      c.setStrokeColor(NSColor.systemIndigo.cgColor)
      c.setLineWidth(1.2)
      c.setLineDash(phase: 0, lengths: s.insertedText == true ? [] : [4, 3])
      c.stroke(r.insetBy(dx: -2, dy: -2))
      c.setLineDash(phase: 0, lengths: [])
      for p
        in (s.insertedText == true
        ? s.textCorners : [s.frame.corner, s.tip, s.tip == nil ? nil : s.elbow].compactMap({ $0 }))
      {
        let point = convert(v.convert(p, from: page), from: v)
        let spot = CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10)
        c.setFillColor((s.insertedText == true ? NSColor.controlAccentColor : .white).cgColor)
        c.fillEllipse(in: spot)
        c.strokeEllipse(in: spot)
      }
    }
  }
}

@MainActor final class DrawingInteraction: NSObject {
  weak var view: ReaderView?
  let overlay = DrawingOverlay()
  let textBar = InsertTextBar()
  var draft: InlineDraft?
  var page: PDFPage?
  var kind: MarkTool?
  var start = CGPoint.zero, last = CGPoint.zero
  var original: PDFAnnotation?
  var handle = Handle.move
  var touchPressure: CGFloat?
  var liveStroke: Sketch?
  static func weight(_ event: NSEvent, touch: CGFloat?) -> CGFloat {
    let value = event.subtype == .tabletPoint ? CGFloat(event.pressure) : touch
    guard let value, value > 0 else { return 1 }
    return min(1.6, 0.36 + value * 1.25)
  }
  var victims = [ObjectIdentifier: PDFAnnotation]()
  var style = MarkTool.pen.initial
  var moved = false
  func install(_ v: ReaderView) {
    view = v
    overlay.host = v
    overlay.layerContentsRedrawPolicy = .duringViewResize
    overlay.frame = v.bounds
    overlay.autoresizingMask = [.width, .height]
    v.addSubview(overlay, positioned: .above, relativeTo: nil)
    textBar.reader = v
    v.addSubview(textBar, positioned: .above, relativeTo: overlay)
    textBar.isHidden = true
    v.drawing = self
    if let clip = v.documentView?.enclosingScrollView?.contentView {
      clip.postsBoundsChangedNotifications = true
      NotificationCenter.default.addObserver(
        self, selector: #selector(refresh), name: NSView.boundsDidChangeNotification, object: clip)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(refresh), name: .PDFViewScaleChanged, object: v)
  }
  @objc func refresh() {
    overlay.updateVisibleText(view?.visiblePages ?? [])
    draft?.reposition()
    textBar.refresh()
  }
  func cancel() {
    page = nil
    kind = nil
    original = nil
    victims.removeAll()
    liveStroke = nil
    touchPressure = nil
    overlay.clear()
  }
  func begin(_ event: NSEvent, on page: PDFPage, point: CGPoint) -> Bool {
    guard let v = view, let state = v.session, state.canMark else { return false }
    let tool = state.tool
    if tool == .insert {
      let selected = state.selected
      let hit =
        selected.flatMap { mark -> PDFAnnotation? in
          guard mark.page === page, let s = Sketch.load(mark), s.insertedText == true,
            s.handle(at: point, scale: v.scaleFactor) != nil
          else { return nil }
          return mark
        }
        ?? page.annotations.reversed().first { mark in
          guard let s = Sketch.load(mark), s.insertedText == true else { return false }
          return s.frame.contains(point)
        }
      if let hit, let sketch = Sketch.load(hit) {
        state.selected = hit
        if event.clickCount >= 2 {
          edit(sketch, page: page, old: hit)
          return true
        }
        cancel()
        self.page = page
        original = hit
        kind = sketch.kind
        start = point
        last = point
        moved = false
        handle = sketch.handle(at: point, scale: v.scaleFactor) ?? .move
        return true
      }
      if let caret = page.annotations.reversed().first(where: {
        MarkPiece.identity($0)?.1 == .insert && $0.type == "Caret"
          && $0.bounds.insetBy(dx: -2, dy: -2).contains(point)
      }), let text = caret.contents, !text.isEmpty {
        var style = MarkStyle.read(caret)
        style.typography = Typography()
        let sketch = Sketch(
          code: MarkTool.textBox.key, style: style, frame: caret.bounds, insertedText: true
        ).fittingText(text, on: page)
        let fresh = sketch.piece(page, text: text)
        Reply.copy(caret, to: fresh.mark)
        state.commit([MarkPiece(page: page, mark: caret)], [fresh], "Convert Insert Text")
        return true
      }
      state.selected = nil
      var style = state.currentStyle
      if style.typography == nil { style.typography = Typography() }
      let frame = CGRect(x: point.x, y: point.y - 34, width: 170, height: 34).within(
        page.bounds(for: .cropBox))
      let sketch = Sketch(
        code: MarkTool.textBox.key, style: style, frame: frame, insertedText: true)
      edit(sketch, page: page, old: nil)
      return true
    }
    if let tool, tool.drawing || tool == .eraser {
      cancel()
      state.selected = nil
      state.previewStyle = nil
      v.clearSelection()
      self.page = page
      self.kind = tool
      style = state.currentStyle
      start = point
      last = point
      moved = false
      update(point, event: event)
      return true
    }
    guard tool == nil else { return false }
    if !state.moveMode {
      if event.clickCount >= 2,
        let hit = page.annotations.reversed().first(where: { a in
          guard let s = Sketch.load(a), !s.kind.ink else { return false }
          return s.hit(point, pad: 2 / v.scaleFactor)
        })
      {
        state.editDrawing(hit)
        return true
      }
      return false
    }
    let selected = state.selected
    var found: PDFAnnotation?
    if let selected, selected.page === page, let s = Sketch.load(selected),
      let h = s.handle(at: point, scale: v.scaleFactor)
    {
      found = selected
      handle = h
    } else {
      found = page.annotations.reversed().first {
        Sketch.load($0)?.hit(point, pad: 4 / v.scaleFactor) == true
      }
      handle = .move
    }
    guard let mark = found, let s = Sketch.load(mark) else { return false }
    cancel()
    v.clearSelection()
    state.selected = mark
    state.previewStyle = nil
    if event.clickCount >= 2 && !s.kind.ink {
      edit(s, page: page, old: mark)
      return true
    }
    self.page = page
    kind = s.kind
    original = mark
    start = point
    last = point
    moved = false
    overlay.needsDisplay = true
    return true
  }
  func drag(_ event: NSEvent) -> Bool {
    guard let page, let v = view else { return false }
    let p = v.convert(v.convert(event.locationInWindow, from: nil), to: page).limited(
      page.bounds(for: .cropBox))
    if start.distance(p) * v.scaleFactor > 2 { moved = true }
    update(p, event: event)
    if event.type == .leftMouseUp { finish() }
    return true
  }
  func update(_ p: CGPoint, event: NSEvent) {
    guard let v = view, let page, let kind else { return }
    let pageBox = page.bounds(for: .cropBox)
    let scale = max(0.1, v.scaleFactor)
    overlay.page = page
    if kind == .eraser { CanvasCursor.rubber.set() }
    if let original, let s = Sketch.load(original) {
      if moved {
        overlay.preview = s.transformed(handle, from: start, to: p, in: pageBox)
        overlay.text = original.contents ?? ""
      }
    } else if kind.ink {
      if liveStroke != nil && p.distance(last) * scale < 0.6 { return }
      let weight: CGFloat = kind == .pen ? Self.weight(event, touch: touchPressure) : 1
      // Drop the overlay's copy before extending the arrays, so a long
      // stroke doesn't repeatedly copy all the preceding tablet samples.
      overlay.preview = nil
      if liveStroke == nil {
        liveStroke = Sketch.stroke(kind, style, [p], [weight])
      } else if let count = liveStroke?.points.count, count < 100000 {
        liveStroke?.points.append(p)
        liveStroke?.weights.append(weight)
        let box = liveStroke!.frame.union(CGRect(origin: p, size: .zero))
        liveStroke?.frame = box
      }
      if kind == .marker, let liveStroke, liveStroke.points.count <= 700 {
        overlay.preview = StrokeAssist.adjusted(
          liveStroke, enabled: StrokeAssist.enabled, scale: scale)
      } else {
        overlay.preview = liveStroke
      }
    } else if kind == .eraser {
      let steps = ceil(last.distance(p) * scale / 3)
      guard steps.isFinite else { return }
      let n = Int(min(8192, max(1, steps)))
      let tolerance = 4 / scale
      for a in page.annotations
      where MarkPiece.identity(a) != nil && victims[ObjectIdentifier(a)] == nil {
        let s = Sketch.load(a)
        let rect = a.bounds.insetBy(dx: -tolerance, dy: -tolerance)
        for i in 0...n {
          let f = CGFloat(i) / CGFloat(n)
          let q = last.moved((p.x - last.x) * f, (p.y - last.y) * f)
          if rect.contains(q) && (s?.hit(q, pad: tolerance) ?? true) {
            victims[ObjectIdentifier(a)] = a
            break
          }
        }
      }
      overlay.removing = Array(victims.values)
    } else {
      var rect = CGRect(x: start.x, y: start.y - 78, width: 195, height: 78)
      if kind == .note {
        rect = CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)
      } else if kind == .callout {
        let left = moved ? p.x < start.x : start.x > pageBox.midX
        let place = moved ? p : start.moved(left ? -90 : 90, 55)
        rect = CGRect(x: left ? place.x - 172 : place.x, y: place.y - 33, width: 172, height: 66)
      } else if moved {
        let w = max(64, abs(p.x - start.x))
        let h = max(36, abs(p.y - start.y))
        rect = CGRect(
          x: p.x < start.x ? start.x - w : start.x, y: p.y < start.y ? start.y - h : start.y,
          width: w, height: h)
      }
      let s = Sketch(
        code: kind.key, style: style, frame: rect.within(pageBox),
        tip: kind == .callout ? start : nil)
      overlay.preview = s
    }
    last = p
    overlay.needsDisplay = true
  }
  func finish() {
    guard let state = view?.session, let kind, let page else {
      cancel()
      return
    }
    let s = liveStroke ?? overlay.preview
    let old = original
    let erase = Array(victims.values)
    cancel()
    if kind == .eraser {
      state.erase(erase)
      return
    }
    if let old {
      if let s, moved {
        state.commit(
          [MarkPiece(page: page, mark: old)],
          [s.piece(page, text: old.contents, name: MarkPiece.name(old))], "Adjust " + kind.rawValue)
      }
      state.inspector = true
      return
    }
    guard let s else { return }
    if kind.ink {
      let final = StrokeAssist.adjusted(
        s, enabled: StrokeAssist.enabled, scale: view?.scaleFactor ?? 1, page: page)
      state.commit([], [final.piece(page, text: nil)], kind.rawValue)
    } else {
      edit(s, page: page, old: nil)
    }
  }
  func edit(_ sketch: Sketch, page: PDFPage, old: PDFAnnotation?) {
    guard let view, draft == nil else { return }
    let d = InlineDraft(sketch, page: page, old: old)
    draft = d
    textBar.isHidden = true
    d.present(in: view) { [weak self, weak view] value in
      self?.draft = nil
      defer { self?.refresh() }
      guard let view, let state = view.session else { return }
      view.window?.makeFirstResponder(view)
      guard let value, !value.isEmpty, value != old?.contents else { return }
      let from = old.map { [MarkPiece(page: page, mark: $0)] } ?? []
      let piece = sketch.fittingText(value, on: page).piece(
        page, text: value, name: old.map(MarkPiece.name))
      state.commit(from, [piece], sketch.kind.rawValue)
    }
  }
}
