import AppKit
import Photos
import Synchronization
import UniformTypeIdentifiers
import Vision

struct LayoutRect: Decodable, Sendable {
  let bounds: CGRect

  init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let values = try container.decode([Double].self)
    guard values.count == 4, values.allSatisfy(\.isFinite),
      values[0] >= 0, values[1] >= 0, values[2] > 0, values[3] > 0
    else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid layout rectangle")
    }
    bounds = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
  }
}

struct Frame: Decodable, Sendable {
  let id: String
  let rect: LayoutRect
}

struct Lettering: Decodable, Sendable {
  let text, font, color: String
  let size, tracking: Double
  let rect: LayoutRect
}

struct Design: Decodable, Sendable {
  let name, key, background, ink: String
  let width, height: Int
  let wallpaper: Bool
  let frames: [Frame]
  let labels: [Lettering]
  let rules: [LayoutRect]

  private static let printDPI: Double = 300

  var file: URL {
    exports.appending(path: wallpaper ? "Wallpapers" : "Print").appending(
      path: "Keepsake-\(name)-\(key).jpg")
  }

  init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    name = try values.decode(String.self, forKey: .name)
    key = try values.decode(String.self, forKey: .key)
    background = try values.decode(String.self, forKey: .background)
    ink = try values.decode(String.self, forKey: .ink)
    width = try values.decode(Int.self, forKey: .width)
    height = try values.decode(Int.self, forKey: .height)
    wallpaper = try values.decode(Bool.self, forKey: .wallpaper)
    frames = try values.decode([Frame].self, forKey: .frames)
    labels = try values.decode([Lettering].self, forKey: .labels)
    rules = try values.decode([LayoutRect].self, forKey: .rules)

    guard !name.isEmpty, name.unicodeScalars.allSatisfy({
      CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_"
    }), key.utf8.count == 16, key.utf8.allSatisfy({
      (48...57).contains($0) || (97...102).contains($0)
    }) else { throw Issue("Invalid edition filename") }
    guard (1...8000).contains(width), (1...8000).contains(height), !frames.isEmpty else {
      throw Issue("Invalid canvas size or empty design for \(name)")
    }
    let canvas = CGRect(x: 0, y: 0, width: width, height: height)
    let regions = frames.map(\.rect.bounds) + labels.map(\.rect.bounds) + rules.map(\.bounds)
    guard regions.allSatisfy(canvas.contains) else {
      throw Issue("Layout outside the canvas for \(name)")
    }
    for (index, region) in regions.enumerated() {
      guard !regions[..<index].contains(where: {
        let overlap = region.intersection($0)
        return overlap.width > 0 && overlap.height > 0
      }) else {
        throw Issue("Overlapping layout regions for \(name)")
      }
    }
    guard Self.rgb(background) != nil, Self.rgb(ink) != nil, labels.allSatisfy({
      Self.rgb($0.color) != nil && $0.size.isFinite && $0.size > 0 && $0.tracking.isFinite
    }) else { throw Issue("Invalid color or lettering for \(name)") }
  }

  private static func rgb(_ hex: String) -> Int? {
    guard hex.utf8.count == 6 else { return nil }
    return Int(hex, radix: 16).flatMap { (0...0xFFFFFF).contains($0) ? $0 : nil }
  }

  private static func color(_ hex: String) -> NSColor {
    // All colors are validated at decode time.
    let rgb = Self.rgb(hex)!
    return NSColor(
      srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }

  private enum CodingKeys: String, CodingKey {
    case name, key, background, ink, width, height, wallpaper, frames, labels, rules
  }
}

func storage() throws {
  guard
    let free = try state.resourceValues(forKeys: [.volumeAvailableCapacityKey])
      .volumeAvailableCapacity, free > 12_000_000_000
  else { throw Issue("Less than 12 GB free. Downloads paused.") }
}

func imageForPrint(_ asset: PHAsset) throws -> CGImage {
  try storage()
  let options = PHImageRequestOptions()
  options.version = .current
  options.isNetworkAccessAllowed = true
  options.deliveryMode = .highQualityFormat
  options.isSynchronous = true
  let result = Mutex<Result<Data, any Error>?>(nil)
  PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) {
    data, _, _, info in
    result.withLock { response in
      if let error = info?[PHImageErrorKey] as? any Error {
        response = .failure(error)
      } else if let data, !data.isEmpty,
        (info?[PHImageCancelledKey] as? Bool) != true,
        (info?[PHImageResultIsDegradedKey] as? Bool) != true
      {
        response = .success(data)
      }
    }
  }
  guard let response = result.withLock({ $0 }) else {
    throw Issue("The full-resolution photo could not be downloaded.")
  }
  let data = try response.get()
  guard
    let source = CGImageSourceCreateWithData(data as CFData, nil),
    let image = CGImageSourceCreateThumbnailAtIndex(
      source, 0,
      [
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 5200,
      ] as CFDictionary),
    min(image.width, image.height) >= 700
  else {
    throw Issue("The photo is too small for an edition or could not be decoded.")
  }
  return image
}

// All rectangles use top-left coordinates. Keep the whole image if no padded crop fits.
func placement(_ source: CGSize, _ frame: CGRect, _ faces: [CGRect]) -> CGRect {
  guard source.width.isFinite, source.height.isFinite,
    source.width > 0, source.height > 0, !frame.isEmpty
  else { return .zero }
  let sx = frame.width / source.width
  let sy = frame.height / source.height
  func fit() -> CGRect {
    let scale = min(sx, sy)
    let w = source.width * scale
    let h = source.height * scale
    return CGRect(x: frame.midX - w / 2, y: frame.midY - h / 2, width: w, height: h)
  }
  let scale = max(sx, sy)
  let w = source.width * scale
  let h = source.height * scale
  guard !faces.isEmpty, scale <= 1.55 else { return fit() }
  let union = faces.reduce(CGRect.null) { $0.union($1) }
  func origin(_ size: Double, _ length: Double, _ lower: Double, _ upper: Double, _ ideal: Double)
    -> Double?
  {
    let left = max(0, upper * size - length)
    let right = min(size - length, lower * size)
    if left > right + 0.001 { return nil }
    return min(right, max(left, (lower + upper) * size / 2 - ideal * length))
  }
  let padded = union.insetBy(dx: -0.065, dy: -0.10).intersection(
    CGRect(x: 0, y: 0, width: 1, height: 1))
  guard !padded.isEmpty,
    let x = origin(w, frame.width, padded.minX, padded.maxX, 0.5),
    let y = origin(h, frame.height, padded.minY, padded.maxY, 0.425)
  else { return fit() }
  return CGRect(x: frame.minX - x, y: frame.minY - y, width: w, height: h)
}

private func draw(_ image: CGImage, in frame: CGRect, context: CGContext) throws {
  let request = VNDetectFaceRectanglesRequest()
  try VNImageRequestHandler(cgImage: image).perform([request])
  let faces = (request.results ?? []).map { face in
    let b = face.boundingBox
    return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
  }
  let size = CGSize(width: image.width, height: image.height)
  let rect = placement(size, frame, faces)
  context.saveGState()
  context.clip(to: frame)
  context.translateBy(x: rect.minX, y: rect.maxY)
  context.scaleBy(x: 1, y: -1)
  context.draw(image, in: CGRect(origin: .zero, size: rect.size))
  context.restoreGState()
}

extension Design {
  func render(using image: (Frame) throws -> CGImage) throws -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Issue("Can't allocate the print canvas") }
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(Self.color(background).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for f in frames { try autoreleasepool { try draw(image(f), in: f.rect.bounds, context: ctx) } }
    ctx.setFillColor(Self.color(ink).cgColor)
    for line in rules { ctx.fill(line.bounds) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    defer { NSGraphicsContext.restoreGraphicsState() }
    for label in labels {
      let r = label.rect.bounds
      guard let font = NSFont(name: label.font, size: label.size) else {
        throw Issue("Font missing: \(label.font)")
      }
      let line = NSAttributedString(
        string: label.text,
        attributes: [.font: font, .kern: label.tracking, .foregroundColor: Self.color(label.color)])
      let size = line.size()
      guard size.width <= r.width && size.height <= r.height else {
        throw Issue("Text overflow in \(name)")
      }
      line.draw(at: CGPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }
    guard let output = ctx.makeImage() else { throw Issue("Cannot create image") }
    let data = NSMutableData()
    guard
      let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Issue("JPEG encoding failed") }
    CGImageDestinationAddImage(
      dest, output,
      [
        kCGImageDestinationLossyCompressionQuality: 0.97,
        kCGImagePropertyDPIWidth: Self.printDPI,
        kCGImagePropertyDPIHeight: Self.printDPI,
      ] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw Issue("JPEG encoding failed") }
    return data as Data
  }

  private var printPage: CGRect {
    CGRect(x: 0, y: 0, width: Double(width) * 72 / Self.printDPI,
      height: Double(height) * 72 / Self.printDPI)
  }

  fileprivate func verifiedJPEG(at url: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetType(source) == UTType.jpeg.identifier as CFString,
      CGImageSourceGetCount(source) == 1,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      properties[kCGImagePropertyDPIWidth] as? Double == Self.printDPI,
      properties[kCGImagePropertyDPIHeight] as? Double == Self.printDPI,
      let image = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      image.width == width, image.height == height,
      CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    else { throw Issue("Could not verify the JPEG for \(name)") }
    return image
  }

  private func verifyPDF(at url: URL) throws {
    guard let document = CGPDFDocument(url as CFURL),
      document.numberOfPages == 1, let page = document.page(at: 1),
      page.rotationAngle == 0
    else { throw Issue("Could not verify the print PDF for \(name)") }
    for box in [page.getBoxRect(.mediaBox), page.getBoxRect(.cropBox)] {
      guard box.origin == .zero,
        abs(box.width - printPage.width) < 0.01,
        abs(box.height - printPage.height) < 0.01
      else { throw Issue("The print PDF has the wrong page size for \(name)") }
    }
  }

  func verifyFiles() throws {
    try verifyFiles(at: file)
  }

  func verifyFiles(at jpeg: URL) throws {
    _ = try verifiedJPEG(at: jpeg)
    if !wallpaper {
      try verifyPDF(at: jpeg.deletingPathExtension().appendingPathExtension("pdf"))
    }
  }

  func verifyAndPrint() throws {
    try verifyAndPrint(at: file)
  }

  func verifyAndPrint(at jpeg: URL) throws {
    let image = try verifiedJPEG(at: jpeg)
    guard !wallpaper else { return }
    let destination = jpeg.deletingPathExtension().appendingPathExtension("pdf")
    if !FileManager.default.fileExists(atPath: destination.path) {
      var page = printPage
      let data = NSMutableData()
      guard let consumer = CGDataConsumer(data: data),
        let context = CGContext(consumer: consumer, mediaBox: &page, nil)
      else { throw Issue("PDF rendering failed for \(name)") }
      context.beginPDFPage(nil)
      context.draw(image, in: page)
      context.endPDFPage()
      context.closePDF()
      try writeNewFile(data as Data, at: destination) { try verifyPDF(at: $0) }
    }
    try verifyPDF(at: destination)
  }
}

// Publish a validated file in one filesystem operation and let an existing path win.
private func writeNewFile(_ data: Data, at url: URL, prepare: (URL) throws -> Void) throws {
  let manager = FileManager.default
  let directory = url.deletingLastPathComponent().appending(path: ".keepsake-\(UUID().uuidString)")
  try manager.createDirectory(
    at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
  defer { try? manager.removeItem(at: directory) }
  let staged = directory.appending(path: url.lastPathComponent)
  try data.write(to: staged, options: .withoutOverwriting)
  try prepare(staged)
  try manager.linkItem(at: staged, to: url)
}

extension Library {
  mutating func export(_ design: Design) throws {
    let file = design.file
    if !FileManager.default.fileExists(atPath: file.path) {
      try storage()
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try design.render { frame in
        guard let asset = assets[frame.id] else { throw Issue("An edition photo is unavailable") }
        return try imageForPrint(asset)
      }
      try writeNewFile(data, at: file) { staged in
        _ = try design.verifiedJPEG(at: staged)
        let hash = try digest(staged)
        if ledger.imports[design.key] != nil, ledger.hashes[design.key] != hash {
          throw Issue("Could not recreate the original artwork for \(design.name)")
        }
        // Keep a receipt before publishing so an interrupted export can be resumed.
        ledger.hashes[design.key] = hash
        try ledger.save()
      }
    }
    guard let expected = ledger.hashes[design.key], try digest(file) == expected else {
      throw Issue("Unrecognized artwork already exists for \(design.name). Preserving it.")
    }
    try design.verifyAndPrint()
  }
}
