import Foundation

@main struct WorkflowTests {
  static func main() async throws { try await checks() }
  static func checks() async throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    for mode in [Mode.plan, .check, .verify, .previewMonth] { precondition(!mode.changesAlbums) }
    precondition(Mode.scheduled.changesAlbums && !Mode.scheduled.canRequestAccess)
    precondition(Mode.apply.changesAlbums && Mode.apply.canRequestAccess)
    precondition(Mode.check.canRequestAccess && !Mode.verify.canRequestAccess)
    try await withUpdateLock(at: directory) {
      do {
        try await withUpdateLock(at: directory) {}
        preconditionFailure("Expected a busy lock")
      } catch is Issue {}
    }
    do {
      try await withUpdateLock(at: directory) { throw Issue("Simulated interruption") }
    } catch is Issue {}
    try await withUpdateLock(at: directory) {}
    precondition(Mode.previewMonth.monthly && !Mode.previewMonth.canRequestAccess)
    try await checkStories(directory)
    print("Validated scheduled access, story naming, receipts, reports and exclusive updates")
  }

  static func checkStories(_ directory: URL) async throws {
    let source = URL(fileURLWithPath: CommandLine.arguments[2])
    let stories = try JSONDecoder().decode([Story].self, from: Data(contentsOf: source))
    let fixture = Plan(photos: 5, unique: 0, albums: [], designs: [], review: [], stories: stories)
    let story = stories[0]
    precondition(story.key == "milestone-2020-02")
    precondition(!story.prompt.contains(story.ids[0]) && !story.prompt.contains(story.folder))
    var book = StoryBook(from: "2020-02-01")
    try await book.name(fixture) { _ in "Six Months in Pictures" }
    let file = directory.appending(path: "stories.json")
    try JSONEncoder().encode(book).write(to: file)
    var restored = try StoryBook.load(now: Date(), at: file)
    try await restored.name(fixture) { _ in preconditionFailure("Re-requested a saved title") }
    let resolved = try restored.resolve(fixture)
    let album = resolved.albums[0]
    precondition(
      resolved.unique == 3 && album.path == "Milestones/Six Months in Pictures · February 2020")
    precondition(restored.entries[story.key]?.intelligent == true)
    for result in [nil, "../Unexpected", "Unknown Place", "Line\nBreak"] as [String?] {
      var fallback = StoryBook(from: "2020-02-01")
      try await fallback.name(fixture) { _ in result }
      let safe = try fallback.resolve(fixture)
      precondition(safe.albums[0].path == "Milestones/Six Months Old · February 2020")
      precondition(fallback.entries[story.key]?.intelligent == false)
    }
    var collision = fixture
    collision.albums = [album]
    do {
      _ = try restored.resolve(collision)
      preconditionFailure("Accepted conflicting paths")
    } catch is Issue {}
    let legacy = #"{"collections":{},"members":{},"imports":{},"hashes":{},"completed":true}"#
    var ledger = try JSONDecoder().decode(Ledger.self, from: Data(legacy.utf8))
    let ordinary = Album(path: "Test/Album", ids: [])
    let permitted = try ledger.permits(album, scheduled: true)
    let untracked = try ledger.permits(ordinary, scheduled: true)
    precondition(permitted && !untracked && ledger.completed)
    ledger.storyPaths = [story.key: album.path]
    ledger.collections[album.path] = "existing"
    let repeatAllowed = try ledger.permits(album, scheduled: true)
    precondition(repeatAllowed)
    ledger.storyPaths?[story.key] = "Another/Path"
    do {
      _ = try ledger.permits(album, scheduled: true)
      preconditionFailure("Accepted a remapped story")
    } catch is Issue {}
    precondition(Library.overlaps(["1", "2", "3", "4"], ["1", "2", "3", "4", "5"]))
    precondition(!Library.overlaps(["1", "3"], ["1", "2", "3", "4", "5"]))
    let report = directory.appending(path: "report.json")
    try MonthlyReport.save(["Today", "Test failure"], attention: true, at: report)
    guard let saved = MonthlyReport.load(at: report) else { preconditionFailure() }
    precondition(saved.attention && !saved.isStale(on: Date()))
    precondition(saved.isStale(on: Date().addingTimeInterval(40 * 86400)))
  }
}
