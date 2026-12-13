import AppKit
import PDFKit

enum StrokeAssist {
  static let key = "smoothFreeHighlighter"
  static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
  static func adjusted(_ sketch: Sketch, enabled: Bool, scale: CGFloat, page: PDFPage? = nil)
    -> Sketch
  {
    guard enabled, sketch.kind.ink, let a = sketch.points.first, let b = sketch.points.last,
      sketch.points.count >= 2
    else { return sketch }
    let dx = b.x - a.x
    let dy = b.y - a.y
    let d = hypot(dx, dy)
    let span = abs(dx)
    if sketch.kind == .marker, span >= max(6, 10 / max(0.1, scale)),
      abs(dy) <= min(span * 0.32, max(6, sketch.style.width, min(14, span * 0.12)))
    {
      // Weight by horizontal travel so pausing on a word does not pull the line toward it.
      var area: CGFloat = 0
      var progress: CGFloat = 0
      var low = a.y
      var high = a.y
      var previous = a
      for point in sketch.points.dropFirst() {
        let distance = (point.x - a.x) * (dx < 0 ? -1 : 1)
        guard distance >= progress - min(8, max(2, span * 0.06)) else { return sketch }
        if distance > progress {
          area += (distance - progress) * (previous.y + point.y) / 2
          progress = distance
        }
        low = min(low, point.y)
        high = max(high, point.y)
        previous = point
      }
      var center = area / progress
      let tolerance = min(span * 0.28, max(3.5, sketch.style.width * 0.78, min(9, span * 0.07)))
      if max(high - center, center - low) <= tolerance {
        if let page {
          let radius = min(10, max(3.5, sketch.style.width * 0.75))
          let band = CGRect(x: min(a.x, b.x), y: center - radius, width: span, height: radius * 2)
          let rows = page.selection(for: band)?.selectionsByLine() ?? []
          let bounds = rows.filter {
            $0.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
          }
          .map { $0.bounds(for: page) }.filter {
            $0.intersects(band) && $0.height >= 3 && $0.height <= 60
              && abs($0.midY - center) <= min(radius, $0.height * 0.52)
          }
          if let row = bounds.min(by: { abs($0.midY - center) < abs($1.midY - center) }) {
            center = row.midY
          }
        }
        return .stroke(
          .marker, sketch.style, [CGPoint(x: a.x, y: center), CGPoint(x: b.x, y: center)], [1, 1])
      }
    }
    guard d >= max(8, 14 / max(0.1, scale)) else { return sketch }
    let tolerance = min(d * 0.14, min(9, max(2.8, d * 0.045)))
    var backtrack: CGFloat = 0
    var peak: CGFloat = 0
    for p in sketch.points {
      let forward = ((p.x - a.x) * dx + (p.y - a.y) * dy) / d
      let across = abs((p.x - a.x) * dy - (p.y - a.y) * dx) / d
      guard across <= tolerance, forward >= -tolerance, forward <= d + tolerance else {
        return sketch
      }
      peak = max(peak, forward)
      backtrack = max(backtrack, peak - forward)
      guard backtrack <= max(2.5, d * 0.055) else { return sketch }
    }
    var first = a
    var end = b
    let snap = min(9, d * 0.07)
    if abs(dy) <= snap {
      first.y = (a.y + b.y) / 2
      end.y = first.y
    } else if abs(dx) <= snap {
      first.x = (a.x + b.x) / 2
      end.x = first.x
    }
    let weight = sketch.weights.reduce(0, +) / CGFloat(max(1, sketch.weights.count))
    return .stroke(sketch.kind, sketch.style, [first, end], [weight, weight])
  }
}

@MainActor enum CanvasCursor {
  private static func symbol(_ name: String) -> NSCursor {
    let image =
      NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSCursor.crosshair.image
    return NSCursor(
      image: image, hotSpot: NSPoint(x: image.size.width / 2, y: image.size.height / 2))
  }
  private static let downDiagonal = symbol("arrow.up.left.and.arrow.down.right")
  private static let upDiagonal = symbol("arrow.down.left.and.arrow.up.right")
  private static let plusLens = symbol("plus.magnifyingglass")
  private static let minusLens = symbol("minus.magnifyingglass")
  static func diagonal(descending: Bool) -> NSCursor {
    if #available(macOS 15, *) {
      return .frameResize(position: descending ? .topLeft : .topRight, directions: .all)
    }
    return descending ? downDiagonal : upDiagonal
  }
  static func zoom(inward: Bool) -> NSCursor {
    if #available(macOS 15, *) { return inward ? .zoomIn : .zoomOut }
    return inward ? plusLens : minusLens
  }
  static let rubber: NSCursor = {
    let image = NSImage(size: NSSize(width: 28, height: 28))
    image.lockFocus()
    let stroke = NSBezierPath()
    stroke.move(to: .init(x: 3, y: 9))
    stroke.line(to: .init(x: 15, y: 23))
    stroke.curve(
      to: .init(x: 19, y: 23), controlPoint1: .init(x: 16, y: 24.5),
      controlPoint2: .init(x: 18, y: 24.5))
    stroke.line(to: .init(x: 25, y: 17))
    stroke.line(to: .init(x: 12, y: 3))
    stroke.line(to: .init(x: 8, y: 3))
    stroke.close()
    stroke.lineJoinStyle = .round
    NSColor.white.setStroke()
    stroke.lineWidth = 4
    stroke.stroke()
    NSColor.white.setFill()
    stroke.fill()
    let grip = NSBezierPath()
    grip.move(to: .init(x: 9, y: 16))
    grip.line(to: .init(x: 16.5, y: 24))
    grip.line(to: .init(x: 25, y: 17))
    grip.line(to: .init(x: 17.5, y: 9))
    grip.close()
    NSColor(srgbRed: 0.97, green: 0.49, blue: 0.55, alpha: 1).setFill()
    grip.fill()
    NSColor.black.setStroke()
    stroke.lineWidth = 1.5
    stroke.stroke()
    NSBezierPath.strokeLine(from: .init(x: 9, y: 16), to: .init(x: 17.5, y: 9))
    image.unlockFocus()
    return NSCursor(image: image, hotSpot: NSPoint(x: 9, y: 24))
  }()
}
