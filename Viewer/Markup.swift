import PDFKit
import SwiftUI

enum MarkTool: String, CaseIterable {
  case highlight = "Highlight"
  case underline = "Underline"
  case strike = "Strikethrough"
  case wave = "Squiggly"
  case insert = "Insert Text"
  case replace = "Replace Text"
  case pen = "Pen"
  case marker = "Marker"
  case eraser = "Eraser"
  case textBox = "Text Box"
  case note = "Sticky Note"
  case callout = "Callout"
  var ink: Bool { self == .pen || self == .marker }
  var box: Bool { self == .textBox || self == .callout }
  var drawing: Bool { ink || box || self == .note }
  var key: String {
    switch self {
    case .pen: "p"
    case .marker: "m"
    case .eraser: "e"
    case .textBox: "t"
    case .note: "n"
    case .callout: "c"
    case .highlight: "h"
    case .underline: "u"
    case .strike: "s"
    case .wave: "q"
    case .insert: "i"
    case .replace: "r"
    }
  }
  var subtype: String {
    switch self {
    case .pen, .marker: "Ink"
    case .eraser: ""
    case .textBox, .callout: "FreeText"
    case .note: "Text"
    case .highlight: "Highlight"
    case .underline: "Underline"
    case .strike, .replace: "StrikeOut"
    case .wave: "Squiggly"
    case .insert: "Caret"
    }
  }
  var initial: MarkStyle {
    switch self {
    case .pen: return MarkStyle(rgb: 0x276aee, opacity: 100, width: 2)
    case .marker: return MarkStyle(rgb: 0xffdb28, opacity: 35, width: 14)
    case .note: return MarkStyle(rgb: 0xffd333, opacity: 100, width: 1)
    case .textBox: return MarkStyle(rgb: 0x111111, opacity: 100, width: 1, typography: Typography())
    case .callout:
      return MarkStyle(
        rgb: 0x276aee, opacity: 100, width: 1.5, typography: Typography(background: 95, border: 100)
      )
    default: break
    }
    let index =
      switch self {
      case .highlight: 0
      case .underline: 3
      case .wave: 4
      case .strike, .replace: 2
      case .insert: 5
      default: 0
      }
    return MarkStyle(
      rgb: MarkStyle.palette[index], opacity: self == .highlight ? 46 : 100,
      width: self == .wave ? 0.8 : 1.5)
  }
  var hint: String {
    switch self {
    case .pen: "Drag to draw. Use Move to reposition a stroke."
    case .marker: "Drag over the page to highlight by hand."
    case .note: "Click the page to add a note. Double-click a note to edit it."
    case .textBox: "Click or drag to place a text box. Press ⌘Return to finish."
    case .callout: "Drag from the arrow tip to the text box. Use Move to adjust the handles."
    case .eraser:
      "Click or drag across Margin marks to erase them. Undo restores the whole gesture."
    case .insert: "Click the page to type. Click Done, then drag a corner to resize the text."
    case .replace: "Drag over words to suggest a replacement."
    default: "Drag across text. Hold Option while dragging to select a table column or area."
    }
  }
}

struct MarkStyle: Codable, Equatable {
  static let palette = [
    0xffd333, 0xff903b, 0xec4558, 0x29bf85, 0x3486ef, 0x9855df, 0xff72bb, 0x344155,
  ]
  var rgb: Int
  var opacity: Double
  var width: CGFloat
  var typography: Typography?
  var color: NSColor {
    NSColor(
      srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }
  static func hex(_ color: NSColor) -> Int {
    guard let c = color.usingColorSpace(.sRGB) else { return 0x444444 }
    func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
    return (byte(c.redComponent) << 16) | (byte(c.greenComponent) << 8) | byte(c.blueComponent)
  }
  static func read(_ a: PDFAnnotation) -> MarkStyle {
    if let sketch = Sketch.load(a) { return sketch.style }
    let alpha =
      (a.value(forAnnotationKey: .init(rawValue: "/MarginOpacity")) as? NSNumber)?.doubleValue
      ?? a.color.alphaComponent
    let width =
      (a.value(forAnnotationKey: .init(rawValue: "/MarginWidth")) as? NSNumber)?.doubleValue ?? a
      .border?.lineWidth ?? 1.5
    return MarkStyle(
      rgb: hex(a.color), opacity: min(100, max(0, (alpha * 100).rounded())),
      width: min(6, max(0.5, width)))
  }
}

// Drawing runs on PDFKit's rendering threads. Keep it independent of the UI.
// The same drawing is used by PDFKit to generate normal appearance streams.
final class MarginMark: PDFAnnotation {
  var sketch: Sketch?
  var paint = MarkTool.highlight.initial
  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    context.saveGState()
    defer { context.restoreGState() }
    if let sketch {
      sketch.render(context, text: contents ?? "")
      return
    }
    let r = bounds
    let w = paint.width
    let c = paint.color.cgColor
    context.setAlpha(paint.opacity / 100)
    context.setFillColor(c)
    context.setStrokeColor(c)
    context.setLineWidth(w)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let y = r.minY + max(w / 2, r.height * 0.08)
    switch type {
    case "Highlight":
      context.setBlendMode(.multiply)
      context.fill(r)
      return
    case "Caret":
      context.move(to: CGPoint(x: r.minX + w / 2, y: y))
      context.addLine(to: CGPoint(x: r.midX, y: r.maxY - w / 2))
      context.addLine(to: CGPoint(x: r.maxX - w / 2, y: y))
    case "Squiggly":
      guard r.width < 100000, r.minX.isFinite, r.maxX.isFinite, abs(r.minX) < 1e9 else { return }
      // One small, smooth wave below the letters. End at the selection
      // boundary, even if it ends part way through a period.
      context.setShouldAntialias(true)
      let thickness = min(w, max(0.75, r.height * 0.11))
      let height = max(0.8, min(2.1, r.height * 0.10))
      let period = max(5, min(11, r.height * 0.62))
      let baseline = r.minY + thickness / 2 + height
      let end = r.maxX - thickness / 2
      var x = r.minX + thickness / 2
      guard end > x else { return }
      context.setLineWidth(thickness)
      context.move(to: CGPoint(x: x, y: baseline))
      var direction: CGFloat = 1
      while x < end {
        let length = min(period / 2, end - x)
        let rise = direction * height * min(1, 2 * length / period)
        context.addCurve(
          to: CGPoint(x: x + length, y: baseline),
          control1: CGPoint(x: x + length / 3, y: baseline + rise * 4 / 3),
          control2: CGPoint(x: x + 2 * length / 3, y: baseline + rise * 4 / 3))
        x += length
        direction = -direction
      }
    default:
      let line = type == "StrikeOut" ? r.midY : y
      context.move(to: CGPoint(x: r.minX + w / 2, y: line))
      context.addLine(to: CGPoint(x: r.maxX - w / 2, y: line))
    }
    context.strokePath()
  }
}

struct MarkPiece {
  let page: PDFPage
  let mark: PDFAnnotation
  static func name(_ a: PDFAnnotation) -> String {
    a.value(forAnnotationKey: .name) as? String ?? ""
  }
  static func identity(_ a: PDFAnnotation) -> (String, MarkTool)? {
    let parts = name(a).split(separator: ":")
    guard parts.count == 4, parts[0] == "Margin", UUID(uuidString: String(parts[1])) != nil,
      let tool = MarkTool.allCases.first(where: { $0.key == parts[2] }),
      a.type == tool.subtype || (tool == .replace && a.type == "Caret")
    else { return nil }
    return (String(parts[1]), tool)
  }
  static func build(
    _ page: PDFPage, _ rect: CGRect, _ type: String, _ style: MarkStyle,
    _ name: String, _ text: String?, from old: PDFAnnotation? = nil
  ) -> MarkPiece {
    let a = MarginMark(
      bounds: rect, forType: PDFAnnotationSubtype(rawValue: type), withProperties: nil)
    a.paint = style
    a.color = style.color.withAlphaComponent(style.opacity / 100)
    a.contents = text
    a.modificationDate = Date()
    a.shouldPrint = true
    a.userName = Attribution.newAuthor
    a.setValue(name, forAnnotationKey: .name)
    a.setValue(
      NSNumber(value: style.opacity / 100), forAnnotationKey: .init(rawValue: "/MarginOpacity"))
    a.setValue(
      NSNumber(value: Double(style.width)), forAnnotationKey: .init(rawValue: "/MarginWidth"))
    if type != "Caret" {
      a.quadrilateralPoints =
        old?.quadrilateralPoints
        ?? [
          NSPoint(x: 0, y: rect.height), NSPoint(x: rect.width, y: rect.height), .zero,
          NSPoint(x: rect.width, y: 0),
        ].map { NSValue(point: $0) }
    }
    return MarkPiece(page: page, mark: a)
  }
  static func linkName(_ annotation: PDFAnnotation) -> String { "MarginURL-" + name(annotation) }
  static func isTextLink(_ annotation: PDFAnnotation) -> Bool {
    annotation.type == "Link" && name(annotation).hasPrefix("MarginURL-Margin:")
  }
  func addTextLink() {
    guard let sketch = Sketch.load(mark), sketch.insertedText == true,
      let url = Sketch.webURL(sketch.hyperlink)
    else { return }
    let link = PDFAnnotation(bounds: mark.bounds, forType: .link, withProperties: nil)
    link.action = PDFActionURL(url: url)
    let border = PDFBorder()
    border.lineWidth = 0
    link.border = border
    link.setValue(Self.linkName(mark), forAnnotationKey: .name)
    page.addAnnotation(link)
  }
  static func create(
    _ tool: MarkTool, lines: [(PDFPage, CGRect)], style: MarkStyle, text: String? = nil
  ) -> [MarkPiece] {
    guard let end = lines.last else { return [] }
    let prefix = "Margin:\(UUID().uuidString):\(tool.key):"
    var result = [MarkPiece]()
    if tool != .insert {
      for (page, r) in lines {
        result.append(build(page, r, tool.subtype, style, prefix + String(result.count), text))
      }
    }
    if tool == .replace || tool == .insert {
      let h = min(17, max(10, end.1.height * 0.65))
      let bounds = end.0.bounds(for: .cropBox)
      let x = min(bounds.maxX - 13, max(bounds.minX, end.1.maxX - 6))
      let y = min(bounds.maxY - h, max(bounds.minY, end.1.minY - h * 0.45))
      result.append(
        build(
          end.0, CGRect(x: x, y: y, width: 13, height: h), "Caret", style,
          prefix + String(result.count), text))
    }
    return result
  }
}

@MainActor extension ReaderSession {
  var canMark: Bool { !locked && !pdf.isEncrypted && pdf.allowsCommenting && !signedInput }
  var activeTool: MarkTool? { selected.flatMap { MarkPiece.identity($0)?.1 } ?? tool }
  var editable: Bool { canMark && selected.flatMap { MarkPiece.identity($0) } != nil }
  var currentStyle: MarkStyle {
    if let previewStyle { return previewStyle }
    if let selected, editable { return MarkStyle.read(selected) }
    guard let tool else { return MarkTool.highlight.initial }
    return styles[tool.key] ?? tool.initial
  }
  func selectMode() {
    pausedMode = nil
    moveMode = false
    tool = nil
    selected = nil
    pan = false
    previewStyle = nil
  }
  func enableMove() {
    pausedMode = nil
    guard canMark else { return }
    pan = false
    tool = nil
    moveMode = true
    canvas?.clearSelection()
    canvas?.window?.makeFirstResponder(canvas)
  }
  func chooseTool(_ kind: MarkTool) {
    pausedMode = nil
    moveMode = false
    guard canMark else {
      NSSound.beep()
      return
    }
    selected = nil
    pan = false
    previewStyle = nil
    tool = kind
    inspector = true
    canvas?.window?.makeFirstResponder(canvas)
    if !kind.drawing, kind != .eraser, kind != .insert, let selection = canvas?.currentSelection,
      !(selection.string ?? "").isEmpty
    {
      markSelection(selection, using: kind)
    } else {
      canvas?.clearSelection()
    }
  }
  func markSelection(
    _ selection: PDFSelection, using kind: MarkTool, fallback: (PDFPage, CGRect)? = nil
  ) {
    var lines = [(PDFPage, CGRect)]()
    func append(_ selection: PDFSelection, on page: PDFPage) {
      guard page.document === pdf else { return }
      let r = selection.bounds(for: page).intersection(page.bounds(for: .cropBox))
      if !r.isEmpty && !r.isInfinite && r.width > 0.1 && r.height > 0.1 { lines.append((page, r)) }
    }
    for line in selection.selectionsByLine() {
      for page in line.pages { append(line, on: page) }
    }
    // Recognized tables sometimes expose a valid selection without
    // constituent text lines. Use its bounds, then the drag footprint.
    if lines.isEmpty {
      for page in selection.pages { append(selection, on: page) }
    }
    if lines.isEmpty, let fallback, !fallback.1.isEmpty { lines.append(fallback) }
    guard !lines.isEmpty else {
      NSSound.beep()
      return
    }
    propose(kind, lines: lines)
  }
  func propose(_ kind: MarkTool, lines: [(PDFPage, CGRect)]) {
    let style = currentStyle
    let add: (String?) -> Void = { [weak self] text in
      guard let self else { return }
      let pieces = MarkPiece.create(kind, lines: lines, style: style, text: text)
      commit([], pieces, kind.rawValue)
      canvas?.clearSelection()
    }
    if kind == .replace || kind == .insert {
      prompt(kind, initial: "") { add($0) }
    } else {
      add(nil)
    }
  }
  func prompt(_ kind: MarkTool, initial: String, apply: @escaping @MainActor (String) -> Void) {
    guard let win = canvas?.window else { return }
    let alert = NSAlert()
    let suggestion = kind == .replace || kind == .insert
    alert.messageText = suggestion ? kind.rawValue : "Edit Comment"
    alert.informativeText =
      suggestion
      ? "This suggestion will be saved as a PDF comment. The original text stays intact."
      : "Add a comment to this annotation."
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 26))
    field.stringValue = initial
    field.placeholderString =
      suggestion ? (kind == .replace ? "Replacement text" : "Text to insert") : "Comment"
    alert.accessoryView = field
    alert.addButton(
      withTitle: initial.isEmpty ? (suggestion ? "Add Suggestion" : "Add Comment") : "Update")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = field
    alert.beginSheetModal(for: win) { response in
      let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      if response == .alertFirstButtonReturn && !value.isEmpty { apply(value) }
    }
  }
  func group(_ mark: PDFAnnotation) -> [MarkPiece] {
    guard let identity = MarkPiece.identity(mark) else { return [] }
    if identity.1.drawing, let page = mark.page { return [MarkPiece(page: page, mark: mark)] }
    if let known = groups[identity.0] { return known }
    var pieces = [MarkPiece]()
    for i in 0..<count {
      guard let p = pdf.page(at: i) else { continue }
      for a in p.annotations where MarkPiece.identity(a)?.0 == identity.0 {
        pieces.append(MarkPiece(page: p, mark: a))
      }
    }
    groups[identity.0] = pieces
    return pieces
  }
  func updateStyle(_ new: MarkStyle) {
    previewStyle = nil
    guard let kind = activeTool else { return }
    if let selected, editable {
      guard new != currentStyle else { return }
      restyle(selected, new, selected.contents)
      if !kind.ink || tool != kind { return }
    }
    styles[kind.key] = new
    UserDefaults.standard.set(try? JSONEncoder().encode(styles), forKey: "toolStyles")
  }
  func restyle(_ mark: PDFAnnotation, _ style: MarkStyle, _ text: String?) {
    if var sketch = Sketch.load(mark), let page = mark.page {
      let typeChanged = sketch.style.typography != style.typography
      sketch.style = style
      if typeChanged, let text { sketch = sketch.fittingText(text, on: page) }
      commit(
        [MarkPiece(page: page, mark: mark)],
        [sketch.piece(page, text: text, name: MarkPiece.name(mark))], "Edit " + sketch.kind.rawValue
      )
      return
    }
    let old = group(mark)
    let next = old.map { p in
      MarkPiece.build(
        p.page, p.mark.bounds, p.mark.type ?? "Highlight", style, MarkPiece.name(p.mark), text,
        from: p.mark)
    }
    commit(old, next, "Edit Markup")
  }
  func deleteMark() {
    guard let selected, editable else { return }
    commit(group(selected), [], "Delete Markup")
  }
  func commit(_ old: [MarkPiece], _ next: [MarkPiece], _ title: String) {
    guard canMark, !old.isEmpty || !next.isEmpty else { return }
    for piece in next {
      if let prior = old.first(where: { MarkPiece.name($0.mark) == MarkPiece.name(piece.mark) }) {
        Reply.copy(prior.mark, to: piece.mark)
      }
    }
    swap(old, next, title)
  }
  func swap(_ old: [MarkPiece], _ next: [MarkPiece], _ title: String) {
    let undo = owner?.undoManager ?? localUndo
    undo.registerUndo(withTarget: self) { target in
      MainActor.assumeIsolated { target.swap(next, old, title) }
    }
    undo.setActionName(title)
    for p in old {
      if Sketch.load(p.mark)?.hyperlink != nil {
        for a in p.page.annotations
        where MarkPiece.isTextLink(a) && MarkPiece.name(a) == MarkPiece.linkName(p.mark) {
          p.page.removeAnnotation(a)
        }
      }
      p.page.removeAnnotation(p.mark)
    }
    for p in next {
      p.page.addAnnotation(p.mark)
      p.addTextLink()
    }
    let sets = Dictionary(grouping: next, by: { MarkPiece.identity($0.mark)?.0 ?? "" })
    let changed = Set((old + next).map { ObjectIdentifier($0.mark) })
    let ids = Set(
      (old + next).compactMap { piece -> String? in
        guard let (id, kind) = MarkPiece.identity(piece.mark), !kind.drawing else { return nil }
        return id
      })
    for id in ids {
      let untouched = (groups[id] ?? []).filter { !changed.contains(ObjectIdentifier($0.mark)) }
      groups[id] = untouched + (sets[id] ?? [])
    }
    for piece in old + next {
      changedPages.insert(pdf.index(for: piece.page))
      canvas?.annotationsChanged(on: piece.page)
    }
    selected = tool == .eraser ? nil : next.first?.mark
    previewStyle = nil
    if selected != nil { inspector = true }
    canvas?.documentView?.needsDisplay = true
    canvas?.drawing?.refresh()
    if showComments { indexComments() }
  }
}

@MainActor extension ReaderSession {
  func checkedData(original: Data? = nil) throws -> Data {
    guard canMark else { throw CocoaError(.fileWriteNoPermission) }
    // Serialize an independent document. Saving a live PDFView can contend
    // with background rendering and text recognition.
    let source =
      try original ?? pdf.dataRepresentation() ?? { throw CocoaError(.fileWriteUnknown) }()
    let writer = try ReaderStorage.decode(source)
    guard writer.pageCount == pdf.pageCount, !writer.isEncrypted else {
      throw CocoaError(.fileWriteUnknown)
    }
    var threads = ReplyLinks()
    for i in 0..<pdf.pageCount {
      guard let page = pdf.page(at: i), let target = writer.page(at: i) else {
        throw CocoaError(.fileWriteUnknown)
      }
      if target.rotation != page.rotation { target.rotation = page.rotation }
      for a in target.annotations
      where MarkPiece.identity(a) != nil || Reply.isChild(a) || MarkPiece.isTextLink(a) {
        target.removeAnnotation(a)
      }
      for a in page.annotations where MarkPiece.identity(a) != nil {
        if MarkPiece.identity(a)?.1.drawing == true, Sketch.load(a) == nil {
          throw CocoaError(.fileWriteUnknown)
        }
        let fresh = MarkPiece(page: page, mark: a).duplicate(on: target)
        target.addAnnotation(fresh.mark)
        fresh.addTextLink()
        threads.add(fresh.mark, page: target, number: i + 1)
      }
    }
    guard let output = writer.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
    let bytes = try threads.connect(output)
    guard let loaded = PDFDocument(data: bytes),
      loaded.pageCount == pdf.pageCount, !loaded.isEncrypted
    else { throw CocoaError(.fileWriteUnknown) }
    guard let provider = CGDataProvider(data: bytes as CFData), let raw = CGPDFDocument(provider)
    else { throw CocoaError(.fileWriteUnknown) }
    try threads.verify(raw)
    // Reject silent loss of annotation types, identifiers, contents or appearances.
    for i in 0..<pdf.pageCount {
      guard let before = pdf.page(at: i), let after = loaded.page(at: i),
        before.rotation == after.rotation
      else {
        throw CocoaError(.fileWriteUnknown)
      }
      // PDFKit can materialize transient popup windows for sticky notes.
      // Their contents live on the parent Text annotation.
      let expected = before.annotations.filter { $0.type != "Popup" && !Reply.isChild($0) }
      let actual = after.annotations.filter { $0.type != "Popup" && !Reply.isChild($0) }
      guard expected.map({ $0.type ?? "" }).sorted() == actual.map({ $0.type ?? "" }).sorted()
      else {
        throw CocoaError(.fileWriteUnknown)
      }
      let appearances = Self.appearanceNames(raw.page(at: i + 1))
      let index = Dictionary(grouping: actual, by: MarkPiece.name)
      for a in expected where MarkPiece.identity(a) != nil {
        guard let b = index[MarkPiece.name(a)]?.first, b.type == a.type,
          (b.contents ?? "") == (a.contents ?? ""),
          Sketch.load(a) == Sketch.load(b), Reply.all(a) == Reply.all(b),
          (a.userName ?? "") == (b.userName ?? ""),
          appearances.contains(MarkPiece.name(a))
        else {
          throw CocoaError(.fileWriteUnknown)
        }
      }
    }
    return bytes
  }
}

@MainActor extension ReaderSession {
  // PDFKit can report hasAppearanceStream=false for parsed standard markup
  // despite a valid /AP dictionary. Check the actual PDF objects instead.
  static func appearanceNames(_ page: CGPDFPage?) -> Set<String> {
    var array: CGPDFArrayRef?
    guard let dict = page?.dictionary, CGPDFDictionaryGetArray(dict, "Annots", &array), let array
    else { return [] }
    var names = Set<String>()
    for i in 0..<CGPDFArrayGetCount(array) {
      var item: CGPDFDictionaryRef?
      var ap: CGPDFDictionaryRef?
      var name: CGPDFStringRef?
      var stream: CGPDFStreamRef?
      var length: CGPDFInteger = 0
      guard CGPDFArrayGetDictionary(array, i, &item), let item,
        CGPDFDictionaryGetString(item, "NM", &name), let name,
        let value = CGPDFStringCopyTextString(name) as String?,
        value.hasPrefix("Margin:"), CGPDFDictionaryGetDictionary(item, "AP", &ap), let ap,
        CGPDFDictionaryGetStream(ap, "N", &stream), let stream,
        let params = CGPDFStreamGetDictionary(stream),
        CGPDFDictionaryGetInteger(params, "Length", &length), length > 0
      else { continue }
      names.insert(value)
    }
    return names
  }
}

@MainActor extension ReaderSession {
  // Restore the custom drawing implementation when PDFKit interprets a
  // standard markup subtype using its own fixed color or stroke thickness.
  func restorePaint() {
    guard canMark else { return }
    for i in 0..<count {
      guard let page = pdf.page(at: i) else { continue }
      for child in page.annotations where Reply.isChild(child) { page.removeAnnotation(child) }
      for a in page.annotations where MarkPiece.identity(a) != nil && !(a is MarginMark) {
        let b = a.bounds
        guard let type = a.type, b.width > 0, b.height > 0, b.width < 100000, b.height < 100000,
          b.minX.isFinite, b.minY.isFinite, abs(b.minX) < 1e9, abs(b.minY) < 1e9,
          a.value(forAnnotationKey: .init(rawValue: "/MarginOpacity")) != nil
        else { continue }
        if MarkPiece.identity(a)?.1.drawing == true {
          guard let sketch = Sketch.load(a) else { continue }
          let replacement = sketch.piece(page, text: a.contents, name: MarkPiece.name(a))
          Reply.copy(a, to: replacement.mark)
          replacement.mark.modificationDate = a.modificationDate
          page.removeAnnotation(a)
          page.addAnnotation(replacement.mark)
          continue
        }
        let copy = MarkPiece.build(
          page, b, type, MarkStyle.read(a), MarkPiece.name(a), a.contents, from: a)
        Reply.copy(a, to: copy.mark)
        copy.mark.modificationDate = a.modificationDate
        page.removeAnnotation(a)
        page.addAnnotation(copy.mark)
      }
    }
  }
}
