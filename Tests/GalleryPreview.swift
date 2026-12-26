import AppKit
import SwiftUI

// A deterministic exhibition library, independent of Photos, the user's home and the network.
@MainActor private func landscape(_ seed: Int) -> NSImage {
  func color(_ hex: String) -> NSColor {
    let n = Int(hex, radix: 16)!
    return NSColor(
      srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
      blue: CGFloat(n & 255) / 255, alpha: 1)
  }
  let palettes = [
    ["F1CE9F", "F0A07F", "B65B42", "773E38", "273E40"],
    ["C9DBDC", "FADEB5", "91A7A2", "356B6E", "183439"],
    ["416483", "F3BC91", "737990", "38475D", "222936"],
    ["B8CED7", "FFE7C6", "E5A76C", "956541", "393D31"],
    ["94A8B5", "E8E3D8", "96A19D", "4B6366", "192F32"],
  ]
  let tones = palettes[seed % palettes.count].map(color)
  let size = CGSize(width: 720, height: 520)
  let image = NSImage(size: size)
  image.lockFocus()
  defer { image.unlockFocus() }
  let ctx = NSGraphicsContext.current!.cgContext
  NSGradient(starting: tones[1], ending: tones[0])!.draw(
    in: CGRect(origin: .zero, size: size), angle: 90)
  let sun = 155 + (seed * 79) % 400
  ctx.setFillColor(color("FFF0CD").cgColor)
  ctx.fillEllipse(in: CGRect(x: sun - 33, y: 306 + seed % 4 * 18, width: 66, height: 66))
  var noise = UInt64(1 + seed)
  func jitter() -> CGFloat {
    noise = noise &* 6_364_136_223_846_793_005 &+ 1
    return CGFloat(noise >> 52) / 4096
  }
  for layer in 0..<4 {
    ctx.setFillColor(tones[min(4, layer + 2)].cgColor)
    ctx.beginPath()
    ctx.move(to: .zero)
    let shift = CGFloat(seed * 19 + layer * 3)
    for x in stride(from: CGFloat(0), through: 720, by: 2) {
      let ridge = 60 * sin(x / 133 + shift) + 32 * sin(x / 67 + shift)
      let y = CGFloat(267 - layer * 68) + ridge + 7 * sin(x / 18 + shift) + 6 * jitter()
      ctx.addLine(to: CGPoint(x: x, y: y))
    }
    ctx.addLine(to: CGPoint(x: 720, y: 0))
    ctx.fillPath()
  }
  if seed % 3 != 1 {
    let water = CGRect(x: 0, y: 0, width: 720, height: 148)
    NSGradient(starting: tones[3], ending: tones[1])!.draw(in: water, angle: 90)
    for _ in 0..<1150 {
      let y = jitter() * 148
      let x = jitter() * 720
      let light = abs(x - CGFloat(sun)) < 45 * jitter() + (148 - y) / 3
      ctx.setFillColor(
        (light ? color("FFF4D7") : tones[4]).withAlphaComponent(light ? 0.9 : 0.13).cgColor)
      ctx.fill(CGRect(x: x, y: y, width: 18 * jitter() + 2, height: 1))
    }
  }
  return image
}

@main struct Gallery {
  @MainActor static func main() throws {
    _ = NSApplication.shared
    let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    var photos: [String: NSImage] = [:]
    let names = [
      "Journeys/Along the coast", "Journeys/Alpine light", "Journeys/Autumn roads",
      "Journeys/The islands", "Seasons/First light", "Seasons/Long days", "Seasons/After the rain",
      "Seasons/Winter sun",
    ]
    let albums = names.enumerated().map { index, name in
      let ids = (0..<(7 + (index * 5 + 6) % 12)).map { "study-\(index)-\($0)" }
      photos[ids[0]] = landscape(index)
      for (n, id) in ids.dropFirst().enumerated() { photos[id] = photos[albumsKey(n, index)] }
      return Album(path: name, ids: ids)
    }
    let count = albums.flatMap(\.ids).count
    let plan = Plan(
      photos: 642, unique: count, albums: albums, designs: [],
      review: Array(albums[0].ids.prefix(5)))
    let model = Model(plan: plan, photos: photos)
    let view = NSHostingView(rootView: Dashboard(model: model))
    let frame = CGRect(x: 0, y: 0, width: 1180, height: 790)
    let window = NSWindow(
      contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = view
    window.appearance = NSAppearance(named: .aqua)
    window.layoutIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.35))
    view.layoutSubtreeIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
      throw Issue("Cannot create preview")
    }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
      throw Issue("Cannot encode preview")
    }
    try png.write(to: output.appending(path: "gallery.png"))
  }
  private static func albumsKey(_ offset: Int, _ index: Int) -> String {
    "study-\((index+offset)%(index+1))-0"
  }
}
