import AppKit
import CoreText
import PDFKit

struct Typography: Codable, Equatable {
  var family = "Helvetica"
  var size: CGFloat = 14
  var alignment = 0
  var background: Double = 0
  var border: Double = 0
  var fill = 0xffffff
  var font: NSFont { NSFont(name: family, size: size) ?? .systemFont(ofSize: size) }
  var align: NSTextAlignment { alignment == 1 ? .center : alignment == 2 ? .right : .left }
}

extension CGPoint {
  func moved(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: self.x + x, y: self.y + y) }
  func distance(_ other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
  func mid(_ other: CGPoint) -> CGPoint { CGPoint(x: (x + other.x) / 2, y: (y + other.y) / 2) }
  func limited(_ box: CGRect) -> CGPoint {
    CGPoint(x: min(box.maxX, max(box.minX, x)), y: min(box.maxY, max(box.minY, y)))
  }
  func segment(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x
    let dy = b.y - a.y
    let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / max(0.0001, dx * dx + dy * dy)))
    return distance(a.moved(t * dx, t * dy))
  }
}
extension CGRect {
  var corner: CGPoint { CGPoint(x: maxX, y: minY) }
  var centerPoint: CGPoint { CGPoint(x: midX, y: midY) }
  func within(_ b: CGRect) -> CGRect {
    let w = min(width, b.width)
    let h = min(height, b.height)
    return CGRect(
      x: max(b.minX, min(minX, b.maxX - w)), y: max(b.minY, min(minY, b.maxY - h)), width: w,
      height: h)
  }
}

struct Sketch: Codable, Equatable {
  var code: String
  var style: MarkStyle
  var frame: CGRect
  var points: [CGPoint] = []
  var weights: [CGFloat] = []
  var tip: CGPoint?
  var bend: CGPoint?
  var insertedText: Bool?
  var hyperlink: String?
  var textCorners: [CGPoint] {
    [
      CGPoint(x: frame.minX, y: frame.minY), frame.corner,
      CGPoint(x: frame.minX, y: frame.maxY), CGPoint(x: frame.maxX, y: frame.maxY),
    ]
  }
  static func webURL(_ value: String?) -> URL? {
    guard let value, let url = URL(string: value),
      ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false
    else { return nil }
    return url
  }
  func fittingText(_ text: String, on page: PDFPage) -> Sketch {
    guard insertedText == true else { return self }
    var result = self
    let bounds = page.bounds(for: .cropBox)
    var type = style.typography ?? Typography()
    let original = type.size
    while true {
      let string = NSAttributedString(string: text, attributes: [.font: type.font])
      let setter = CTFramesetterCreateWithAttributedString(string)
      let padding = type.size * 0.4
      let limit = max(1, bounds.width - 2 * padding)
      let natural = CTFramesetterSuggestFrameSizeWithConstraints(
        setter, CFRange(), nil, CGSize(width: limit, height: 1e6), nil)
      let size = CGSize(
        width: min(bounds.width, max(22, ceil(natural.width) + 2 * padding + 1)),
        height: ceil(natural.height) + 2 * padding + 2)
      if size.height <= bounds.height || type.size <= 4 {
        result.frame = CGRect(
          x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height
        ).within(bounds)
        result.style.typography = type
        return result
      }
      type.size = max(4, type.size - max(1, original / 10))
    }
  }
  var kind: MarkTool { MarkTool.allCases.first { $0.key == code } ?? .pen }
  var anchor: CGPoint {
    let left = (bend ?? tip ?? frame.centerPoint).x < frame.midX
    return CGPoint(x: left ? frame.minX : frame.maxX, y: frame.midY)
  }
  var elbow: CGPoint { bend ?? anchor.moved((tip?.x ?? 0) < frame.midX ? -18 : 18, 0) }
  var bounds: CGRect {
    if kind.ink { return frame.insetBy(dx: -style.width, dy: -style.width) }
    if let tip {
      return frame.union(CGRect(origin: tip, size: .zero)).union(CGRect(origin: elbow, size: .zero))
        .insetBy(dx: -9, dy: -9)
    }
    return frame
  }
  static func stroke(
    _ tool: MarkTool, _ style: MarkStyle, _ points: [CGPoint], _ weights: [CGFloat]
  ) -> Sketch {
    let start = points.first ?? .zero
    let frame = points.reduce(CGRect(origin: start, size: CGSize(width: 0.01, height: 0.01))) {
      $0.union(CGRect(origin: $1, size: .zero))
    }
    return Sketch(code: tool.key, style: style, frame: frame, points: points, weights: weights)
  }
  static let key = PDFAnnotationKey(rawValue: "/MarginDrawing")
  static func load(_ a: PDFAnnotation) -> Sketch? {
    if let m = a as? MarginMark { return m.sketch }
    guard let raw = a.value(forAnnotationKey: key) as? String, raw.utf8.count < 16_000_000,
      let data = Data(base64Encoded: raw),
      let s = try? JSONDecoder().decode(Sketch.self, from: data),
      let id = MarkPiece.identity(a), id.1.drawing, id.1.key == s.code, s.frame.width > 0,
      s.frame.height > 0,
      s.frame.width < 100000, s.frame.height < 100000, abs(s.frame.minX) < 1e8,
      abs(s.frame.minY) < 1e8,
      s.style.width >= 0.1, s.style.width <= 80, (0...100).contains(s.style.opacity),
      s.kind.ink == !s.points.isEmpty, s.points.count <= 150000, s.weights.count == s.points.count,
      s.weights.allSatisfy({ $0 >= 0.1 && $0 <= 2 }),
      s.points.allSatisfy({ abs($0.x) < 1e8 && abs($0.y) < 1e8 }),
      (s.kind == .callout) == (s.tip != nil),
      [s.tip, s.bend].compactMap({ $0 }).allSatisfy({ abs($0.x) < 1e8 && abs($0.y) < 1e8 })
    else { return nil }
    if let t = s.style.typography, !(4...200).contains(t.size) { return nil }
    return s
  }
  func piece(_ page: PDFPage, text: String?, name: String? = nil) -> MarkPiece {
    let a = MarginMark(bounds: bounds, forType: .init(rawValue: kind.subtype), withProperties: nil)
    a.sketch = self
    a.paint = style
    a.contents = text
    a.userName = Attribution.newAuthor
    a.modificationDate = Date()
    a.shouldPrint = true
    a.color = style.color.withAlphaComponent(style.opacity / 100)
    a.setValue(name ?? "Margin:\(UUID().uuidString):\(code):0", forAnnotationKey: .name)
    a.setValue(
      NSNumber(value: style.opacity / 100), forAnnotationKey: .init(rawValue: "/MarginOpacity"))
    if let data = try? JSONEncoder().encode(self) {
      a.setValue(data.base64EncodedString(), forAnnotationKey: Self.key)
    }
    if kind.ink {
      let border = PDFBorder()
      border.lineWidth = style.width
      a.border = border
      let path = NSBezierPath()
      for (i, p) in points.enumerated() {
        let local = p.moved(-bounds.minX, -bounds.minY)
        if i == 0 { path.move(to: local) } else { path.line(to: local) }
      }
      if points.count == 1 { path.line(to: path.currentPoint.moved(0.01, 0)) }
      a.add(path)
    } else if kind == .note {
      a.iconType = .note
    } else {
      let t = style.typography ?? Typography()
      a.font = t.font
      a.fontColor = style.color
      a.alignment = t.align
      let border = PDFBorder()
      border.lineWidth = t.border > 0 ? 1 : 0
      a.border = border
      if let tip {
        let coords = [tip.x, tip.y, elbow.x, elbow.y, anchor.x, anchor.y].map {
          NSNumber(value: Double($0))
        }
        a.setValue(coords, forAnnotationKey: .init(rawValue: "/CL"))
        a.setValue("FreeTextCallout", forAnnotationKey: .init(rawValue: "/IT"))
        let offsets = [
          frame.minX - bounds.minX, frame.minY - bounds.minY, bounds.maxX - frame.maxX,
          bounds.maxY - frame.maxY,
        ]
        a.setValue(
          offsets.map { NSNumber(value: Double($0)) }, forAnnotationKey: .init(rawValue: "/RD"))
      }
    }
    return MarkPiece(page: page, mark: a)
  }

  func render(_ c: CGContext, text: String, screenText: Bool = false) {
    c.saveGState()
    defer { c.restoreGState() }
    c.setLineJoin(.round)
    c.setLineCap(.round)
    c.setStrokeColor(style.color.cgColor)
    c.setFillColor(style.color.cgColor)
    c.setAlpha(style.opacity / 100)
    if kind.ink {
      if kind == .marker { c.setBlendMode(.multiply) }
      drawInk(c)
    } else if kind == .note {
      let r = frame.insetBy(dx: 1, dy: 1)
      let fold = min(r.width, r.height) * 0.32
      let path = CGMutablePath()
      path.move(to: CGPoint(x: r.minX, y: r.maxY))
      path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
      path.addLine(to: CGPoint(x: r.maxX, y: r.minY + fold))
      path.addLine(to: CGPoint(x: r.maxX - fold, y: r.minY))
      path.addLine(to: CGPoint(x: r.minX, y: r.minY))
      path.closeSubpath()
      c.addPath(path)
      c.setLineWidth(0.6)
      c.setStrokeColor(CGColor(gray: 0, alpha: 0.32))
      c.drawPath(using: .fillStroke)
      c.setFillColor(CGColor(gray: 0, alpha: 0.24))
      c.fill(CGRect(x: r.maxX - fold, y: r.minY + fold, width: fold, height: 0.9))
      c.fill(CGRect(x: r.maxX - fold, y: r.minY, width: 0.9, height: fold))
      for n in 0...1 {
        c.fill(
          CGRect(
            x: r.minX + 0.18 * r.width, y: r.maxY - r.height * (0.32 + 0.18 * CGFloat(n)),
            width: r.width * (n == 0 ? 0.64 : 0.4), height: 1.3))
      }
    } else {
      if let tip {
        c.setLineWidth(style.width)
        c.move(to: anchor)
        c.addLine(to: elbow)
        c.addLine(to: tip)
        let angle = atan2(elbow.y - tip.y, elbow.x - tip.x)
        for offset in [-0.48, 0.48] {
          c.move(to: tip)
          c.addLine(to: tip.moved(7 * cos(angle + offset), 7 * sin(angle + offset)))
        }
        c.strokePath()
      }
      let t = style.typography ?? Typography()
      let fill = MarkStyle(rgb: t.fill, opacity: 100, width: 1)
      c.setAlpha(t.background / 100)
      c.setFillColor(fill.color.cgColor)
      c.fill(frame)
      c.setAlpha(t.border / 100)
      c.setLineWidth(1)
      c.stroke(frame.insetBy(dx: 0.5, dy: 0.5))
      c.setAlpha(style.opacity / 100)
      let format = NSMutableParagraphStyle()
      format.alignment = t.align
      format.lineBreakMode = .byWordWrapping
      let string = NSAttributedString(
        string: text,
        attributes: [.font: t.font, .foregroundColor: style.color, .paragraphStyle: format])
      let setter = CTFramesetterCreateWithAttributedString(string)
      c.textMatrix = .identity
      let area =
        insertedText == true
        ? frame.insetBy(dx: t.size * 0.4, dy: t.size * 0.4) : frame.insetBy(dx: 6, dy: 5)
      guard area.width > 0, area.height > 0 else { return }
      c.clip(to: area)
      let layout = CTFramesetterCreateFrame(
        setter, CFRange(), CGPath(rect: area, transform: nil), nil)
      if screenText {
        c.setAllowsAntialiasing(true)
        c.setShouldAntialias(true)
        c.setAllowsFontSubpixelPositioning(true)
        c.setShouldSubpixelPositionFonts(true)
        CTFrameDraw(layout, c)
        return
      }
      // PDFKit can omit /Length on font subsets in custom annotation
      // appearances. Keep the editable string in /Contents and draw its
      // shaped outlines so readers need no embedded font to show the mark.
      c.setFillColor(style.color.cgColor)
      let lines = CTFrameGetLines(layout) as! [CTLine]
      guard !lines.isEmpty else { return }
      var origins = [CGPoint](repeating: .zero, count: lines.count)
      CTFrameGetLineOrigins(layout, CFRange(), &origins)
      for (line, origin) in zip(lines, origins) {
        let baseline = origin.moved(area.minX, area.minY)
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
          let n = CTRunGetGlyphCount(run)
          guard n > 0 else { continue }
          let attributes = CTRunGetAttributes(run) as NSDictionary
          guard let value = attributes[kCTFontAttributeName] else { continue }
          let font = value as! CTFont
          var glyphs = [CGGlyph](repeating: 0, count: n)
          var offsets = [CGPoint](repeating: .zero, count: n)
          CTRunGetGlyphs(run, CFRange(), &glyphs)
          CTRunGetPositions(run, CFRange(), &offsets)
          for i in 0..<n {
            var transform = CGAffineTransform(
              translationX: baseline.x + offsets[i].x, y: baseline.y + offsets[i].y)
            if let path = CTFontCreatePathForGlyph(font, glyphs[i], &transform) {
              c.addPath(path)
              c.fillPath()
            } else if CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) {
              c.saveGState()
              c.textPosition = baseline
              CTRunDraw(run, c, CFRange(location: i, length: 1))
              c.restoreGState()
            }
          }
        }
      }

    }
  }
  func drawInk(_ c: CGContext) {
    guard let first = points.first else { return }
    let w = style.width
    if points.count == 1 || frame.width + frame.height < 0.1 {
      c.fillEllipse(in: CGRect(x: first.x - w / 2, y: first.y - w / 2, width: w, height: w))
      return
    }
    let variable = kind == .pen && weights.contains { $0 != 1 }
    c.setLineWidth(w)
    // A transparency layer can turn into a dangling Form XObject in
    // PDFKit's saved appearance. Fill a single union of pen segments so
    // overlapping joins also have the same alpha as the rest of the line.
    let outline = CGMutablePath()
    var start = first
    if !variable { c.move(to: first) }
    for i in 1..<points.count {
      let end = i == points.count - 1 ? points[i] : points[i - 1].mid(points[i])
      if variable {
        let segment = CGMutablePath()
        segment.move(to: start)
        segment.addQuadCurve(to: end, control: points[i - 1])
        let width = w * (weights[i - 1] + weights[i]) / 2
        outline.addPath(
          segment.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1))
      } else {
        c.addQuadCurve(to: end, control: points[i - 1])
      }
      start = end
    }
    if variable {
      c.addPath(outline)
      c.fillPath()
    } else {
      c.strokePath()
    }
  }
  func hit(_ p: CGPoint, pad: CGFloat) -> Bool {
    if kind.ink {
      let r = style.width / 2 + pad
      guard frame.insetBy(dx: -r, dy: -r).contains(p) else { return false }
      if let a = points.first, p.distance(a) <= r { return true }
      guard let first = points.first, points.count > 1 else { return false }
      let path = CGMutablePath()
      path.move(to: first)
      for i in 1..<points.count {
        path.addQuadCurve(
          to: i == points.count - 1 ? points[i] : points[i - 1].mid(points[i]),
          control: points[i - 1])
      }
      return path.copy(strokingWithWidth: r * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
        .contains(p)
    }
    if frame.insetBy(dx: -pad, dy: -pad).contains(p) { return true }
    if let tip {
      return min(p.segment(tip, elbow), p.segment(elbow, anchor)) <= pad + style.width / 2
    }
    return false
  }
}
