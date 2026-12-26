import SwiftUI
import UserNotifications

struct Monthly: View {
  let model: Model
  let palette: Palette
  @State private var alerts: UNAuthorizationStatus = .notDetermined
  @State private var latest: MonthlyReport?
  @State private var book: StoryBook?
  @State private var naming = ""
  @State private var alertError = false

  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      HStack {
        Label(naming, systemImage: "sparkles")
          .font(.headline)
        Spacer()
        Button("Preview next update") { model.start(.previewMonth) }
          .disabled(model.activity.busy)
          .help("Check the monthly plan without changing Photos")
      }
      Text(
        "Names are chosen on this Mac. If the model is unavailable, Keepsake uses a date and a descriptive title. Saved names stay fixed."
      )
      .foregroundStyle(palette.muted).fixedSize(horizontal: false, vertical: true)
      VStack(alignment: .leading, spacing: 9) {
        if let latest {
          let attention = latest.attention || latest.isStale(on: Date())
          Label(
            latest.isStale(on: Date())
              ? "Monthly update overdue"
              : (latest.attention ? "Review needed" : "Last monthly update"),
            systemImage: attention ? "exclamationmark.circle" : "checkmark.circle"
          )
          .font(.headline).foregroundStyle(attention ? palette.error : palette.accent)
          Text(latest.date.formatted()).foregroundStyle(palette.muted)
          ForEach(Array(latest.lines.dropFirst().prefix(3).enumerated()), id: \.offset) { _, line in
            Text(line).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          }
          if latest.lines.count > 4 {
            Button("Open full report") { model.open(state.appending(path: "scheduled.txt")) }
          }
        } else {
          Label("Waiting for the first monthly report", systemImage: "calendar").font(.headline)
          Text(
            "Scheduled updates add selections to managed albums and create new stories for completed months."
          )
        }
        Divider()
        if alerts == .denied {
          Text("To receive alerts, enable Keepsake in System Settings → Notifications.")
        } else if alerts == .notDetermined {
          Button("Enable alerts for problems") {
            Task { await requestAlerts() }
          }
        } else {
          Label("Alerts for problems are on", systemImage: "bell")
        }
        if alertError {
          Text("Couldn’t request notifications. Check System Settings.").foregroundStyle(
            palette.error)
        }
      }
      .padding(20).frame(maxWidth: .infinity, alignment: .leading).background(
        palette.panel, in: .rect(cornerRadius: 12))
      if let plan = model.plan {
        let stories = plan.albums.filter { $0.storyKey != nil }
        Text("Automatic stories").font(.system(size: 24, design: .serif))
        if stories.isEmpty {
          Text(
            "No qualifying stories yet. The next scan will look for milestones, holidays, trips and standout family days."
          )
          .foregroundStyle(palette.muted)
        }
        ForEach(stories, id: \.path) { album in
          HStack {
            Text(album.path.replacingOccurrences(of: "/", with: "  /  "))
            Spacer()
            Text(
              book?.entries[album.storyKey ?? ""]?.intelligent == true
                ? "Apple Intelligence" : "Local rules"
            )
            .foregroundStyle(palette.muted)
          }
        }
      }
    }
    .task(id: model.previewRevision) {
      await reload()
      if alerts == .notDetermined && CommandLine.arguments.contains("--enable-alerts") {
        await requestAlerts()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in
      Task { await reload() }
    }
  }

  private func requestAlerts() async {
    do {
      _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
      await reload()
    } catch { alertError = true }
  }

  private func reload() async {
    latest = MonthlyReport.load()
    book = try? StoryBook.load(now: Date())
    naming = LocalNaming.status
    alerts = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
  }
}
