import AppKit
import Photos
import Synchronization
import UniformTypeIdentifiers
import Vision

struct Frame: Decodable, Sendable {
  let id: String
  let rect: [Double]
}
struct Lettering: Decodable, Sendable {
  let text, font, color: String
  let size, tracking: Double
  let rect: [Double]
}
struct Design: Decodable, Sendable {
  let name, key, background, ink: String
  let width, height: Int
  let wallpaper: Bool
  let frames: [Frame]
  let labels: [Lettering]
  let rules: [[Double]]
  var file: URL {
    exports.appending(path: wallpaper ? "Wallpapers" : "Print").appending(
      path: "Keepsake-\(name)-\(key).jpg")
  }
}
extension Array where Element == Double {
  var bounds: CGRect { CGRect(x: self[0], y: self[1], width: self[2], height: self[3]) }
}
func color(_ hex: String) -> NSColor {
  let n = Int(hex, radix: 16) ?? 0
  return NSColor(
    srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
    blue: CGFloat(n & 255) / 255, alpha: 1)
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
  let result = Mutex<Data?>(nil)
  PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) {
    data, _, _, info in
    if let data, info?[PHImageErrorKey] == nil { result.withLock { $0 = data } }
  }
  guard let data = result.withLock({ $0 }),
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
    throw Issue("Full-resolution download unavailable or too small. Retry when iCloud is online.")
  }
  return image
}

// All rectangles use top-left coordinates. Keep the whole image if no padded crop fits.
func placement(_ source: CGSize, _ frame: CGRect, _ faces: [CGRect]) -> CGRect {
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
  guard let x = origin(w, frame.width, padded.minX, padded.maxX, 0.5),
    let y = origin(h, frame.height, padded.minY, padded.maxY, 0.425)
  else { return fit() }
  return CGRect(x: frame.minX - x, y: frame.minY - y, width: w, height: h)
}

func draw(_ image: CGImage, in frame: CGRect, context: CGContext) throws {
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
    ctx.setFillColor(color(background).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for f in frames { try autoreleasepool { try draw(image(f), in: f.rect.bounds, context: ctx) } }
    ctx.setFillColor(color(ink).cgColor)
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
        attributes: [.font: font, .kern: label.tracking, .foregroundColor: color(label.color)])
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
        kCGImageDestinationLossyCompressionQuality: 0.97, kCGImagePropertyDPIWidth: 300,
        kCGImagePropertyDPIHeight: 300,
      ] as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw Issue("JPEG encoding failed") }
    return data as Data
  }

  func verifyAndPrint() throws {
    guard let src = CGImageSourceCreateWithURL(file as CFURL, nil),
      let img = CGImageSourceCreateImageAtIndex(src, 0, nil), img.width == width,
      img.height == height
    else { throw Issue("Image verification failed") }
    if wallpaper { return }
    let pdf = file.deletingPathExtension().appendingPathExtension("pdf")
    if !FileManager.default.fileExists(atPath: pdf.path) {
      var page = CGRect(
        x: 0, y: 0, width: Double(width) * 72 / 300, height: Double(height) * 72 / 300)
      let data = NSMutableData()
      guard let consumer = CGDataConsumer(data: data),
        let pdfCtx = CGContext(consumer: consumer, mediaBox: &page, nil)
      else { throw Issue("PDF rendering failed") }
      pdfCtx.beginPDFPage(nil)
      pdfCtx.draw(img, in: page)
      pdfCtx.endPDFPage()
      pdfCtx.closePDF()
      try (data as Data).write(to: pdf, options: .withoutOverwriting)
    }
    guard let doc = CGPDFDocument(pdf as CFURL), doc.numberOfPages == 1 else {
      throw Issue("PDF verification failed")
    }
  }
}

extension Library {
  mutating func export(_ d: Design) throws {
    try storage()
    try FileManager.default.createDirectory(
      at: d.file.deletingLastPathComponent(), withIntermediateDirectories: true)
    if !FileManager.default.fileExists(atPath: d.file.path) {
      let data = try d.render { f in
        guard let a = assets[f.id] else { throw Issue("A source is unavailable") }
        return try imageForPrint(a)
      }
      try data.write(to: d.file, options: .withoutOverwriting)
      ledger.hashes[d.key] = try digest(d.file)
      try ledger.save()
    }
    guard try digest(d.file) == ledger.hashes[d.key] else {
      throw Issue("Unrecognized artwork already exists. Preserving it.")
    }
    try d.verifyAndPrint()
  }
}
