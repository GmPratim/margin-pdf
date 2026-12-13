import AppKit

let width = 640
let height = 372
let bitmap = NSBitmapImageRep(
  bitmapDataPlanes: nil, pixelsWide: width * 2, pixelsHigh: height * 2, bitsPerSample: 8,
  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
  bitsPerPixel: 0)!
bitmap.size = NSSize(width: width, height: height)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
let bounds = NSRect(x: 0, y: 0, width: width, height: height)
func color(_ hex: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
    blue: CGFloat(hex & 255) / 255, alpha: 1)
}
NSGradient(colors: [color(0xf7f9ff), color(0xeeeeff), color(0xe1e6ff)])!.draw(
  in: bounds, angle: -72)
func text(_ s: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ hex: Int) {
  let str = NSAttributedString(
    string: s,
    attributes: [
      .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(hex),
      .kern: size > 20 ? -0.9 : 0,
    ])
  str.draw(at: NSPoint(x: (640 - str.size().width) / 2, y: 372 - y - str.size().height / 2))
}
text("Install Margin", 52, 30, .bold, 0x1c2046)
text("Drag Margin into Applications to install.", 88, 15, .regular, 0x4a5178)
let line = NSBezierPath()
line.move(to: NSPoint(x: 268, y: 185))
line.line(to: NSPoint(x: 371, y: 185))
line.move(to: NSPoint(x: 357, y: 199))
line.line(to: NSPoint(x: 371, y: 185))
line.line(to: NSPoint(x: 357, y: 171))
line.lineWidth = 4
line.lineJoinStyle = .round
line.lineCapStyle = .round
color(0x6259d8).setStroke()
line.stroke()
for i in 0..<3 {
  color(0x6259d8).withAlphaComponent(CGFloat(i + 1) * 0.21).setFill()
  NSBezierPath(ovalIn: NSRect(x: 240 + 9 * i, y: 183, width: 4, height: 4)).fill()
}
color(0xced1eb).setStroke()
NSBezierPath.strokeLine(from: NSPoint(x: 58, y: 66), to: NSPoint(x: 582, y: 66))
text("Open Margin from Applications, then eject this disk.", 338, 13, .medium, 0x525979)
let tiff = bitmap.tiffRepresentation!
try tiff.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
