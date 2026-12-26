import AppKit
import Observation
import Photos

@MainActor
@Observable
final class Model {
  private(set) var plan: Plan?
  private(set) var loading = true
  private(set) var activity: Activity = .ready
  private(set) var authorization: PHAuthorizationStatus = .notDetermined
  private(set) var previewRevision = 0

  enum Activity {
    case ready
    case working(String)
    case finished(String)
    case failed(String)

    var busy: Bool {
      if case .working = self { return true }
      return false
    }
  }

  private let previews = PreviewLoader()
  private let fixture: (photos: [String: NSImage], editions: [String: NSImage])?
  private var monitoring: Task<Void, Never>?

  init() { fixture = nil }

  init(
    plan: Plan?, photos: [String: NSImage] = [:], editions: [String: NSImage] = [:],
    hasPhotosAccess: Bool = true
  ) {
    self.plan = plan
    fixture = (photos, editions)
    loading = false
    authorization = hasPhotosAccess ? .authorized : .denied
  }

  var hasPhotosAccess: Bool { authorization == .authorized }

  func load() async {
    guard loading, fixture == nil else { return }
    refreshAuthorization()
    let saved = await Task.detached(priority: .utility) { try? readPlan() }.value
    guard !Task.isCancelled else { return }
    if loading { plan = saved }
    loading = false
  }

  func refreshAuthorization() {
    guard fixture == nil else { return }
    authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
  }

  func openAccessSettings() {
    guard fixture == nil,
      let link = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")
    else { return }
    NSWorkspace.shared.open(link)
  }

  func open(_ file: URL) {
    guard fixture == nil else { return }
    if !NSWorkspace.shared.open(file), !activity.busy {
      activity = .failed("Couldn’t open \(file.lastPathComponent).")
    }
  }

  func start(_ mode: Mode, exitWhenDone: Bool = false) {
    guard !activity.busy, fixture == nil else { return }
    activity = .working(mode == .plan ? "Preparing your selections…" : "Checking Photos access…")
    Task {
      do {
        if mode != .plan {
          refreshAuthorization()
          if authorization == .notDetermined && mode.canRequestAccess {
            activity = .working("Waiting for Photos permission…")
            report("Waiting for Photos permission")
            authorization = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
          }
          guard hasPhotosAccess else {
            throw Issue("Allow full Photos access for Keepsake in Privacy & Security.")
          }
        }
        if !exitWhenDone { monitorProgress() }
        let (message, saved) = try await Task.detached(priority: .utility) {
          let message = try await run(mode)
          return (message, try? readPlan())
        }.value
        monitoring?.cancel()
        if !exitWhenDone {
          await previews.invalidate()
          plan = saved
          loading = false
          previewRevision += 1
        }
        if mode == .scheduled, MonthlyReport.load()?.attention == true {
          await MonthlyReport.notify()
        }
        activity = .finished(message)
        report(message)
        if exitWhenDone { exit(0) }
      } catch {
        monitoring?.cancel()
        if mode == .scheduled {
          try? MonthlyReport.save(
            [Date().formatted(), "Update failed", error.localizedDescription], attention: true)
          await MonthlyReport.notify()
        }
        activity = .failed(error.localizedDescription)
        report(error.localizedDescription)
        if exitWhenDone { exit(1) }
      }
    }
  }

  private func monitorProgress() {
    monitoring = Task { [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        let text = await Task.detached(priority: .utility) {
          try? String(contentsOf: state.appending(path: "status.txt"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
        guard !Task.isCancelled, self?.activity.busy == true else { return }
        if let text, !text.isEmpty { self?.activity = .working(text) }
      }
    }
  }

  func fixtureImage(for source: PreviewSource) -> NSImage? {
    guard let fixture else { return nil }
    switch source {
    case .photos(let ids, _):
      guard hasPhotosAccess else { return nil }
      return ids.lazy.compactMap { fixture.photos[$0] }.first
    case .edition(let key, _):
      return fixture.editions[key]
    }
  }

  func image(for source: PreviewSource) async -> CGImage? {
    guard fixture == nil else { return nil }
    switch source {
    case .photos(let ids, let pixels):
      guard hasPhotosAccess else { return nil }
      for id in ids {
        guard !Task.isCancelled else { return nil }
        if let image = await previews.photo(id, pixels: pixels) { return image }
      }
      return nil
    case .edition(_, let file):
      return await previews.edition(file)
    }
  }
}
