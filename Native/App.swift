import Combine
import Photos
import SwiftUI

enum Mode: String, Sendable { case plan, check, apply, scheduled, verify }
func report(_ text: String) {
  let line = text + "\n"
  print(text)
  fflush(nil)
  try? Data(line.utf8).write(to: state.appending(path: "status.txt"), options: .atomic)
}
func readPlan() throws -> Plan {
  try JSONDecoder().decode(Plan.self, from: Data(contentsOf: planURL))
}
func run(_ mode: Mode) throws -> String {
  let lock = open(state.appending(path: "update.lock").path, O_CREAT | O_RDWR, 0o600)
  guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
    if lock >= 0 { close(lock) }
    throw Issue("Another update is running.")
  }
  defer { close(lock) }
  let scheduled = mode == .scheduled
  if scheduled, !(try Ledger.load()).completed {
    throw Issue("Complete the first run in Keepsake before scheduling updates.")
  }
  try storage()
  report("Checking the local photo catalog…")
  let tool = Process()
  tool.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appending(
    path: "Engine")
  try tool.run()
  tool.waitUntilExit()
  guard tool.terminationStatus == 0 else {
    throw Issue("Catalog check failed. Verify the library and named people before retrying.")
  }
  let plan = try readPlan()
  let counts = "\(plan.photos) photos · \(plan.unique) selected · \(plan.albums.count) albums"
  if mode == .plan { return counts }
  var library = try Library(plan: plan, scheduled: scheduled)
  let pending = try library.preflight(plan)
  report("\(counts) · \(pending) additions pending")
  if mode == .check { return "Verified in Photos · \(counts) · \(pending) additions pending" }
  if mode == .verify {
    guard pending == 0, library.ledger.completed else {
      throw Issue("There are pending additions.")
    }
    for d in plan.designs {
      guard let id = library.ledger.imports[d.key],
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).count == 1,
        try digest(d.file) == library.ledger.hashes[d.key]
      else { throw Issue("An edition is missing.") }
      try autoreleasepool { try d.verifyAndPrint() }
    }
    return
      "Verified \(plan.unique) selections, \(plan.designs.count) editions · No additions pending"
  }
  for a in plan.albums {
    try library.append(a.path, a.ids.compactMap { library.assets[$0] })
  }
  if mode == .apply {
    for (i, d) in plan.designs.enumerated() {
      report("Preparing edition \(i+1) of \(plan.designs.count) · \(d.name)")
      try autoreleasepool { try library.export(d) }
    }
    report("Adding new editions to Photos…")
    try library.publish(plan.designs)
    library.ledger.completed = true
    try library.ledger.save()
  }
  guard try library.preflight(plan) == 0 else {
    throw Issue("Album verification found pending items")
  }
  let summary =
    "\(library.folders) folders and \(library.created) albums created · \(library.added) memberships added · \(library.imported) editions imported · \(library.skipped) skipped"
  let lines = [Date().formatted(), counts, summary] + library.log
  try Data(lines.joined(separator: "\n").utf8).write(
    to: state.appending(path: scheduled ? "scheduled.txt" : "report.txt"), options: .atomic)
  return summary
}

@MainActor
final class Model: ObservableObject {
  @Published var plan = try? readPlan()
  @Published var busy = false
  @Published var status = "Ready to review"
  @Published var review = [NSImage]()
  func start(_ mode: Mode, exitWhenDone: Bool = false) {
    guard !busy else { return }
    busy = true
    status = "Checking access…"
    Task {
      do {
        if mode != .plan {
          var auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
          if auth == .notDetermined && mode != .scheduled && mode != .verify {
            report("Waiting for Photos permission")
            auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
          }
          guard auth == .authorized else {
            throw Issue("Allow full Photos access for Keepsake in Privacy & Security.")
          }
        }
        let text = try await Task.detached(priority: .utility) { try run(mode) }.value
        plan = try? readPlan()
        status = text
        report(text)
        busy = false
        if exitWhenDone { exit(0) }
      } catch {
        status = error.localizedDescription
        report(status)
        busy = false
        if exitWhenDone { exit(1) }
      }
    }
  }
  func showReview() {
    guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else {
      status = "Check access before reviewing."
      return
    }
    let ids = Set(plan?.review ?? [])
    let opts = PHImageRequestOptions()
    opts.isNetworkAccessAllowed = false
    opts.isSynchronous = true
    opts.deliveryMode = .fastFormat
    review = []
    let result = PHAsset.fetchAssets(with: .image, options: nil)
    for i in 0..<result.count {
      let a = result.object(at: i)
      if ids.contains(shortID(a.localIdentifier)) {
        PHImageManager.default().requestImage(
          for: a, targetSize: CGSize(width: 400, height: 400), contentMode: .aspectFit,
          options: opts
        ) { img, _ in
          if let img { self.review.append(img) }
        }
      }
    }
    status =
      "\(review.count) of \(ids.count) milestone photos available locally · No identity assigned"
  }
}
struct Dashboard: View {
  @ObservedObject var model: Model
  @State private var section = "Library"
  let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 18) {
        Image(systemName: "rectangle.stack.fill").font(.largeTitle).foregroundStyle(.teal)
        Text("Keepsake").font(.system(size: 29, weight: .medium, design: .serif))
        ForEach(["Library", "Editions", "Review"], id: \.self) { s in
          Button {
            section = s
            if s == "Review" { model.showReview() }
          } label: {
            Label(
              s,
              systemImage: s == "Library"
                ? "photo.on.rectangle.angled" : s == "Editions" ? "square.grid.2x2" : "calendar"
            )
            .padding(9).frame(maxWidth: .infinity, alignment: .leading).background(
              section == s ? Color.teal.opacity(0.17) : Color.clear, in: .rect(cornerRadius: 8))
          }.buttonStyle(.plain)
        }
        Spacer()
        Button("Open exports") { NSWorkspace.shared.open(exports) }
        Button("View report") { NSWorkspace.shared.open(state.appending(path: "report.txt")) }
        Label("On this Mac", systemImage: "lock").foregroundStyle(.secondary).font(.caption)
      }.padding(22).frame(width: 202).background(.thinMaterial)
      Divider()
      VStack(alignment: .leading, spacing: 18) {
        Text(
          section == "Library"
            ? "Family library" : section == "Review" ? "Milestone review" : "Family editions"
        ).font(.system(size: 32, weight: .medium, design: .serif))
        if let plan = model.plan {
          Text(
            "\(plan.photos) photographs    /    \(plan.unique) selected    /    \(plan.designs.count) designs"
          ).foregroundStyle(.secondary)
          Divider()
          ScrollView {
            if section == "Library" {
              LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(plan.albums, id: \.path) { album in
                  HStack {
                    Text(album.path.replacingOccurrences(of: "/", with: "   /   "))
                    Spacer()
                    Text(String(album.ids.count)).monospacedDigit().foregroundStyle(.secondary)
                  }.padding(.vertical, 4)
                }
              }
            } else if section == "Editions" {
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 160))], spacing: 16) {
                ForEach(plan.designs, id: \.key) { d in
                  Button {
                    NSWorkspace.shared.open(d.file)
                  } label: {
                    VStack {
                      if let image = NSImage(contentsOf: d.file) {
                        Image(nsImage: image).resizable().scaledToFit().frame(height: 150)
                      } else {
                        Image(systemName: "photo").font(.title).frame(height: 110)
                      }
                      Text(d.name)
                      Text("\(d.width) × \(d.height)").font(.caption).foregroundStyle(.secondary)
                    }
                  }.buttonStyle(.plain)
                }
              }
            } else {
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 145))]) {
                ForEach(model.review.indices, id: \.self) { i in
                  Image(nsImage: model.review[i]).resizable().scaledToFit().frame(height: 145)
                }
              }
            }
          }
        } else {
          Spacer()
          Text("Scan the local library to prepare your selections.")
          Spacer()
        }
        Divider()
        HStack {
          if model.busy { ProgressView().controlSize(.small) }
          Text(model.status).font(.callout).foregroundStyle(.secondary)
        }.frame(minHeight: 32)
        HStack {
          Button("Scan") { model.start(.plan) }
          Button("Check access") { model.start(.check) }
          Button("Verify") { model.start(.verify) }
          Spacer()
          Button("Update albums & editions") { model.start(.apply) }.buttonStyle(.borderedProminent)
            .tint(.teal)
        }.disabled(model.busy)
      }.padding(26).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }.frame(minWidth: 815, minHeight: 555).onReceive(timer) { _ in
      if model.busy,
        let text = try? String(contentsOf: state.appending(path: "status.txt"), encoding: .utf8)
      {
        model.status = text.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
  }
}

@main struct Keepsake {
  @MainActor static func main() {
    umask(0o077)
    let app = NSApplication.shared
    let model = Model()
    if let arg = CommandLine.arguments.dropFirst().first(where: { $0.hasPrefix("--") }),
      let mode = Mode(rawValue: String(arg.dropFirst(2)))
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
      contentRect: NSRect(x: 0, y: 0, width: 935, height: 670),
      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false
    )
    window.isReleasedWhenClosed = false
    window.title = "Keepsake"
    window.contentView = NSHostingView(rootView: Dashboard(model: model))
    window.center()
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    app.run()
  }
}
