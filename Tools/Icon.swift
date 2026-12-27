import AppKit

// Produce the bundle icon with AppKit and Apple's iconutil.
let icon = NSImage(size: NSSize(width: 1024, height: 1024))
icon.lockFocus()
let base = NSBezierPath(
  roundedRect: NSRect(x: 60, y: 60, width: 904, height: 904), xRadius: 210, yRadius: 210)
NSGradient(
  starting: NSColor(srgbRed: 0.18, green: 0.22, blue: 0.34, alpha: 1),
  ending: NSColor(srgbRed: 0.04, green: 0.05, blue: 0.11, alpha: 1))!.draw(in: base, angle: -90)
NSColor.white.setStroke()
for x in [220.0, 804.0] {
  for y in [250.0, 774.0] {
    let line = NSBezierPath()
    line.lineCapStyle = .round
    line.lineJoinStyle = .round
    line.lineWidth = 48
    line.move(to: CGPoint(x: x, y: y + (y < 512 ? 116 : -116)))
    line.line(to: CGPoint(x: x, y: y))
    line.line(to: CGPoint(x: x + (x < 512 ? 116 : -116), y: y))
    line.stroke()
  }
}
let dot = NSBezierPath(ovalIn: NSRect(x: 336, y: 336, width: 352, height: 352))
NSGradient(
  starting: NSColor(srgbRed: 1, green: 0.39, blue: 0.28, alpha: 1),
  ending: NSColor(srgbRed: 0.95, green: 0.03, blue: 0.22, alpha: 1))!.draw(in: dot, angle: -90)
let mark = NSBezierPath()
mark.lineWidth = 48
mark.lineCapStyle = .round
mark.move(to: CGPoint(x: 262, y: 389))
mark.curve(
  to: CGPoint(x: 760, y: 590), controlPoint1: CGPoint(x: 654, y: 714),
  controlPoint2: CGPoint(x: 284, y: 180))
NSColor(srgbRed: 1, green: 0.86, blue: 0.23, alpha: 1).setStroke()
mark.stroke()
icon.unlockFocus()
for size in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = size * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    icon.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: ".build/Recorder.iconset/" + name))
  }
}
