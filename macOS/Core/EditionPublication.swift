import CryptoKit
import Foundation
import Photos
import Synchronization

extension Library {
  func verifyEdition(_ design: Design) throws {
    guard let receipt = ledger.imports[design.key],
      let asset = Self.editionAsset(receipt),
      Self.hasEditionResource(asset, named: design.file.lastPathComponent),
      let expected = ledger.hashes[design.key],
      try digest(design.file) == expected
    else { throw Issue("Could not verify the edition \(design.name)") }
    try design.verifyFiles()
  }

  private static func editionAsset(_ id: String) -> PHAsset? {
    let options = PHFetchOptions()
    options.includeHiddenAssets = false
    guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: options).firstObject,
      !asset.isHidden
    else { return nil }
    return asset
  }

  private static func editionFilename(_ resource: PHAssetResource) -> String? {
    guard resource.type == .photo else { return nil }
    // Photos 9xx ships with the macOS 27 SDK. A newer compiler can still target an older SDK.
    #if canImport(Photos, _version: 900)
    if #available(macOS 27, *) {
      return resource.filename
    } else {
      return resource.originalFilename
    }
    #else
    return resource.originalFilename
    #endif
  }

  private static func hasEditionResource(_ asset: PHAsset, named filename: String) -> Bool {
    asset.mediaType == .image && PHAssetResource.assetResources(for: asset).contains {
      editionFilename($0) == filename
    }
  }

  private static func verifyUnrecordedEdition(
    _ asset: PHAsset, named filename: String, matching expected: String
  ) throws {
    let resources = PHAssetResource.assetResources(for: asset).filter {
      editionFilename($0) == filename
    }
    guard resources.count == 1, let resource = resources.first else {
      throw Issue("Ambiguous original resource for \(filename)")
    }
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = false
    let manager = PHAssetResourceManager.default()
    let hasher = Mutex(SHA256())
    let checksum = Mutex<String?>(nil)
    let finished = DispatchSemaphore(value: 0)
    let request = manager.requestData(for: resource, options: options) { chunk in
      hasher.withLock { $0.update(data: chunk) }
    } completionHandler: { error in
      if error == nil {
        checksum.withLock { $0 = hasher.withLock { hexDigest($0.finalize()) } }
      }
      finished.signal()
    }
    guard finished.wait(timeout: .now() + .seconds(30)) == .success else {
      manager.cancelDataRequest(request)
      throw Issue("Timed out verifying the existing edition \(filename)")
    }
    guard checksum.withLock({ $0 }) == expected else {
      throw Issue("Could not match the existing original bytes for \(filename)")
    }
  }

  mutating func publish(_ designs: [Design]) throws {
    guard !designs.isEmpty else { return }
    let names = Set(designs.map { $0.file.lastPathComponent })
    var known = [String: [PHAsset]]()
    let options = PHFetchOptions()
    options.includeHiddenAssets = false
    let all = PHAsset.fetchAssets(with: .image, options: options)
    for index in 0..<all.count {
      let asset = all.object(at: index)
      guard !asset.isHidden else { continue }
      let originals = PHAssetResource.assetResources(for: asset).compactMap(Self.editionFilename)
      for filename in Set(originals).intersection(names) {
        known[filename, default: []].append(asset)
      }
    }

    var prints = [PHAsset]()
    var walls = [PHAsset]()
    for design in designs {
      let file = design.file
      let filename = file.lastPathComponent
      let data = try Data(contentsOf: file)
      guard let expected = ledger.hashes[design.key], digest(data) == expected else {
        throw Issue("Unexpected file content for \(design.name)")
      }
      let matches = known[filename] ?? []
      guard matches.count <= 1 else {
        throw Issue("Duplicate edition filename: \(filename)")
      }
      let asset: PHAsset
      if let receipt = ledger.imports[design.key] {
        guard let existing = Self.editionAsset(receipt) else {
          skipped += 1
          continue
        }
        guard matches.first?.localIdentifier == existing.localIdentifier else {
          throw Issue("The Photos receipt does not match the edition \(design.name)")
        }
        asset = existing
      } else if let existing = matches.first {
        try Self.verifyUnrecordedEdition(existing, named: filename, matching: expected)
        asset = existing
      } else {
        let receipt = Mutex<String?>(nil)
        try PHPhotoLibrary.shared().performChangesAndWait {
          let request = PHAssetCreationRequest.forAsset()
          let options = PHAssetResourceCreationOptions()
          options.originalFilename = filename
          request.addResource(with: .photo, data: data, options: options)
          receipt.withLock { $0 = request.placeholderForCreatedAsset?.localIdentifier }
        }
        guard let id = receipt.withLock({ $0 }) else {
          throw Issue("Missing import confirmation for \(design.name)")
        }
        ledger.imports[design.key] = id
        try ledger.save()
        guard let existing = Self.editionAsset(id),
          Self.hasEditionResource(existing, named: filename)
        else { throw Issue("Could not verify the import for \(design.name)") }
        asset = existing
        imported += 1
      }
      if ledger.imports[design.key] != asset.localIdentifier {
        ledger.imports[design.key] = asset.localIdentifier
        try ledger.save()
      }
      if design.wallpaper { walls.append(asset) } else { prints.append(asset) }
    }
    for (path, images) in zip(editionPaths, [prints + walls, prints, walls]) where !images.isEmpty {
      try append(path, images)
    }
  }
}
