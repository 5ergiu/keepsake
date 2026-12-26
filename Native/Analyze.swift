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

func metrics(_ image: CGImage) -> (Double, Double) {
  let n = 128
  var buffer = [UInt8](repeating: 0, count: n * n)
  buffer.withUnsafeMutableBytes { raw in
    let ctx = CGContext(
      data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
    ctx?.interpolationQuality = .high
    ctx?.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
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
  let a = VNCalculateImageAestheticsScoresRequest()
  let f = VNGenerateImageFeaturePrintRequest()
  f.imageCropAndScaleOption = .scaleFit
  let q = VNDetectFaceCaptureQualityRequest()
  let c = VNClassifyImageRequest()
  try VNImageRequestHandler(cgImage: image).perform([a, f, q, c])
  guard let score = a.results?.first, let feature = f.results?.first, feature.elementType == .float
  else { return nil }
  let vector = feature.data.withUnsafeBytes { bytes in
    Data(bytes.bindMemory(to: Float.self).map { UInt8(clamping: Int(($0 * 700).rounded()) + 128) })
  }
  let faces = (q.results ?? []).filter { $0.boundingBox.width > 0.045 }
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
  let (detail, exposure) = metrics(image)
  let labels = (c.results ?? []).filter { $0.confidence > 0.22 }.map { $0.identifier.lowercased() }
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
  static func main() throws {
    umask(0o077)
    let cache = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let decoder = JSONDecoder()
    var total = 0
    var failed = 0
    while let line = readLine() {
      let sample = try decoder.decode(Sample.self, from: Data(line.utf8))
      guard UUID(uuidString: sample.id) != nil else { throw CocoaError(.fileReadCorruptFile) }
      try autoreleasepool {
        guard let a = try? analyze(sample) else {
          failed += 1
          return
        }
        try JSONEncoder().encode(a).write(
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
