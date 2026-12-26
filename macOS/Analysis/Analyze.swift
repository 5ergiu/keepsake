import Foundation
import ImageIO
import Vision

struct Sample: Codable {
  let path: String
  let id: String
  let version: String
}

struct Analysis: Codable {
  let version: String
  let beauty: Float
  let utility: Bool
  let detail: Double
  let exposure: Double
  let boxes: [[Double]]
  let quality: Double
  let vector: Data
  let festive: Bool
  let document: Bool
  let aspect: Double
}

/// A bounded grayscale Laplacian and clipping estimate complement Vision’s aesthetic score.
func metrics(_ image: CGImage) throws -> (Double, Double) {
  let n = 128
  var buffer = [UInt8](repeating: 0, count: n * n)
  try buffer.withUnsafeMutableBytes { raw in
    guard
      let ctx = CGContext(
        data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    else { throw CocoaError(.fileReadCorruptFile) }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
  }
  var edge = 0
  var clipped = 0
  var sum = 0
  for i in n..<(n * n - n) where i % n != 0 && i % n != n - 1 {
    let v = Int(buffer[i])
    edge += min(
      70,
      abs(4 * v - Int(buffer[i + 1]) - Int(buffer[i - 1]) - Int(buffer[i - n]) - Int(buffer[i + n]))
    )
    if v < 7 || v > 248 { clipped += 1 }
    sum += v
  }
  let count = Double((n - 2) * (n - 2))
  return (
    min(1, Double(edge) / count / 17),
    max(0, 1 - Double(clipped) / count * 2 - abs(Double(sum) / count - 133) / 250)
  )
}

func analyze(_ sample: Sample) throws -> Analysis? {
  guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: sample.path) as CFURL, nil),
    let image = CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceThumbnailMaxPixelSize: 720,
      ] as CFDictionary)
  else { return nil }
  let aesthetics = VNCalculateImageAestheticsScoresRequest()
  let features = VNGenerateImageFeaturePrintRequest()
  features.imageCropAndScaleOption = .scaleFit
  let faceQuality = VNDetectFaceCaptureQualityRequest()
  let classification = VNClassifyImageRequest()
  try VNImageRequestHandler(cgImage: image).perform([
    aesthetics, features, faceQuality, classification,
  ])
  guard let score = aesthetics.results?.first, let feature = features.results?.first,
    feature.elementType == .float
  else { return nil }
  // Keep the signed, quantized vector compatible with the Rust similarity cache.
  let vector = try feature.data.withUnsafeBytes { bytes in
    try Data(
      bytes.bindMemory(to: Float.self).map { value -> UInt8 in
        guard value.isFinite else { throw CocoaError(.fileReadCorruptFile) }
        let scaled = (max(-1, min(1, value)) * 700).rounded()
        return UInt8(clamping: Int(scaled) + 128)
      })
  }
  let faces = (faceQuality.results ?? []).filter { $0.boundingBox.width > 0.045 }
  let boxes = faces.map { face in
    let b = face.boundingBox
    return [Double(b.minX), 1 - Double(b.maxY), Double(b.width), Double(b.height)]
  }
  let weights = faces.map { Double($0.boundingBox.width) }
  var weighted = 0.0
  for (face, width) in zip(faces, weights) {
    weighted += Double(face.faceCaptureQuality ?? 0.3) * width
  }
  let quality = weighted / max(0.001, weights.reduce(0, +))
  let (detail, exposure) = try metrics(image)
  let labels = (classification.results ?? []).filter { $0.confidence > 0.22 }.map {
    $0.identifier.lowercased()
  }
  let holiday = labels.contains {
    $0.contains("christmas") || $0.contains("santa_claus") || $0.contains("ornament")
  }
  let document = labels.contains {
    ["document", "receipt", "screenshot", "business_card", "qr_code", "text", "id_card"].contains(
      $0)
  }
  return Analysis(
    version: sample.version, beauty: score.overallScore, utility: score.isUtility, detail: detail,
    exposure: exposure, boxes: boxes, quality: quality, vector: vector, festive: holiday,
    document: document, aspect: Double(image.width) / Double(image.height))
}

@main struct Analyzer {
  static func main() {
    do {
      try processSamples()
    } catch {
      // Do not write filenames, identifiers or image data into launchd output.
      FileHandle.standardError.write(
        Data("Preview analysis failed. Check input and cache permissions.\n".utf8))
      exit(EXIT_FAILURE)
    }
  }

  private static func processSamples() throws {
    umask(0o077)
    guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileNoSuchFile) }
    let cache = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    guard try cache.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
      throw CocoaError(.fileNoSuchFile)
    }
    let decoder = JSONDecoder()
    var total = 0
    var failed = 0
    while let line = readLine() {
      let sample = try decoder.decode(Sample.self, from: Data(line.utf8))
      guard UUID(uuidString: sample.id) != nil else { throw CocoaError(.fileReadCorruptFile) }
      try autoreleasepool {
        guard let analysis = try? analyze(sample) else {
          failed += 1
          return
        }
        try JSONEncoder().encode(analysis).write(
          to: cache.appendingPathComponent(sample.id + ".json"), options: .atomic)
      }
      total += 1
      if total % 250 == 0 {
        print("Processed", total, "unavailable", failed)
        fflush(nil)
      }
      if total >= 10 && total == failed { throw CocoaError(.fileReadCorruptFile) }
    }
    print("Analyzed", total, "unavailable", failed)
  }
}
