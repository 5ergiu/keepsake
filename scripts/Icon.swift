import AppKit

for i in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let n = i * scale
    let img = NSImage(size: NSSize(width: n, height: n))
    img.lockFocus()
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: Double(n) / 1024, y: Double(n) / 1024)
    NSGradient(
      starting: NSColor(srgbRed: 0.21, green: 0.43, blue: 0.40, alpha: 1),
      ending: NSColor(srgbRed: 0.05, green: 0.19, blue: 0.19, alpha: 1))!.draw(
        in: NSBezierPath(
          roundedRect: NSRect(x: 50, y: 50, width: 924, height: 924), xRadius: 215, yRadius: 215),
        angle: -65)
    ctx.translateBy(x: 512, y: 515)
    for (angle, c) in [
      (-0.15, NSColor(srgbRed: 0.88, green: 0.61, blue: 0.37, alpha: 1)),
      (0.11, NSColor(srgbRed: 1, green: 0.95, blue: 0.84, alpha: 1)),
    ] {
      ctx.saveGState()
      ctx.rotate(by: angle)
      c.setFill()
      NSBezierPath(
        roundedRect: NSRect(x: -248, y: -295, width: 496, height: 590), xRadius: 38, yRadius: 38
      ).fill()
      ctx.restoreGState()
    }
    ctx.rotate(by: 0.11)
    ctx.clip(to: CGRect(x: -206, y: -165, width: 412, height: 412))
    NSColor(srgbRed: 0.84, green: 0.55, blue: 0.38, alpha: 1).setFill()
    ctx.fill(CGRect(x: -206, y: -165, width: 412, height: 412))
    NSColor(srgbRed: 1, green: 0.88, blue: 0.64, alpha: 1).setFill()
    ctx.fillEllipse(in: CGRect(x: 0, y: 42, width: 145, height: 145))
    NSColor(srgbRed: 0.28, green: 0.49, blue: 0.48, alpha: 1).setFill()
    ctx.fillEllipse(in: CGRect(x: -405, y: -390, width: 540, height: 450))
    NSColor(srgbRed: 0.08, green: 0.27, blue: 0.25, alpha: 1).setFill()
    ctx.fillEllipse(in: CGRect(x: -110, y: -370, width: 590, height: 394))
    img.unlockFocus()
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    let filename = ".build/Keepsake.iconset/icon_\(i)x\(i)" + (scale == 1 ? "" : "@2x") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: filename))
  }
}
