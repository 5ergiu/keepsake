import AppKit
import SwiftUI

@main
struct Keepsake {
  @MainActor static func main() {
    umask(0o077)
    let app = NSApplication.shared
    let model = Model()
    if let argument = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("--") }),
      let mode = Mode(rawValue: String(argument.dropFirst(2)))
    {
      app.setActivationPolicy(.accessory)
      model.start(mode, exitWhenDone: true)
      app.run()
      return
    }

    app.setActivationPolicy(.regular)
    let menu = NSMenu()
    let item = NSMenuItem()
    menu.addItem(item)
    let actions = NSMenu()
    actions.addItem(
      withTitle: "Quit Keepsake", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
    )
    item.submenu = actions
    app.mainMenu = menu

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1180, height: 790),
      styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
      backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.title = "Keepsake"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.isMovableByWindowBackground = true
    window.contentMinSize = NSSize(width: 865, height: 590)
    let latest = MonthlyReport.load()
    let needsReview = latest.map { $0.attention || $0.isStale(on: Date()) } ?? false
    let monthly = needsReview || CommandLine.arguments.contains("--enable-alerts")
    let hosting = NSHostingView(
      rootView: Dashboard(model: model, section: monthly ? .monthly : .library))
    hosting.safeAreaRegions = []
    window.contentView = hosting
    let delegate = KeepsakeDelegate(window: window)
    app.delegate = delegate
    window.center()
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    withExtendedLifetime(delegate) { app.run() }
  }
}

private final class KeepsakeDelegate: NSObject, NSApplicationDelegate {
  private let window: NSWindow

  init(window: NSWindow) { self.window = window }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    if !hasVisibleWindows { window.makeKeyAndOrderFront(nil) }
    return true
  }
}
