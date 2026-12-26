import Foundation
import FoundationModels

struct Story: Decodable, Sendable {
  enum Kind: String, Decodable, Sendable { case milestone, holiday, trip, day, year }
  let kind: Kind
  let day, folder: String
  let age: Int
  let smiling, together: Bool
  let ids: [String]

  // A change in the best day must never put an unrelated event in a pinned album.
  var key: String { "\(kind.rawValue)-\(day.prefix(7))" }

  var stamp: String {
    let parts = day.split(separator: "-")
    guard parts.count >= 2, let month = Int(parts[1]), (1...12).contains(month) else {
      return day
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = Locale(identifier: "en_US")
    let name = calendar.monthSymbols[month - 1]
    let prefix = parts.count == 3 ? "\(Int(parts[2]) ?? 0) " : ""
    return "\(prefix)\(name) \(parts[0])"
  }

  // The model chooses among fact-checked titles. Dates and paths are always assembled locally.
  var titles: [String] {
    switch kind {
    case .milestone:
      let count = age >= 12 ? age / 12 : age
      let formatter = NumberFormatter()
      formatter.locale = Locale(identifier: "en_US")
      formatter.numberStyle = .spellOut
      let number = formatter.string(from: NSNumber(value: count)) ?? String(count)
      let unit = (age >= 12 ? "Year" : "Month") + (count == 1 ? "" : "s")
      let label = "\(number.capitalized) \(unit)"
      return ["\(label) Old", "\(label) of Growing Up", "\(label) in Pictures"]
    case .holiday:
      return ["Christmas", "Christmas Memories", "Our Christmas"]
    case .trip:
      return ["A Day Away", "A Change of Scenery", "On the Road"]
    case .year:
      return ["The Year in Pictures", "Our Family Year", "A Year of Memories"]
    case .day:
      var options = ["A Day to Remember", "Family Moments", "One Fine Day"]
      if together { options.insert("A Day Together", at: 0) }
      if smiling { options.append("Little Smiles") }
      return options
    }
  }

  var prompt: String {
    """
    Choose the most fitting album title for a \(kind.rawValue) story with \(ids.count) photographs.
    Smiles in several frames: \(smiling). Family members together: \(together).
    Return exactly one of these titles, with no punctuation or commentary:
    \(titles.joined(separator: "\n"))
    """
  }
}

enum LocalNaming {
  static var status: String {
    switch SystemLanguageModel.default.availability {
    case .available: "Apple Intelligence is ready"
    case .unavailable(.appleIntelligenceNotEnabled): "Apple Intelligence is off"
    case .unavailable(.modelNotReady): "Apple Intelligence isn’t ready yet"
    default: "Apple Intelligence is unavailable"
    }
  }

  static func choose(_ prompt: String) async -> String? {
    let model = SystemLanguageModel.default
    guard model.isAvailable, model.supportsLocale(Locale(identifier: "en_US")) else { return nil }
    let session = LanguageModelSession(
      model: model,
      instructions:
        "You edit family photo books. Choose one supplied English title for the stated facts.")
    let options = GenerationOptions(maximumResponseTokens: 24)
    return try? await session.respond(to: prompt, options: options).content
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

struct StoryBook: Codable, Sendable {
  struct Entry: Codable, Sendable {
    let day, path: String
    let intelligent: Bool
  }
  let from: String
  var entries = [String: Entry]()
  static let file = state.appending(path: "stories.json")

  static func month(_ date: Date, offset: Int = 0) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let shifted = calendar.date(byAdding: .month, value: offset, to: date) ?? date
    let parts = calendar.dateComponents([.year, .month], from: shifted)
    return String(format: "%04d-%02d-01", parts.year!, parts.month!)
  }

  static func load(now: Date, at file: URL = file) throws -> Self {
    guard FileManager.default.fileExists(atPath: file.path) else {
      return Self(from: month(now, offset: -1))
    }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
  }

  mutating func name(_ plan: Plan, using choose: @Sendable (String) async -> String?) async throws {
    var used = Set(entries.values.map { $0.path.lowercased() })
    for story in plan.stories ?? [] where entries[story.key] == nil {
      let choice = await choose(story.prompt)
      let accepted = story.titles.first { $0 == choice }
      let path = "\(story.folder)/\(accepted ?? story.titles[0]) · \(story.stamp)"
      guard used.insert(path.lowercased()).inserted else {
        throw Issue("Conflicting story titles.")
      }
      entries[story.key] = Entry(day: story.day, path: path, intelligent: accepted != nil)
    }
  }

  func resolve(_ source: Plan) throws -> Plan {
    var plan = source
    var paths = Set(plan.albums.map { $0.path.lowercased() })
    for story in source.stories ?? [] {
      guard let entry = entries[story.key], entry.day == story.day else { continue }
      guard entry.path.split(separator: "/", omittingEmptySubsequences: false).count == 2,
        !entry.path.contains(where: { $0.isNewline }),
        paths.insert(entry.path.lowercased()).inserted
      else { throw Issue("A story conflicts with another album. Review your profile.") }
      plan.albums.append(Album(path: entry.path, ids: story.ids, storyKey: story.key))
    }
    plan.unique = Set(plan.albums.flatMap(\.ids)).count
    return plan
  }
}
