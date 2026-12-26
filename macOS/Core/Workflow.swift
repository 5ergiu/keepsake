import Foundation

enum Mode: String, Sendable {
  case plan, check, apply, scheduled, verify

  var changesAlbums: Bool { self == .apply || self == .scheduled }
  var canRequestAccess: Bool { self == .check || self == .apply }
}

func readPlan() throws -> Plan {
  try JSONDecoder().decode(Plan.self, from: Data(contentsOf: planURL))
}

func report(_ text: String) {
  print(text)
  fflush(nil)
  try? Data((text + "\n").utf8).write(to: state.appending(path: "status.txt"), options: .atomic)
}

/// The UI and launchd may start independent processes. Hold one advisory lock through
/// scanning, the PhotoKit preflight, and the final receipts, including any iCloud waits.
func withUpdateLock<T>(at directory: URL, _ body: () throws -> T) throws -> T {
  let fd = open(
    directory.appending(path: "update.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
  guard fd >= 0 else {
    throw Issue("Cannot open Keepsake’s state directory. Check setup and permissions.")
  }
  defer { close(fd) }
  guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Issue("Another update is running.") }
  return try body()
}

private func refreshPlan() throws -> Plan {
  guard let executable = Bundle.main.executableURL else {
    throw Issue("Missing application bundle.")
  }
  let tool = Process()
  tool.executableURL = executable.deletingLastPathComponent().appending(path: "Engine")
  try tool.run()
  tool.waitUntilExit()
  guard tool.terminationReason == .exit, tool.terminationStatus == 0 else {
    throw Issue("Catalog check failed. Verify the library, local profile and named people.")
  }
  return try readPlan()
}

extension Plan {
  var counts: String {
    "\(photos) photos · \(unique) selected · \(albums.count) albums"
  }
}

func run(_ mode: Mode) throws -> String {
  try withUpdateLock(at: state) {
    if mode == .scheduled, !(try Ledger.load()).completed {
      throw Issue("Complete the first run in Keepsake before scheduling updates.")
    }
    try storage()
    report("Checking the local photo catalog…")
    let plan = try refreshPlan()
    if mode == .plan { return plan.counts }

    var library = try Library(plan: plan, scheduled: mode == .scheduled)
    let pending = try library.preflight(plan)
    let summary = "\(plan.counts) · \(pending) additions pending"
    report(summary)
    if mode == .check { return "Verified in Photos · \(summary)" }
    if mode == .verify {
      guard pending == 0, library.ledger.completed else {
        throw Issue("The current plan has not been applied.")
      }
      for design in plan.designs {
        try autoreleasepool { try library.verifyEdition(design) }
      }
      return
        "Verified \(plan.unique) selections, \(plan.designs.count) editions · No additions pending"
    }
    return try library.update(plan, mode: mode)
  }
}

extension Library {
  fileprivate mutating func update(_ plan: Plan, mode: Mode) throws -> String {
    guard mode.changesAlbums else { throw Issue("Read-only command.") }
    for album in plan.albums {
      let selections = try album.ids.map { id in
        guard let asset = assets[id] else {
          throw Issue("A selected photo is no longer available.")
        }
        return asset
      }
      try append(album.path, selections)
    }

    // Only the explicit foreground command may fetch full-resolution media or publish.
    if mode == .apply {
      for (index, design) in plan.designs.enumerated() {
        report("Preparing edition \(index + 1) of \(plan.designs.count) · \(design.name)")
        try autoreleasepool { try export(design) }
      }
      report("Checking editions in Photos…")
      try publish(plan.designs)
    }
    guard try preflight(plan) == 0 else { throw Issue("Album verification found pending items.") }
    if mode == .apply {
      ledger.completed = true
      try ledger.save()
    }

    // Keep these first three lines aggregate-only for the monthly review.
    let result =
      "\(folders) folders and \(created) albums created · \(added) memberships added · \(imported) editions imported · \(skipped) skipped"
    let lines = [Date().formatted(), plan.counts, result] + log
    let reportURL = state.appending(path: mode == .scheduled ? "scheduled.txt" : "report.txt")
    try Data(lines.joined(separator: "\n").utf8).write(to: reportURL, options: .atomic)
    return result
  }
}
