import AppKit
import PDFKit

final class ProofMark: PDFAnnotation {
  override func draw(with box: PDFDisplayBox, in context: CGContext) {
    context.saveGState()
    defer { context.restoreGState() }
    context.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.setLineWidth(1.5)
    context.move(to: bounds.origin)
    if type?.contains("Caret") == true {
      context.addLine(to: CGPoint(x: bounds.midX, y: bounds.maxY))
      context.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY))
    } else {
      for i in 1...30 {
        context.addLine(
          to: CGPoint(x: bounds.minX + CGFloat(i) * 3, y: bounds.minY + (i % 2 == 0 ? 1 : 4)))
      }
    }
    context.strokePath()
  }
}

func inspect(_ data: Data) {
  guard let provider = CGDataProvider(data: data as CFData), let pdf = CGPDFDocument(provider),
    let page = pdf.page(at: 1), let dict = page.dictionary
  else { fatalError("No page") }
  var list: CGPDFArrayRef?
  guard CGPDFDictionaryGetArray(dict, "Annots", &list), let list else {
    print("Missing Annots")
    return
  }
  precondition(CGPDFArrayGetCount(list) == 4)
  var found = Set<String>()
  for i in 0..<CGPDFArrayGetCount(list) {
    var entry: CGPDFDictionaryRef?
    var name: UnsafePointer<CChar>?
    var ap: CGPDFDictionaryRef?
    var stream: CGPDFStreamRef?
    guard CGPDFArrayGetDictionary(list, i, &entry), let entry,
      CGPDFDictionaryGetName(entry, "Subtype", &name), let name
    else { continue }
    let normal =
      CGPDFDictionaryGetDictionary(entry, "AP", &ap) && CGPDFDictionaryGetStream(ap!, "N", &stream)
    var length = 0
    var format = CGPDFDataFormat.raw
    if let stream, let bytes = CGPDFStreamCopyData(stream, &format) {
      length = CFDataGetLength(bytes)
    }
    precondition(normal && length > 0)
    found.insert(String(cString: name))
    print("Subtype", String(cString: name), "normal AP", normal, "bytes", length)
  }
  precondition(found == ["Squiggly", "Caret", "Ink", "Highlight"])
}

@main struct Probe {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    let base = NSMutableData()
    var rect = CGRect(x: 0, y: 0, width: 612, height: 792)
    let ctx = CGContext(consumer: CGDataConsumer(data: base)!, mediaBox: &rect, nil)!
    for i in 1...512 {
      ctx.beginPDFPage(nil)
      let text = NSAttributedString(
        string: "Margin    /    Reading test    /    Page \(i)",
        attributes: [.font: NSFont.systemFont(ofSize: 24, weight: .semibold)])
      ctx.textPosition = CGPoint(x: 45, y: 711)
      CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
      ctx.endPDFPage()
    }
    ctx.closePDF()
    let pdf = PDFDocument(data: base as Data)!
    precondition(pdf.pageCount == 512)
    let page = pdf.page(at: 0)!
    for (i, sub) in ["Squiggly", "Caret", "Ink", "Highlight"].enumerated() {
      let b = CGRect(x: 50, y: 620 - i * 55, width: i == 1 ? 12 : 92, height: 16)
      let a = ProofMark(
        bounds: b, forType: PDFAnnotationSubtype(rawValue: sub), withProperties: nil)
      a.contents = "Proof"
      if i == 0 || i == 3 {
        a.quadrilateralPoints = [
          CGPoint(x: 0, y: 16), CGPoint(x: 92, y: 16), CGPoint(x: 0, y: 0), .init(x: 92, y: 0),
        ].map { NSValue(point: $0) }
      }
      if i == 2 {
        let path = NSBezierPath()
        path.move(to: .zero)
        path.line(to: CGPoint(x: 90, y: 5))
        a.add(path)
      }
      page.addAnnotation(a)
    }
    let data = pdf.dataRepresentation()!
    let reopened = PDFDocument(data: data)!
    precondition(reopened.pageCount == 512)
    print(
      "Reopened", reopened.pageCount, "pages",
      reopened.page(at: 0)!.annotations.compactMap { $0.type })
    inspect(data)
    let locked = pdf.dataRepresentation(options: [
      kCGPDFContextUserPassword as String: "test-only",
      kCGPDFContextOwnerPassword as String: "different-test",
    ])!
    let encrypted = PDFDocument(data: locked)!
    precondition(
      encrypted.isEncrypted && encrypted.isLocked && !encrypted.unlock(withPassword: "wrong")
        && encrypted.unlock(withPassword: "test-only"))
    print(
      "Locked, incorrect password rejected, unlocked. Plain PDFKit resave encrypted:",
      encrypted.dataRepresentation().flatMap { PDFDocument(data: $0) }?.isEncrypted as Any)
    if CommandLine.arguments.count == 2 {
      let dir = URL(fileURLWithPath: CommandLine.arguments[1])
      try (base as Data).write(to: dir.appendingPathComponent("Reading.pdf"), options: .atomic)
      try data.write(to: dir.appendingPathComponent("Marks.pdf"), options: .atomic)
      try locked.write(to: dir.appendingPathComponent("Locked.pdf"), options: .atomic)
    }
  }
}
