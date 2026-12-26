import CryptoKit
import Foundation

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

func digest(_ file: URL) throws -> String {
  digest(try Data(contentsOf: file, options: .mappedIfSafe))
}

func digest(_ data: Data) -> String {
  hexDigest(SHA256.hash(data: data))
}

func hexDigest(_ bytes: SHA256Digest) -> String {
  bytes.map { String(format: "%02x", $0) }.joined()
}
