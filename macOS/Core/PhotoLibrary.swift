import Foundation
import Photos
import Synchronization

private func items<T>(_ list: PHFetchResult<T>) -> [T] {
  (0..<list.count).map { list.object(at: $0) }
}
func shortID(_ id: String) -> String { String(id.prefix(36)).uppercased() }

struct Library {
  var ledger: Ledger
  var assets = [String: PHAsset]()
  var created = 0, folders = 0, added = 0, imported = 0, skipped = 0
  var log: [String] = []
  let scheduled: Bool
  private(set) var withheld = Set<String>()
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
    guard !required.isEmpty else { return }
    let aliases = Dictionary(grouping: required, by: shortID)
    let all = PHAsset.fetchAssets(with: .image, options: options)
    for index in 0..<all.count {
      let asset = all.object(at: index)
      guard let ids = aliases[shortID(asset.localIdentifier)] else { continue }
      for id in ids {
        guard assets[id] == nil, !asset.isHidden else { throw Issue("Ambiguous photo reference") }
        assets[id] = asset
      }
    }
    guard assets.count == required.count else {
      throw Issue(
        "PhotoKit matched \(assets.count) of \(required.count) selections. Waiting for the correct system library."
      )
    }
  }
  // Check ordinary albums across folders before creating a new automatic destination.
  // Never claim an unmanaged album just because its title or its photos match.
  mutating func checkDestinations(_ plan: Plan) throws {
    let fresh = try plan.albums.filter { album in
      let eligible = try ledger.permits(album, scheduled: scheduled)
      return eligible && album.storyKey != nil && ledger.collections[album.path] == nil
    }
    guard !fresh.isEmpty else { return }
    let candidates = fresh.map { album in
      (album.path, Set(album.ids.compactMap { assets[$0]?.localIdentifier }))
    }
    let albums = PHAssetCollection.fetchAssetCollections(
      with: .album, subtype: .albumRegular, options: nil)
    for index in 0..<albums.count {
      let existing = albums.object(at: index)
      for (path, _) in candidates {
        if let title = existing.localizedTitle,
          title.caseInsensitiveCompare(String(path.split(separator: "/").last!)) == .orderedSame
        {
          withheld.insert(path)
        }
      }
      // Estimated counts can be stale during iCloud sync. Limit enumeration using the
      // actual PhotoKit result count, then compare only similarly sized collections.
      let options = PHFetchOptions()
      options.includeAllBurstAssets = true
      options.includeHiddenAssets = false
      let result = PHAsset.fetchAssets(in: existing, options: options)
      let relevant = candidates.filter { _, ids in
        min(result.count, ids.count) * 5 >= max(result.count, ids.count) * 4
      }
      guard !relevant.isEmpty else { continue }
      let contents = Set(items(result).map(\.localIdentifier))
      for (path, ids) in relevant where Self.overlaps(ids, contents) { withheld.insert(path) }
    }
    skipped += withheld.count
    log += withheld.sorted().map { "Review existing album before creating " + $0 }
  }

  static func overlaps(_ first: Set<String>, _ second: Set<String>) -> Bool {
    !first.isEmpty && first.intersection(second).count * 5 >= max(first.count, second.count) * 4
  }

  private func check(_ actual: PHCollection?, _ path: String) throws {
    if let id = ledger.collections[path], actual?.localIdentifier != id {
      throw Issue("A managed collection moved or changed. Review \(path) before continuing.")
    }
  }
  func lookup(_ path: String) throws -> (PHCollectionList?, PHAssetCollection?) {
    let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty }) else {
      throw Issue("Invalid album path: \(path)")
    }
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
      throw Issue("Only ordinary albums may receive photos: \(path)")
    }
    return (root, album)
  }
  private mutating func resolve(_ path: String, storyKey: String?) throws -> PHAssetCollection {
    let newStory = storyKey != nil && ledger.collections[path] == nil
    var (folder, album) = try lookup(path)
    guard !newStory || album == nil else { throw Issue("A story destination is already occupied.") }
    let parts = path.split(separator: "/").map(String.init)
    if folder == nil {
      guard !scheduled || newStory else { throw Issue("Missing managed folder \(parts[0])") }
      let receipt = Mutex<String?>(nil)
      try PHPhotoLibrary.shared().performChangesAndWait {
        let request = PHCollectionListChangeRequest.creationRequestForCollectionList(
          withTitle: parts[0])
        receipt.withLock { $0 = request.placeholderForCreatedCollectionList.localIdentifier }
      }
      folder = try lookup(path).0
      guard let folder, folder.localIdentifier == receipt.withLock({ $0 }) else {
        throw Issue("Could not verify the new folder \(parts[0])")
      }
      folders += 1
    }
    guard let folder else { throw Issue("Could not verify folder \(parts[0])") }
    if album == nil {
      guard !scheduled || newStory, folder.canPerform(.addContent) else {
        throw Issue("Could not add an album to \(parts[0])")
      }
      let receipt = Mutex<String?>(nil)
      try PHPhotoLibrary.shared().performChangesAndWait {
        guard let parent = PHCollectionListChangeRequest(for: folder) else { return }
        let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(
          withTitle: parts[1])
        let placeholder = request.placeholderForCreatedAssetCollection
        parent.addChildCollections([placeholder] as NSArray)
        receipt.withLock { $0 = placeholder.localIdentifier }
      }
      let (verifiedFolder, verifiedAlbum) = try lookup(path)
      guard let verifiedAlbum, verifiedFolder?.localIdentifier == folder.localIdentifier,
        verifiedAlbum.localIdentifier == receipt.withLock({ $0 })
      else { throw Issue("Could not verify the new album \(path)") }
      album = verifiedAlbum
      created += 1
    }
    guard let album else { throw Issue("Could not verify \(path)") }
    if ledger.collections[parts[0]] != folder.localIdentifier
      || ledger.collections[path] != album.localIdentifier
    {
      ledger.collections[parts[0]] = folder.localIdentifier
      ledger.collections[path] = album.localIdentifier
      if let storyKey {
        if ledger.storyPaths == nil { ledger.storyPaths = [:] }
        ledger.storyPaths?[storyKey] = path
      }
      try ledger.save()
    }
    return album
  }
  func members(_ target: PHAssetCollection) -> Set<String> {
    let options = PHFetchOptions()
    options.includeAllBurstAssets = true
    options.includeHiddenAssets = false
    return Set(items(PHAsset.fetchAssets(in: target, options: options)).map(\.localIdentifier))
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
      guard !withheld.contains(a.path), try ledger.permits(a, scheduled: scheduled) else {
        continue
      }
      let (_, target) = try lookup(a.path)
      total += delta(a.path, a.ids.compactMap { assets[$0] }, target).count
    }
    if !scheduled { for path in editionPaths { _ = try lookup(path) } }
    return total
  }
  mutating func append(_ path: String, _ list: [PHAsset], storyKey: String? = nil) throws {
    if withheld.contains(path) { return }
    if scheduled && storyKey == nil && ledger.collections[path] == nil {
      skipped += 1
      log.append("Foreground setup needed for " + path)
      return
    }
    let target = try resolve(path, storyKey: storyKey)
    let new = delta(path, list, target)
    let wanted = Set(new.map(\.localIdentifier))
    if !new.isEmpty {
      guard target.canPerform(.addContent) else {
        throw Issue("Could not add photos to \(path)")
      }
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
}

let editionPaths = [
  "Family Editions/Collages", "Family Editions/Print Collection", "Family Editions/Wallpapers",
]
