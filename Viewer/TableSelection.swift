import PDFKit

/// Use glyph positions for row and column drags. The order of PDF content
/// streams in a table can be completely different from visual reading order.
@MainActor final class TextDrag {
  let page: PDFPage
  let anchor: CGPoint
  let tool: MarkTool?
  let rectangular: Bool
  init(_ page: PDFPage, _ anchor: CGPoint, _ tool: MarkTool?, rectangular: Bool = false) {
    self.page = page
    self.anchor = anchor
    self.tool = tool
    self.rectangular = rectangular
  }
  func selection(to end: PDFPage, at p: CGPoint) -> PDFSelection? {
    guard let pdf = page.document else { return nil }
    let box = CGRect(
      x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(anchor.x - p.x),
      height: abs(anchor.y - p.y))
    let horizontal = box.width > 1 && box.height <= max(5, min(11, box.width * 0.09))
    if page === end && (horizontal || rectangular), page.rotation % 180 == 0 {
      // PDFKit indexes characterBounds without synthetic line breaks, but
      // selection(for: NSRange) includes them. Keep the operation entirely
      // in page space to avoid shifting every row by its line number.
      let region = box.insetBy(dx: 0, dy: rectangular ? -0.5 : -max(2, 4 - box.height / 2))
      if let selection = page.selection(for: region),
        !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      {
        return selection
      }
      if rectangular { return nil }
    }
    return pdf.selection(from: page, at: anchor, to: end, at: p)
  }
  func manualMark(at point: CGPoint) -> CGRect? {
    guard let tool, [.highlight, .underline, .strike, .wave].contains(tool),
      abs(point.x - anchor.x) > 3
    else { return nil }
    let h = abs(point.y - anchor.y)
    let height = h < 5 ? 12 : h
    return CGRect(
      x: min(point.x, anchor.x), y: (point.y + anchor.y - height) / 2,
      width: abs(point.x - anchor.x), height: height
    ).intersection(page.bounds(for: .cropBox))
  }
}

@MainActor struct MarkDrag {
  let page: PDFPage
  let start: CGPoint
  let pieces: [MarkPiece]
  init?(_ a: PDFAnnotation, state: ReaderSession, at start: CGPoint) {
    guard state.moveMode, state.canMark, let page = a.page, let (_, tool) = MarkPiece.identity(a),
      !tool.drawing
    else { return nil }
    self.page = page
    self.start = start
    pieces = state.group(a).filter { $0.page === page }
    if pieces.isEmpty { return nil }
  }
  func translated(_ p: CGPoint) -> [CGRect] {
    let all = pieces.reduce(CGRect.null) { $0.union($1.mark.bounds) }
    let target = all.offsetBy(dx: p.x - start.x, dy: p.y - start.y).within(
      page.bounds(for: .cropBox))
    return pieces.map {
      $0.mark.bounds.offsetBy(dx: target.minX - all.minX, dy: target.minY - all.minY)
    }
  }
  func commit(_ p: CGPoint, state: ReaderSession) {
    guard state.moveMode, start.distance(p) > 1 else { return }
    let next = zip(pieces, translated(p)).map { piece, r in
      let a = piece.mark
      return MarkPiece.build(
        page, r, a.type ?? "Highlight", MarkStyle.read(a), MarkPiece.name(a), a.contents, from: a)
    }
    state.commit(pieces, next, "Move Annotation")
  }
}
