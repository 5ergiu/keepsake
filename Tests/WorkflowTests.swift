import Foundation

@main struct WorkflowTests {
  static func main() throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    for mode in [Mode.plan, .check, .verify] { precondition(!mode.changesAlbums) }
    precondition(Mode.scheduled.changesAlbums && !Mode.scheduled.canRequestAccess)
    precondition(Mode.apply.changesAlbums && Mode.apply.canRequestAccess)
    precondition(Mode.check.canRequestAccess && !Mode.verify.canRequestAccess)
    try withUpdateLock(at: directory) {
      do {
        try withUpdateLock(at: directory) {}
        preconditionFailure("Expected a busy lock")
      } catch is Issue {}
    }
    do {
      try withUpdateLock(at: directory) { throw Issue("Simulated interruption") }
    } catch is Issue {}
    try withUpdateLock(at: directory) {}
    print("Validated scheduled access and exclusive updates")
  }
}
