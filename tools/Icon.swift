import AppKit

let folder = URL(fileURLWithPath: "build/Ember.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for side in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let px = side * scale
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)!
    let t = CGFloat(px) / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: t, y: t)
    let bg = NSBezierPath(
      roundedRect: NSRect(x: 72, y: 72, width: 880, height: 880), xRadius: 196, yRadius: 196)
    NSGradient(
      starting: NSColor(red: 0.26, green: 0.25, blue: 0.23, alpha: 1),
      ending: NSColor(red: 0.11, green: 0.105, blue: 0.09, alpha: 1))!.draw(in: bg, angle: -90)
    NSColor(white: 0.7, alpha: 0.25).setStroke()
    bg.lineWidth = 6
    bg.stroke()
    let text = "♞" as NSString
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont(name: "Apple Symbols", size: 835)!,
      .foregroundColor: NSColor(red: 0.59, green: 0.79, blue: 0.34, alpha: 1),
    ]
    let size = text.size(withAttributes: attrs)
    text.draw(
      at: NSPoint(x: 512 - size.width / 2, y: 512 - size.height / 2 + 16), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
    let path = folder.appendingPathComponent("icon_\(side)x\(side)\(scale==2 ? "@2x":"").png")
    try image.representation(using: .png, properties: [:])!.write(to: path)
  }
}
