import AppKit
import PDFKit
import SwiftUI

// Offscreen test windows have no WindowServer number. Supply the same native
// event properties the local monitor receives in a visible document window.
private final class TestMouseEvent: NSEvent, @unchecked Sendable {
  private let mouseType: NSEvent.EventType
  private let position: NSPoint
  private let host: NSWindow
  private let clicks: Int
  init(_ type: NSEvent.EventType, at: NSPoint, in window: NSWindow, count: Int) {
    mouseType = type
    position = at
    host = window
    clicks = count
    super.init()
  }
  required init?(coder: NSCoder) { return nil }
  override var window: NSWindow? { host }
  override var type: NSEvent.EventType { mouseType }
  override var locationInWindow: NSPoint { position }
  override var clickCount: Int { clicks }
  override var phase: NSEvent.Phase { mouseType == .magnify && clicks == 0 ? .ended : .changed }
  override var magnification: CGFloat { clicks < 0 ? -0.1 : 0.1 }
  override var buttonNumber: Int {
    switch type {
    case .rightMouseDown, .rightMouseUp: 1
    case .otherMouseDown, .otherMouseUp, .otherMouseDragged: 2
    default: 0
    }
  }
}

@main struct ReaderChecks {
  @MainActor static func mouseShortcuts(_ state: ReaderSession, page: PDFPage) throws {
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 240, height: 180), styleMask: .borderless,
      backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    let view = ReaderView(frame: win.contentView!.bounds)
    win.contentView!.addSubview(view)
    view.session = state
    // Pan operates on the scrollable document view. Size it directly so these
    // input tests do not launch asynchronous PDF tile rendering.
    view.document = PDFDocument()
    view.documentView?.setFrameSize(NSSize(width: 900, height: 1100))
    let coordinator = PDFCanvas.Coordinator()
    coordinator.view = view
    defer {
      view.document = nil
      win.close()
    }
    func mouse(_ type: NSEvent.EventType, count: Int = 1, at: NSPoint = NSPoint(x: 80, y: 80))
      -> Bool
    {
      return coordinator.route(TestMouseEvent(type, at: at, in: win, count: count))
    }
    precondition(!mouse(.magnify) && view.magnifyingCursor != nil)
    let zoomIn = view.magnifyingCursor
    precondition(
      !mouse(.magnify, count: -1) && view.magnifyingCursor != nil
        && view.magnifyingCursor !== zoomIn)
    precondition(!mouse(.magnify, count: 0) && view.magnifyingCursor == nil)
    print("PASS magnifier cursor changes direction and clears after pinch")
    let marks = page.annotations.count
    coordinator.drawing.install(view)
    state.chooseTool(.insert)
    let location = CGPoint(x: 29, y: 108)
    let click = TestMouseEvent(.leftMouseDown, at: location, in: win, count: 1)
    precondition(coordinator.drawing.begin(click, on: page, point: location))
    guard let draft = coordinator.drawing.draft else {
      fatalError("Insert Text did not open an editor")
    }
    draft.input.string = "Visible text"
    draft.done()
    let inserted = state.selected!
    precondition(
      inserted.type == "FreeText" && inserted.contents == "Visible text"
        && Sketch.load(inserted)?.insertedText == true)
    coordinator.drawing.textBar.well.color = .red
    coordinator.drawing.textBar.color()
    precondition(Sketch.load(state.selected!)?.style.rgb == MarkStyle.hex(.red))
    coordinator.drawing.textBar.removeText()
    precondition(page.annotations.count == marks)
    print("PASS Insert Text entry, editor commit, floating color and delete")
    for kind in MarkTool.allCases {
      state.chooseTool(kind)
      precondition(mouse(.rightMouseDown) && mouse(.rightMouseUp))
      precondition(state.tool == nil && state.pausedMode != nil)
      precondition(mouse(.leftMouseDown, count: 2) && mouse(.leftMouseUp))
      precondition(state.tool == kind && state.pausedMode == nil)
    }
    state.chooseTool(.pen)
    precondition(mouse(.otherMouseDown) && view.middlePanning)
    let clip = view.documentView!.enclosingScrollView!.contentView
    clip.scroll(to: NSPoint(x: 100, y: 100))
    let origin = clip.bounds.origin
    precondition(mouse(.otherMouseDragged, at: NSPoint(x: 115, y: 75)))
    precondition(clip.bounds.origin != origin)
    precondition(mouse(.otherMouseUp, at: NSPoint(x: 300, y: 200)) && !view.middlePanning)
    precondition(!mouse(.otherMouseDragged) && state.tool == .pen)
    precondition(page.annotations.count == marks)
    state.selectMode()
    print("PASS mouse event routing, restore for every tool, middle drag scroll and release")
  }
  @MainActor static func main() async throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    let app = NSApplication.shared
    _ = app.setActivationPolicy(.accessory)
    app.finishLaunching()
    do {
      let bytes = NSMutableData()
      var media = CGRect(x: 0, y: 0, width: 440, height: 330)
      let ctx = CGContext(consumer: CGDataConsumer(data: bytes)!, mediaBox: &media, nil)!
      ctx.beginPDFPage(nil)
      ctx.setStrokeColor(CGColor(gray: 0.7, alpha: 1))
      for row in 0...2 { ctx.stroke(CGRect(x: 30, y: 180 + 40 * row, width: 350, height: 40)) }
      ctx.stroke(CGRect(x: 30, y: 180, width: 155, height: 120))
      for (x, y, value) in [
        (45, 274, "SUBJECT"), (45, 235, "Physics"), (45, 195, "Biology"),
        (200, 274, "IMPORTANT DATES"), (200, 235, "April 24"), (200, 195, "June 18"),
      ] {
        let attrs = NSAttributedString(
          string: value, attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium)])
        ctx.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(attrs), ctx)
      }
      ctx.endPDFPage()
      ctx.beginPDFPage(nil)
      ctx.endPDFPage()
      ctx.closePDF()
      let fixture = directory.appendingPathComponent("Cells.pdf")
      try (bytes as Data).write(to: fixture)
      let doc = ReaderDocument()
      doc.fileURL = fixture
      try doc.read(from: bytes as Data, ofType: "com.adobe.pdf")
      let s = doc.model!
      let p = s.pdf.page(at: 0)!
      let blank = s.pdf.page(at: 1)!
      let focus = CGPoint(x: 197, y: 240)
      let end = CGPoint(x: 278, y: 243)
      let selection = TextDrag(p, focus, .highlight).selection(to: p, at: end)!
      print("Cell:", selection.string ?? "")
      precondition(selection.string?.trimmingCharacters(in: .whitespacesAndNewlines) == "April 24")
      let samples = [
        CGPoint(x: 200, y: 238), CGPoint(x: 217, y: 245), CGPoint(x: 238, y: 237),
        CGPoint(x: 259, y: 244),
      ]
      for points in [samples, Array(samples.reversed())] {
        var style = MarkTool.marker.initial
        style.width = 10
        let raw = Sketch.stroke(.marker, style, points, [1, 1, 1, 1])
        for zoom: CGFloat in [0.5, 1, 3] {
          let fixed = StrokeAssist.adjusted(raw, enabled: true, scale: zoom, page: p)
          precondition(fixed.points.count == 2 && fixed.style == style)
          precondition(fixed.points.allSatisfy { abs($0.y - selection.bounds(for: p).midY) < 0.1 })
          precondition(
            fixed.points.first!.x == points.first!.x && fixed.points.last!.x == points.last!.x)
          precondition(StrokeAssist.adjusted(raw, enabled: false, scale: zoom, page: p) == raw)
          let scan = StrokeAssist.adjusted(raw, enabled: true, scale: zoom, page: blank)
          precondition(scan.points.count == 2 && scan.points[0].y == scan.points[1].y)
        }
      }
      print("PASS marker row centering, reverse drag, zoom, blank page and freehand")
      let column = TextDrag(p, CGPoint(x: 133, y: 189), nil, rectangular: true).selection(
        to: p, at: CGPoint(x: 38, y: 252))!.string!
      precondition(
        column.contains("Physics") && column.contains("Biology") && !column.contains("April"))
      for tool in [MarkTool.highlight, .underline, .wave, .strike] {
        let drag = TextDrag(p, end, tool)
        s.markSelection(drag.selection(to: p, at: focus)!, using: tool)
        precondition(
          p.annotations.last!.bounds.minX >= 190 && p.annotations.last!.bounds.maxX < 287)
      }
      do {
        let text = "Application deadline\nCheck the dates."
        var style = MarkTool.textBox.initial
        style.rgb = 0xcc2233
        style.typography = Typography(family: "Avenir", size: 16)
        var sketch = Sketch(
          code: MarkTool.textBox.key, style: style,
          frame: CGRect(x: 30, y: 32, width: 70, height: 30), insertedText: true,
          hyperlink: "https://example.com/dates"
        ).fittingText(text, on: blank)
        for index in sketch.textCorners.indices {
          let corner = sketch.textCorners[index]
          let opposite = sketch.textCorners[3 - index]
          let next = sketch.transformed(
            .textCorner(index), from: corner,
            to: corner.moved((corner.x - opposite.x) * 0.15, (corner.y - opposite.y) * 0.15),
            in: blank.bounds(for: .cropBox))
          precondition(
            next.style.typography!.size > sketch.style.typography!.size
              && next.textCorners[3 - index].distance(opposite) < 0.01)
        }
        let piece = sketch.piece(blank, text: text)
        s.commit([], [piece], "Insert Text")
        let display = DrawingOverlay()
        display.updateVisibleText([blank])
        precondition(!piece.mark.shouldDisplay)
        // Use the on-screen font drawing path at the reported 242% zoom on Retina.
        let scale: CGFloat = 2.42 * 2
        let width = Int(ceil(sketch.frame.width * scale))
        let height = Int(ceil(sketch.frame.height * scale))
        let pixels = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        pixels.scaleBy(x: scale, y: scale)
        pixels.translateBy(x: -sketch.frame.minX, y: -sketch.frame.minY)
        sketch.render(pixels, text: text, screenText: true)
        let samples = pixels.data!.assumingMemoryBound(to: UInt8.self)
        var solid = 0
        var antialiased = 0
        for index in 0..<(width * height) {
          let alpha = samples[index * 4 + 3]
          if alpha == 255 { solid += 1 } else if alpha > 0 { antialiased += 1 }
        }
        precondition(solid > 100 && antialiased > 100)
        let bytes = try doc.data(ofType: "com.adobe.pdf")
        display.updateVisibleText([])
        precondition(piece.mark.shouldDisplay)
        print(
          "PASS native text rendering at 242 percent with Retina scaling and visible saved annotation"
        )
        let reopened = PDFDocument(data: bytes)!.page(at: 1)!
        let label = reopened.annotations.first { $0.type == "FreeText" }!
        let link = reopened.annotations.first(where: MarkPiece.isTextLink)!
        precondition(label.contents == text && Sketch.load(label) == sketch)
        precondition(
          link.bounds.equalTo(label.bounds)
            && (link.action as? PDFActionURL)?.url?.absoluteString == sketch.hyperlink)
        let raster = reopened.thumbnail(of: CGSize(width: 880, height: 660), for: .cropBox)
        let bitmap = NSBitmapImageRep(data: raster.tiffRepresentation!)!
        var red = 0
        for y in 0..<bitmap.pixelsHigh {
          for x in 0..<bitmap.pixelsWide {
            if let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
              c.redComponent > 0.5 && c.greenComponent < 0.38 && c.blueComponent < 0.4
            {
              red += 1
            }
          }
        }
        precondition(red > 100, "Inserted text must render in the saved PDF")
        sketch.hyperlink = nil
        let unlinked = sketch.piece(blank, text: text, name: MarkPiece.name(piece.mark))
        s.commit([piece], [unlinked], "Remove Link")
        precondition(!blank.annotations.contains(where: MarkPiece.isTextLink))
        s.deleteMark()
        precondition(blank.annotations.isEmpty)
        print("PASS visible multiline FreeText, four corner scaling, PDF URL, unlink and deletion")
      }
      let unmodified = try Data(contentsOf: fixture)
      precondition(unmodified == bytes as Data)
      let a = p.annotations.first!
      let rect = a.bounds
      precondition(MarkDrag(a, state: s, at: focus) == nil)
      s.enableMove()
      let drag = MarkDrag(a, state: s, at: focus)!
      drag.commit(focus.moved(-10, -10), state: s)
      precondition(s.selected!.bounds.minX < rect.minX)
      s.selectMode()
      precondition(!s.moveMode)
      let band = TextDrag(blank, focus, .underline).manualMark(at: end)
      precondition(band?.width == 81)
      let originalAngle = p.rotation
      s.rotateCurrentPage(clockwise: true)
      let rotated = try doc.data(ofType: "com.adobe.pdf")
      let reopened = PDFDocument(data: rotated)!
      precondition(reopened.page(at: 0)?.rotation == (originalAngle + 90) % 360)
      precondition(reopened.page(at: 1)?.rotation == blank.rotation)
      precondition(reopened.page(at: 0)?.annotations.count == 4)
      s.rotateCurrentPage(clockwise: false)
      precondition(p.rotation == originalAngle)
      let copy = ReaderSession(reopened)
      copy.localUndo.groupsByEvent = false
      copy.localUndo.beginUndoGrouping()
      copy.rotateCurrentPage(clockwise: false)
      copy.localUndo.endUndoGrouping()
      copy.localUndo.undo()
      precondition(reopened.page(at: 0)?.rotation == (originalAngle + 90) % 360)
      copy.localUndo.redo()
      precondition(reopened.page(at: 0)?.rotation == originalAngle)
      print("PASS rotation save, unchanged adjacent page, annotations, undo and redo")
      try mouseShortcuts(s, page: p)
      let saved = try doc.data(ofType: "com.adobe.pdf")
      precondition(PDFDocument(data: saved)!.page(at: 0)!.annotations.count == 4)
      try saved.write(to: directory.appendingPathComponent("MarkedCells.pdf"))
      doc.close()
      for tool in [MarkTool.pen, .marker] {
        let line = Sketch.stroke(
          tool, tool.initial,
          [.init(x: 10, y: 10), .init(x: 45, y: 8), .init(x: 88, y: 12), .init(x: 130, y: 11)],
          [1, 1, 1, 1])
        let smooth = StrokeAssist.adjusted(line, enabled: true, scale: 1)
        precondition(smooth.points.count == 2 && smooth.points[0].y == smooth.points[1].y)
        precondition(StrokeAssist.adjusted(line, enabled: false, scale: 1) == line)
        var bent = line
        bent.points[1].y += 35
        precondition(StrokeAssist.adjusted(bent, enabled: true, scale: 1) == bent)
      }
      print(
        "PASS table cells, reverse columns, overlay markup, manual bands, edit before save, move gating and stroke smoothing"
      )
    }
    let versions = await Task.detached {
      ReaderDocument.preservesVersions && !ReaderDocument.autosavesInPlace
    }.value
    precondition(versions)
    let original = try Data(contentsOf: directory.appendingPathComponent("Reading.pdf"))
    let protectedBytes = try Data(contentsOf: directory.appendingPathComponent("Locked.pdf"))
    let locked = ReaderSession(try ReaderStorage.decode(protectedBytes))
    precondition(locked.locked && !locked.unlock("incorrect") && locked.unlock("test-only"))
    let saved = try ReaderStorage.validatedCopy(protectedBytes)
    precondition(saved == protectedBytes && PDFDocument(data: saved)?.isLocked == true)
    precondition(!locked.canMark)
    locked.stop()
    let document = ReaderDocument()
    try document.read(from: original, ofType: "com.adobe.pdf")
    let editor = document.model!
    let first = editor.pdf.page(at: 0)!
    let second = editor.pdf.page(at: 1)!
    let rect = CGRect(x: 50, y: 640, width: 130, height: 21)
    for (i, tool) in MarkTool.allCases.prefix(6).enumerated() {
      let r = rect.offsetBy(dx: 0, dy: CGFloat(-42 * i))
      let parts = MarkPiece.create(
        tool, lines: [(first, r)], style: tool.initial,
        text: tool == .replace || tool == .insert ? "new words" : nil)
      editor.commit([], parts, tool.rawValue)
    }
    precondition(first.annotations.count == 7)
    let multi = MarkPiece.create(
      .replace, lines: [(first, rect.offsetBy(dx: 0, dy: -290)), (second, rect)],
      style: MarkTool.replace.initial, text: "Both pages")
    editor.commit([], multi, "Replace")
    precondition(editor.changedPages.count == 2)
    let data = try document.data(ofType: "com.adobe.pdf")
    let originalFile = directory.appendingPathComponent("Reading.pdf")
    do {
      try data.write(to: originalFile.appendingPathComponent("Impossible.pdf"), options: .atomic)
      fatalError("Invalid save location accepted")
    } catch {}
    let originalAfter = try Data(contentsOf: originalFile)
    precondition(originalAfter == original)
    print("PASS deferred save and failed destination write preserved original bytes")
    try data.write(to: directory.appendingPathComponent("Markup.pdf"), options: .atomic)
    let check = ReaderSession(try ReaderStorage.decode(data))
    check.restorePaint()
    let marks = check.pdf.page(at: 0)!.annotations
    precondition(
      marks.allSatisfy { $0 is MarginMark && ($0.userName == "Margin" || $0.userName == nil) })
    precondition(marks.count == 8 && marks.allSatisfy { MarkPiece.identity($0) != nil })
    let h = marks.first { $0.type == "Highlight" }!
    precondition(MarkStyle.read(h).opacity == 46)
    check.selected = check.pdf.page(at: 1)!.annotations.first { $0.type == "Caret" }!
    let group = check.group(check.selected!)
    precondition(group.count == 3 && group.allSatisfy { $0.mark.contents == "Both pages" })
    check.localUndo.groupsByEvent = false
    check.localUndo.beginUndoGrouping()
    check.deleteMark()
    check.localUndo.endUndoGrouping()
    precondition(
      check.pdf.page(at: 1)!.annotations.isEmpty && check.pdf.page(at: 0)!.annotations.count == 7)
    check.localUndo.undo()
    precondition(
      check.pdf.page(at: 1)!.annotations.count == 2 && check.pdf.page(at: 0)!.annotations.count == 8
    )
    check.localUndo.redo()
    precondition(check.pdf.page(at: 1)!.annotations.isEmpty)
    check.localUndo.beginUndoGrouping()
    check.selected = h
    let new = MarkStyle(rgb: 0x29bf85, opacity: 63, width: 2)
    check.updateStyle(new)
    check.localUndo.endUndoGrouping()
    let savedAgain = try check.checkedData()
    let styled = PDFDocument(data: savedAgain)!.page(at: 0)!.annotations.first {
      $0.type == "Highlight"
    }!
    print("after restyling", MarkStyle.read(styled))
    precondition(MarkStyle.read(styled) == new)
    check.stop()
    document.close()
    print(
      "PASS six markup tools, two-page replacement, appearance streams, undo/redo and style round trip"
    )
    let mouse = NSEvent.mouseEvent(
      with: .leftMouseDragged, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
    precondition(DrawingInteraction.weight(mouse, touch: nil) == 1)
    precondition(
      DrawingInteraction.weight(mouse, touch: 0.2) < DrawingInteraction.weight(mouse, touch: 0.9))
    let drawings = ReaderSession(try ReaderStorage.decode(original))
    let surface = drawings.pdf.page(at: 0)!
    let stroke = Sketch.stroke(
      .pen, MarkTool.pen.initial,
      [
        CGPoint(x: 72, y: 640), CGPoint(x: 130, y: 690), CGPoint(x: 190, y: 630),
        CGPoint(x: 254, y: 670),
      ], [0.4, 0.7, 1.25, 0.5])
    let marker = Sketch.stroke(
      .marker, MarkTool.marker.initial, [CGPoint(x: 47, y: 720), CGPoint(x: 245, y: 720)], [1, 1])
    let note = Sketch(
      code: "n", style: MarkTool.note.initial, frame: CGRect(x: 350, y: 640, width: 24, height: 24))
    let box = Sketch(
      code: "t", style: MarkTool.textBox.initial,
      frame: CGRect(x: 60, y: 470, width: 250, height: 85))
    let callout = Sketch(
      code: "c", style: MarkTool.callout.initial,
      frame: CGRect(x: 316, y: 310, width: 185, height: 75), tip: CGPoint(x: 141, y: 409),
      bend: CGPoint(x: 275, y: 350))
    for s in [stroke, marker, note, box, callout] {
      let piece = s.piece(surface, text: s.kind.ink ? nil : "Study notes\nReview examples")
      drawings.commit([], [piece], s.kind.rawValue)
    }
    let drawingData = try drawings.checkedData()
    try drawingData.write(to: directory.appendingPathComponent("Drawings.pdf"), options: .atomic)
    precondition(drawingData.range(of: Data("/FreeTextCallout".utf8)) != nil)
    // Render from the stored PDF with no Margin overlays or subclasses.
    let outside = try ReaderStorage.decode(drawingData)
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 612, pixelsHigh: 792, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
    outside.page(at: 0)!.draw(with: .cropBox, to: context)
    var blue = 0
    for y in 98...165 {
      for x in 68...258 {
        let pixel = bitmap.colorAt(x: x, y: y)!
        if pixel.blueComponent - pixel.redComponent > 0.22 { blue += 1 }
      }
    }
    precondition(blue > 90, "The saved variable-width stroke is invisible")
    print("PASS rendered pressure stroke without Margin overlays", blue, "blue pixels")
    let read = ReaderSession(try ReaderStorage.decode(drawingData))
    read.restorePaint()
    let restored = read.pdf.page(at: 0)!
    precondition(restored.annotations.filter { $0.type != "Popup" }.count == 5)
    for sketch in [stroke, marker, note, box, callout] {
      let a = restored.annotations.first { Sketch.load($0) == sketch }!
      precondition(a is MarginMark)
      if !sketch.kind.ink { precondition(a.contents == "Study notes\nReview examples") }
      if sketch.kind.ink { precondition(!(a.paths ?? []).isEmpty) }
    }
    let restoredBox = restored.annotations.first { Sketch.load($0) == box }!
    read.localUndo.groupsByEvent = false
    read.localUndo.beginUndoGrouping()
    read.restyle(restoredBox, box.style, "Edited after reopening")
    read.localUndo.endUndoGrouping()
    let again = try read.checkedData()
    let reloaded = try ReaderStorage.decode(again)
    precondition(
      reloaded.page(at: 0)!.annotations.contains { $0.contents == "Edited after reopening" })
    print("PASS drawing tools, note and text edit, pressure data, callout geometry, two saves")
    let reshaped = callout.transformed(
      .move, from: .zero, to: CGPoint(x: 13, y: 22), in: surface.bounds(for: .cropBox)
    )
    .transformed(
      .resize, from: .zero, to: CGPoint(x: 10, y: -14), in: surface.bounds(for: .cropBox)
    )
    .transformed(.tip, from: .zero, to: CGPoint(x: 72, y: 334), in: surface.bounds(for: .cropBox))
    .transformed(.bend, from: .zero, to: CGPoint(x: 244, y: 335), in: surface.bounds(for: .cropBox))
    precondition(
      reshaped.frame.width == 195 && reshaped.frame.height == 89
        && reshaped.tip == CGPoint(x: 72, y: 334))
    let previous = restored.annotations.first { Sketch.load($0) == callout }!
    read.localUndo.beginUndoGrouping()
    read.commit(
      [MarkPiece(page: restored, mark: previous)],
      [reshaped.piece(restored, text: "Revised geometry", name: MarkPiece.name(previous))],
      "Adjust Callout")
    read.localUndo.endUndoGrouping()
    let revised = try ReaderStorage.decode(read.checkedData())
    precondition(revised.page(at: 0)!.annotations.contains { Sketch.load($0) == reshaped })
    precondition(
      stroke.hit(stroke.points[0], pad: 1) && !stroke.hit(CGPoint(x: 78, y: 685), pad: 1))
    let inkMarks = restored.annotations.filter { $0.type == "Ink" }
    read.tool = .eraser
    read.localUndo.beginUndoGrouping()
    read.erase(inkMarks + inkMarks)
    read.localUndo.endUndoGrouping()
    precondition(restored.annotations.filter { $0.type == "Ink" }.isEmpty)
    read.localUndo.undo()
    precondition(restored.annotations.filter { $0.type == "Ink" }.count == 2)
    read.localUndo.redo()
    precondition(restored.annotations.filter { $0.type == "Ink" }.isEmpty)
    read.localUndo.undo()
    let editedNote = restored.annotations.first { $0.type == "Text" }!
    read.localUndo.beginUndoGrouping()
    read.restyle(editedNote, note.style, "Reopened note\nNew line")
    read.localUndo.endUndoGrouping()
    let savedNote = try ReaderStorage.decode(read.checkedData())
    precondition(
      savedNote.page(at: 0)!.annotations.contains { $0.contents == "Reopened note\nNew line" })
    print(
      "PASS eraser, single gesture undo/redo, note editing, moved and resized callout with revised leader"
    )
    let reviewer = ReaderSession(try ReaderStorage.decode(savedNote.dataRepresentation()!))
    reviewer.restorePaint()
    reviewer.showComments = true
    for _ in 0..<200 where reviewer.indexing { try await Task.sleep(for: .milliseconds(10)) }
    precondition(reviewer.comments.count == 5)
    var filter = ReviewFilter()
    filter.tool = "Sticky Note"
    filter.page = 1
    filter.query = "Reopened"
    precondition(reviewer.comments.filter { $0.matches(filter) }.count == 1)
    filter.rgb = note.style.rgb
    filter.author = "Anonymous"
    if Attribution.hidden {
      precondition(reviewer.comments.filter { $0.matches(filter) }.count == 1)
    }
    filter.rgb = 0x123456
    precondition(reviewer.comments.filter { $0.matches(filter) }.isEmpty)
    let entry = reviewer.comments.first { $0.type == "Callout" }!
    reviewer.localUndo.groupsByEvent = false
    reviewer.localUndo.beginUndoGrouping()
    reviewer.respond(entry.mark, body: "First reply")
    reviewer.localUndo.endUndoGrouping()
    precondition(Reply.all(reviewer.selected!).count == 1)
    reviewer.localUndo.undo()
    precondition(Reply.all(reviewer.selected!).isEmpty)
    reviewer.localUndo.redo()
    reviewer.localUndo.beginUndoGrouping()
    reviewer.respond(reviewer.selected!, body: "Another reply")
    reviewer.localUndo.endUndoGrouping()
    let saveStart = ContinuousClock.now
    let savedThread = try reviewer.checkedData(original: original)
    print("512-page save and validation", saveStart.duration(to: .now))
    try savedThread.write(to: directory.appendingPathComponent("Review.pdf"), options: .atomic)
    let loadedThread = ReaderSession(try ReaderStorage.decode(savedThread))
    loadedThread.restorePaint()
    let parent = loadedThread.pdf.page(at: 0)!.annotations.first {
      MarkPiece.identity($0)?.1 == .callout
    }!
    precondition(Reply.all(parent).map { $0.body } == ["First reply", "Another reply"])
    if Attribution.hidden {
      precondition(Reply.all(parent).allSatisfy { $0.author == nil } && parent.userName == nil)
    }
    loadedThread.changeReplies(parent, to: Array(Reply.all(parent).suffix(1)))
    let trimmed = try loadedThread.checkedData(original: savedThread)
    let roundTrip = try ReaderStorage.decode(trimmed)
    precondition(roundTrip.page(at: 0)!.annotations.contains { Reply.all($0).count == 1 })
    reviewer.stop()
    loadedThread.stop()
    print(
      "PASS comment indexing, filters, reply undo, standard IRT links, author privacy and reply deletion"
    )
    read.stop()
    drawings.stop()
    let doc = ReaderDocument()
    try doc.read(from: original, ofType: "com.adobe.pdf")
    let duplicate = try doc.data(ofType: "com.adobe.pdf")
    precondition(duplicate == original)
    doc.close()
    print("PASS byte-identical copy, unlock and encryption preservation")
    let flagged = ReaderDocument()
    try flagged.read(
      from: original + Data("\n% /ByteRange test marker\n".utf8), ofType: "com.adobe.pdf")
    precondition(flagged.model?.canMark == false)
    flagged.close()
    do {
      let prefs = UserDefaults.standard
      let domain = UserDefaults.argumentDomain
      let old = prefs.volatileDomain(forName: domain)
      prefs.setVolatileDomain(
        ["hideAuthor": false, "reviewName": "  Reviewer A  "], forName: domain)
      defer { prefs.setVolatileDomain(old, forName: domain) }
      precondition(Attribution.newAuthor == "Reviewer A")
      let source = try Data(contentsOf: directory.appendingPathComponent("Marks.pdf"))
      let sample = ReaderSession(try ReaderStorage.decode(source))
      defer { sample.stop() }
      let page = sample.pdf.page(at: 0)!
      let authored = note.piece(page, text: "Signed with display name")
      sample.commit([], [authored], "Add Note")
      sample.respond(authored.mark, body: "Display name test")
      prefs.setVolatileDomain(["hideAuthor": true, "reviewName": "Reviewer A"], forName: domain)
      precondition(Attribution.newAuthor == nil)
      let result = try ReaderStorage.decode(sample.checkedData(original: source))
      let marks = result.page(at: 0)!.annotations
      let a = marks.first { $0.contents == "Signed with display name" }!
      precondition(a.userName == "Reviewer A" && Reply.all(a).first?.author == "Reviewer A")
      precondition(marks.filter { $0.contents == "Proof" }.count == 4)
    }
    print("PASS signature marker, opt-in attribution, preserved authors and imported annotations")
    let spans = ReaderSession(try ReaderStorage.decode(original))
    let span = spans.pdf.selection(
      from: spans.pdf.page(at: 0)!, atCharacterIndex: 0, to: spans.pdf.page(at: 1)!,
      atCharacterIndex: 8)!
    spans.chooseTool(.underline)
    spans.markSelection(span, using: .underline)
    precondition(
      spans.pdf.page(at: 0)!.annotations.count == 1 && spans.pdf.page(at: 1)!.annotations.count == 1
    )
    spans.stop()
    for _ in 0..<20 {
      weak var closed: ReaderSession?
      try autoreleasepool {
        let reader = ReaderSession(try ReaderStorage.decode(original))
        closed = reader
        reader.stop()
      }
      precondition(closed == nil)
    }
    print("PASS released twenty stopped reader sessions")
    let state = ReaderSession(try ReaderStorage.decode(original))
    state.loadBookmarks(for: nil)
    state.togglePin()
    precondition(state.pins.contains(1))
    state.togglePin()
    precondition(state.pins.isEmpty)
    state.query = "Reading"
    state.refreshSearch()
    state.query = "Page 499"
    state.refreshSearch()
    for _ in 0..<160 where state.searching { try await Task.sleep(for: .milliseconds(50)) }
    precondition(!state.searching && state.total == 1)
    state.closeSearch()
    print("PASS local bookmarks, search supersession and asynchronous match count")
    guard CommandLine.arguments.contains("--window") else {
      state.stop()
      return
    }
    let delegate = MarginApp()
    app.delegate = delegate
    delegate.newTab(nil)
    guard let first = app.windows.compactMap({ $0 as? MarginWindow }).first(where: { $0.isStart })
    else { fatalError("Missing welcome window") }
    first.newWindowForTab(nil)
    guard let second = first.tabGroup?.windows.last as? MarginWindow, second !== first else {
      fatalError("Missing second tab")
    }
    precondition(first.tabGroup?.windows.count == 2 && second.isStart)
    second.moveTabToNewWindow(nil)
    try await Task.sleep(for: .milliseconds(300))
    precondition(second.tabGroup !== first.tabGroup || second.tabGroup == nil)
    second.close()
    first.close()
    print("PASS native new tab, same-window grouping and detach")
    if CommandLine.arguments.contains("--tabs-only") {
      state.stop()
      return
    }
    let host = NSHostingView(rootView: Workspace(state: state))
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView = host
    w.orderBack(nil)
    try await Task.sleep(for: .milliseconds(400))
    host.layoutSubtreeIfNeeded()
    guard let v = state.canvas else { fatalError("No PDF canvas") }
    precondition(v.document?.pageCount == 512)
    print("Canvas", v.bounds, "scale", state.zoom)
    if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])?.write(
        to: directory.appendingPathComponent("Workspace.png"))
    }
    state.changeLayout(.single)
    state.go(410)
    try await Task.sleep(for: .milliseconds(100))
    precondition(state.page == 410 && v.currentPage === state.pdf.page(at: 409))
    state.togglePin()
    precondition(state.pins.contains(410))
    state.togglePin()
    precondition(state.pins.isEmpty)
    state.setZoom(1.5)
    precondition(state.zoom == 150)
    state.changeLayout(.spread)
    precondition(v.displayMode == .twoUp)
    state.changeLayout(.continuous)
    state.fit(width: true)
    precondition(state.atFitWidth)
    state.fit()
    precondition(!state.atFitWidth)
    print("PASS page jump, bookmark, zoom and layouts")
    state.query = "Reading"
    state.refreshSearch()
    state.query = "Page 499"
    state.refreshSearch()
    for _ in 0..<160 where state.searching { try await Task.sleep(for: .milliseconds(50)) }
    print("Search", state.total, state.page, state.searching)
    precondition(!state.searching && state.total == 1 && state.page == 499)
    state.closeSearch()
    precondition(state.total == 0 && !state.searchVisible)
    print("PASS asynchronous search, supersession and navigation")
    state.stop()
    w.close()
  }
}
