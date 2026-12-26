import AppKit

@main struct Checks {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    let frame = CGRect(x: 0, y: 0, width: 900, height: 1400)
    let source = CGSize(width: 4000, height: 3000)
    let faces = [
      CGRect(x: 0.03, y: 0.18, width: 0.2, height: 0.3),
      CGRect(x: 0.73, y: 0.2, width: 0.2, height: 0.3),
    ]
    let placed = placement(source, frame, faces)
    precondition(frame.contains(placed))
    let p = try JSONDecoder().decode(
      Plan.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2])))
    let ctx = CGContext(
      data: nil, width: 1200, height: 1600, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(NSColor.systemTeal.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
    ctx.setFillColor(NSColor.systemOrange.cgColor)
    ctx.fill(CGRect(x: 0, y: 800, width: 1200, height: 800))
    let test = ctx.makeImage()!
    for d in p.designs {
      try autoreleasepool {
        let data = try d.render { _ in test }
        let path = URL(fileURLWithPath: CommandLine.arguments[1]).appending(path: d.name + ".jpg")
        try data.write(to: path)
        print("Validated", d.name, data.count)
      }
    }
  }
}
