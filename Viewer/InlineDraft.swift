import AppKit
import PDFKit

@MainActor final class InlineDraft: NSView {
  let sketch: Sketch
  let page: PDFPage
  let input = NSTextView()
  let scroll = NSScrollView()
  let titleLabel = NSTextField(labelWithString: "")
  let apply = NSButton()
  let cancel = NSButton()
  weak var reader: ReaderView?
  var completion: ((String?) -> Void)?
  init(_ sketch: Sketch, page: PDFPage, old: PDFAnnotation?) {
    self.sketch = sketch
    self.page = page
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.borderWidth = 1.4
    layer?.borderColor = NSColor.systemIndigo.cgColor
    layer?.backgroundColor = NSColor.white.cgColor
    titleLabel.stringValue = sketch.kind.rawValue
    titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
    titleLabel.textColor = .darkGray
    addSubview(titleLabel)
    input.isRichText = false
    input.allowsUndo = true
    input.isAutomaticQuoteSubstitutionEnabled = false
    input.isAutomaticDashSubstitutionEnabled = false
    input.isVerticallyResizable = true
    input.isHorizontallyResizable = false
    input.textContainer?.widthTracksTextView = true
    input.textContainerInset = NSSize(width: 2, height: 5)
    input.backgroundColor =
      sketch.kind == .note ? NSColor(srgbRed: 1, green: 0.97, blue: 0.77, alpha: 1) : .white
    input.textColor = .black
    input.insertionPointColor = .black
    input.string = old?.contents ?? ""
    input.setAccessibilityLabel(sketch.kind.rawValue + " contents")
    scroll.documentView = input
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    addSubview(scroll)
    for button in [apply, cancel] {
      button.target = self
      button.controlSize = .small
      button.bezelStyle = .rounded
      addSubview(button)
    }
    apply.title = "Done"
    apply.action = #selector(done)
    apply.contentTintColor = .systemIndigo
    apply.toolTip = "Save text (⌘Return)"
    cancel.title = "Cancel"
    cancel.action = #selector(discard)
    cancel.toolTip = "Cancel (Esc)"
  }
  required init?(coder: NSCoder) { fatalError() }
  func present(in view: ReaderView, completion: @escaping (String?) -> Void) {
    reader = view
    self.completion = completion
    view.addSubview(self, positioned: .above, relativeTo: nil)
    reposition()
    let t = sketch.style.typography ?? Typography()
    input.font = NSFont(
      name: t.family, size: sketch.kind == .note ? 14 : min(48, max(11, t.size * view.scaleFactor)))
    if sketch.insertedText == true {
      input.textColor = sketch.style.color
      titleLabel.stringValue = "Insert Text"
      scroll.drawsBackground = false
      input.drawsBackground = false
      layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
    }
    input.alignment = t.align
    view.window?.makeFirstResponder(input)
    input.setSelectedRange(NSRange(location: input.string.utf16.count, length: 0))
  }
  func reposition() {
    guard let reader else { return }
    let r = reader.convert(sketch.frame, from: page)
    let w = min(reader.bounds.width - 12, sketch.kind == .note ? 275 : max(230, r.width))
    let h = min(reader.bounds.height - 12, sketch.kind == .note ? 160 : max(106, r.height + 34))
    let x = sketch.kind == .note ? r.maxX + 5 : r.minX
    let y = reader.isFlipped ? r.minY : r.maxY - h
    frame = CGRect(x: x, y: y, width: w, height: h).within(reader.bounds.insetBy(dx: 6, dy: 6))
    scroll.frame = CGRect(x: 2, y: 31, width: w - 4, height: h - 33)
    input.frame.size = scroll.contentSize
    titleLabel.frame = CGRect(x: 10, y: 7, width: w - 151, height: 16)
    cancel.frame = CGRect(x: w - 137, y: 4, width: 68, height: 23)
    apply.frame = CGRect(x: w - 70, y: 4, width: 64, height: 23)
  }
  @objc func done() {
    finish(input.string.trimmingCharacters(in: .whitespacesAndNewlines))
  }
  @objc func discard() { finish(nil) }
  private func finish(_ value: String?) {
    let callback = completion
    completion = nil
    removeFromSuperview()
    callback?(value)
  }
}

@MainActor final class InsertTextBar: NSView {
  weak var reader: ReaderView?
  let well = NSColorWell()
  var selected: PDFAnnotation? { reader?.session?.selected }
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.borderWidth = 1
    layer?.borderColor = NSColor.separatorColor.cgColor
    let commands: [(String, String, Selector)] = [
      ("pencil", "Edit Text", #selector(edit)), ("link", "Edit Link", #selector(link)),
      ("trash", "Delete Text", #selector(removeText)),
    ]
    for (index, item) in commands.enumerated() {
      let button = NSButton(
        image: NSImage(systemSymbolName: item.0, accessibilityDescription: item.1)!, target: self,
        action: item.2)
      button.frame = NSRect(x: [4, 70, 103][index], y: 3, width: 32, height: 26)
      button.bezelStyle = .accessoryBarAction
      button.toolTip = item.1
      button.setAccessibilityLabel(item.1)
      addSubview(button)
    }
    well.frame = NSRect(x: 38, y: 5, width: 29, height: 22)
    well.colorWellStyle = .minimal
    well.target = self
    well.action = #selector(color)
    well.setAccessibilityLabel("Text Color")
    addSubview(well)
  }
  required init?(coder: NSCoder) { fatalError() }
  func refresh() {
    guard let reader, let state = reader.session, state.editable,
      state.tool == .insert || state.moveMode,
      reader.drawing?.draft == nil, let mark = selected, let page = mark.page,
      let s = Sketch.load(mark), s.insertedText == true
    else {
      isHidden = true
      return
    }
    let rect = reader.convert(s.frame, from: page)
    guard reader.visibleRect.intersects(rect) else {
      isHidden = true
      return
    }
    isHidden = false
    layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    let below = reader.isFlipped ? rect.maxY + 8 : rect.minY - 40
    let above = reader.isFlipped ? rect.minY - 40 : rect.maxY + 8
    let area = reader.visibleRect
    frame = NSRect(
      x: rect.midX - 70, y: below >= area.minY && below + 32 <= area.maxY ? below : above,
      width: 140, height: 32
    ).within(area)
    if MarkStyle.hex(well.color) != s.style.rgb { well.color = s.style.color }
  }
  @objc func edit() { if let selected { reader?.session?.editDrawing(selected) } }
  @objc func removeText() { reader?.session?.deleteMark() }
  @objc func color() {
    guard let state = reader?.session, selected != nil else { return }
    var style = state.currentStyle
    style.rgb = MarkStyle.hex(well.color)
    state.updateStyle(style)
  }
  @objc func link() {
    guard let state = reader?.session, let window, let mark = selected, let page = mark.page,
      var sketch = Sketch.load(mark)
    else { return }
    let alert = NSAlert()
    alert.messageText = "Link to a website"
    alert.informativeText = "Enter a web address, or clear it to remove the link."
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 310, height: 25))
    field.placeholderString = "https://example.com"
    field.stringValue = sketch.hyperlink ?? ""
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    alert.addButton(withTitle: "Apply")
    alert.addButton(withTitle: "Cancel")
    alert.beginSheetModal(for: window) { response in
      guard response == .alertFirstButtonReturn, mark.page === page else { return }
      let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      let address = value.contains(":") ? value : "https://" + value
      guard value.isEmpty || Sketch.webURL(address) != nil else {
        let message = NSAlert()
        message.messageText = "Enter a valid HTTP or HTTPS address."
        message.beginSheetModal(for: window)
        return
      }
      sketch.hyperlink = value.isEmpty ? nil : address
      state.commit(
        [MarkPiece(page: page, mark: mark)],
        [sketch.piece(page, text: mark.contents, name: MarkPiece.name(mark))], "Edit Link")
    }
  }
}
