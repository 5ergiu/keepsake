import CryptoKit
import Foundation
import Photos
import Synchronization

let state = URL.applicationSupportDirectory.appending(path: "Keepsake", directoryHint: .isDirectory)
let exports = URL.picturesDirectory.appending(path: "Keepsake", directoryHint: .isDirectory)
let ledgerURL = state.appending(path: "ledger.json")
let planURL = state.appending(path: "plan.json")
struct Issue: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
struct Album: Codable, Sendable {
  let path: String
  let ids: [String]
}
struct Plan: Decodable, Sendable {
  let photos: Int
  let unique: Int
  let albums: [Album]
  let designs: [Design]
  let review: [String]
}
struct Ledger: Codable {
  var collections = [String: String]()
  var members = [String: Set<String>]()
  var imports = [String: String]()
  var hashes = [String: String]()
  var completed = false
  func save() throws { try JSONEncoder().encode(self).write(to: ledgerURL, options: .atomic) }
  static func load() throws -> Self {
    try FileManager.default.fileExists(atPath: ledgerURL.path)
      ? JSONDecoder().decode(Self.self, from: Data(contentsOf: ledgerURL)) : Self()
  }
}

func items<T>(_ list: PHFetchResult<T>) -> [T] { (0..<list.count).map { list.object(at: $0) } }
func shortID(_ id: String) -> String { String(id.prefix(36)).uppercased() }

struct Library {
  var ledger: Ledger
  var assets = [String: PHAsset]()
  var created = 0, folders = 0, added = 0, imported = 0, skipped = 0
  var log: [String] = []
  let scheduled: Bool
  init(plan: Plan, scheduled: Bool) throws {
    self.scheduled = scheduled
    ledger = try Ledger.load()
    guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
      throw Issue("Full Photos access is required. Open Keepsake and allow access.")
    }
    let options = PHFetchOptions()
    options.includeAllBurstAssets = true
    options.includeHiddenAssets = false
    let required = Set(plan.albums.flatMap(\.ids) + plan.designs.flatMap { $0.frames.map(\.id) })
    let all = PHAsset.fetchAssets(with: .image, options: options)
    for i in 0..<all.count {
      let a = all.object(at: i)
      let id = shortID(a.localIdentifier)
      if required.contains(id) {
        guard assets[id] == nil, !a.isHidden else { throw Issue("Ambiguous photo reference") }
        assets[id] = a
      }
    }
    guard assets.count == required.count else {
      throw Issue(
        "PhotoKit matched \(assets.count) of \(required.count) selections. Waiting for the correct system library."
      )
    }
  }
  func check(_ actual: PHCollection?, _ path: String) throws {
    if let id = ledger.collections[path], actual?.localIdentifier != id {
      throw Issue("A managed collection moved or changed. Review \(path) before continuing.")
    }
  }
  func lookup(_ path: String) throws -> (PHCollectionList?, PHAssetCollection?) {
    let parts = path.split(separator: "/").map(String.init)
    guard parts.count == 2 else { throw Issue("Invalid album path") }
    let roots = items(PHCollectionList.fetchTopLevelUserCollections(with: nil)).filter {
      $0.localizedTitle == parts[0]
    }
    guard roots.isEmpty || (roots.count == 1 && roots[0] is PHCollectionList) else {
      throw Issue("Ambiguous folder \(parts[0])")
    }
    let root = roots.first as? PHCollectionList
    try check(root, parts[0])
    let children =
      root.map {
        items(PHCollection.fetchCollections(in: $0, options: nil)).filter {
          $0.localizedTitle == parts[1]
        }
      } ?? []
    guard children.isEmpty || (children.count == 1 && children[0] is PHAssetCollection) else {
      throw Issue("Ambiguous target \(path)")
    }
    let album = children.first as? PHAssetCollection
    try check(album, path)
    if let album, album.assetCollectionSubtype != .albumRegular {
      throw Issue("Only ordinary albums may receive photos")
    }
    return (root, album)
  }
  mutating func resolve(_ path: String) throws -> PHAssetCollection {
    let parts = path.split(separator: "/").map(String.init)
    var (folder, album) = try lookup(path)
    if folder == nil {
      try PHPhotoLibrary.shared().performChangesAndWait {
        _ = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: parts[0])
      }
      folder = try lookup(path).0
      folders += 1
    }
    guard let folder else { throw Issue("Could not verify folder \(parts[0])") }
    ledger.collections[parts[0]] = folder.localIdentifier
    if album == nil {
      try PHPhotoLibrary.shared().performChangesAndWait {
        guard let parent = PHCollectionListChangeRequest(for: folder) else { return }
        let new = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(
          withTitle: parts[1])
        parent.addChildCollections([new.placeholderForCreatedAssetCollection] as NSArray)
      }
      album = try lookup(path).1
      created += 1
    }
    guard let album else { throw Issue("Could not verify \(path)") }
    ledger.collections[path] = album.localIdentifier
    try ledger.save()
    return album
  }
  func members(_ target: PHAssetCollection) -> Set<String> {
    let opts = PHFetchOptions()
    opts.includeAllBurstAssets = true
    return Set(items(PHAsset.fetchAssets(in: target, options: opts)).map(\.localIdentifier))
  }
  func delta(_ path: String, _ list: [PHAsset], _ target: PHAssetCollection?) -> [PHAsset] {
    let present = target.map(members) ?? []
    let previous = ledger.members[path] ?? []
    var seen = Set<String>()
    return list.filter {
      !present.contains($0.localIdentifier) && !previous.contains($0.localIdentifier)
        && seen.insert($0.localIdentifier).inserted
    }
  }
  func preflight(_ plan: Plan) throws -> Int {
    var total = 0
    for a in plan.albums {
      let (_, target) = try lookup(a.path)
      if scheduled && (target == nil || ledger.collections[a.path] == nil) { continue }
      total += delta(a.path, a.ids.compactMap { assets[$0] }, target).count
    }
    if !scheduled { for path in editionPaths { _ = try lookup(path) } }
    return total
  }
  mutating func append(_ path: String, _ list: [PHAsset]) throws {
    if scheduled && ledger.collections[path] == nil {
      skipped += 1
      return
    }
    let target = try resolve(path)
    let new = delta(path, list, target)
    let wanted = Set(new.map(\.localIdentifier))
    if !new.isEmpty {
      try PHPhotoLibrary.shared().performChangesAndWait {
        PHAssetCollectionChangeRequest(for: target)?.addAssets(new as NSArray)
      }
    }
    guard let verified = try lookup(path).1 else { throw Issue("Missing album after update") }
    let present = members(verified)
    guard wanted.isSubset(of: present) else {
      throw Issue("Membership verification failed for \(path)")
    }
    ledger.members[path, default: []].formUnion(present.intersection(list.map(\.localIdentifier)))
    try ledger.save()
    added += new.count
    log.append("\(path)    +\(new.count)    \(present.count) total")
  }
  mutating func publish(_ designs: [Design]) throws {
    var known = [String: [PHAsset]]()
    let all = PHAsset.fetchAssets(with: .image, options: nil)
    for i in 0..<all.count {
      let a = all.object(at: i)
      for res in PHAssetResource.assetResources(for: a) {
        guard let filename = res.filename, filename.hasPrefix("Keepsake-") else { continue }
        known[filename, default: []].append(a)
      }
    }
    var prints = [PHAsset]()
    var walls = [PHAsset]()
    for d in designs {
      let file = d.file
      let hash = try digest(file)
      guard ledger.hashes[d.key] == hash else {
        throw Issue("Unexpected file content. Skipping import.")
      }
      let match = known[file.lastPathComponent] ?? []
      guard match.count <= 1 else { throw Issue("Duplicate edition filename detected") }
      var asset = match.first
      if let receipt = ledger.imports[d.key] {
        guard
          let existing = PHAsset.fetchAssets(withLocalIdentifiers: [receipt], options: nil)
            .firstObject
        else {
          skipped += 1
          continue
        }
        asset = existing
      } else if asset == nil {
        let box = Mutex<String?>(nil)
        try PHPhotoLibrary.shared().performChangesAndWait {
          let request = PHAssetCreationRequest.forAsset()
          let opts = PHAssetResourceCreationOptions()
          opts.originalFilename = file.lastPathComponent
          request.addResource(with: .photo, fileURL: file, options: opts)
          box.withLock { $0 = request.placeholderForCreatedAsset?.localIdentifier }
        }
        guard let id = box.withLock({ $0 }) else { throw Issue("Missing import confirmation") }
        ledger.imports[d.key] = id
        try ledger.save()
        asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        imported += 1
      }
      guard let asset else { throw Issue("Could not verify new edition") }
      ledger.imports[d.key] = asset.localIdentifier
      try ledger.save()
      if d.wallpaper { walls.append(asset) } else { prints.append(asset) }
    }
    for (path, images) in zip(editionPaths, [prints + walls, prints, walls]) where !images.isEmpty {
      try append(path, images)
    }
  }
}
let editionPaths = [
  "Family Editions/Collages", "Family Editions/Print Collection", "Family Editions/Wallpapers",
]
func digest(_ file: URL) throws -> String {
  SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map {
    String(format: "%02x", $0)
  }.joined()
}
