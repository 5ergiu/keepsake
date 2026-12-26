import AppKit
import ImageIO
import Photos

enum PreviewSource: Hashable {
  case photos([String], pixels: Int)
  case edition(String, URL)
}

actor PreviewLoader {
  private let images = NSCache<NSString, CGImage>()
  private var identifiers: [String: String]?
  private var generation = 0

  init() {
    images.countLimit = 120
    images.totalCostLimit = 64 * 1024 * 1024
  }

  func invalidate() {
    identifiers = nil
    images.removeAllObjects()
    generation += 1
  }

  func photo(_ id: String, pixels: Int) async -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let normalized = shortID(id)
    let key = "photo/\(pixels)/\(normalized)" as NSString
    if let image = images.object(forKey: key) { return image }
    if identifiers == nil { identifiers = Self.indexPhotos() }
    guard !Task.isCancelled, let identifier = identifiers?[normalized],
      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
    else { return nil }

    let currentGeneration = generation
    let requests = AsyncStream<CGImage>(bufferingPolicy: .bufferingNewest(1)) { continuation in
      let options = PHImageRequestOptions()
      options.isNetworkAccessAllowed = false
      options.deliveryMode = .fastFormat
      options.resizeMode = .fast
      let size = CGSize(width: pixels, height: pixels)
      let request = PHImageManager.default().requestImage(
        for: asset, targetSize: size, contentMode: .aspectFit, options: options
      ) { image, _ in
        if let bitmap = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
          continuation.yield(bitmap)
        }
        continuation.finish()
      }
      continuation.onTermination = { reason in
        if case .cancelled = reason { PHImageManager.default().cancelImageRequest(request) }
      }
    }
    var iterator = requests.makeAsyncIterator()
    guard let result = await iterator.next(), !Task.isCancelled,
      generation == currentGeneration
    else { return nil }
    images.setObject(result, forKey: key, cost: result.bytesPerRow * result.height)
    return result
  }

  func edition(_ file: URL) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let key = file.absoluteString as NSString
    if let image = images.object(forKey: key) { return image }
    guard
      let source = CGImageSourceCreateWithURL(file as CFURL, nil),
      let image = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 900,
          kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    else { return nil }
    images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
    return image
  }

  private static func indexPhotos() -> [String: String]? {
    let options = PHFetchOptions()
    options.includeAllBurstAssets = true
    options.includeHiddenAssets = false
    let assets = PHAsset.fetchAssets(with: .image, options: options)
    var index: [String: String] = [:]
    var ambiguous = Set<String>()
    for position in 0..<assets.count {
      guard !Task.isCancelled else { return nil }
      autoreleasepool {
        let identifier = assets.object(at: position).localIdentifier
        let key = shortID(identifier)
        if index.updateValue(identifier, forKey: key) != nil { ambiguous.insert(key) }
      }
    }
    for key in ambiguous { index.removeValue(forKey: key) }
    return index
  }
}
