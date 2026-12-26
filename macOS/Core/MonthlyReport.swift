import Foundation
import UserNotifications

struct MonthlyReport: Codable, Sendable {
  let date: Date
  let attention: Bool
  let lines: [String]
  static let file = state.appending(path: "monthly.json")

  static func save(_ lines: [String], attention: Bool, at url: URL = file) throws {
    let report = Self(date: Date(), attention: attention, lines: lines)
    try JSONEncoder().encode(report).write(to: url, options: .atomic)
  }

  static func load(at url: URL = file) -> Self? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(Self.self, from: data)
  }

  // The host runs once a month. Check for a missed run on launch without scheduling a second scan.
  func isStale(on now: Date) -> Bool {
    let calendar = Calendar(identifier: .gregorian)
    guard let due = calendar.date(byAdding: .month, value: 1, to: date),
      let grace = calendar.date(byAdding: .day, value: 1, to: due)
    else { return false }
    return now > grace
  }

  static func notify() async {
    let center = UNUserNotificationCenter.current()
    let settings = await center.notificationSettings()
    guard settings.authorizationStatus == .authorized else { return }
    let content = UNMutableNotificationContent()
    content.title = "Keepsake needs attention"
    content.body = "Open Monthly in Keepsake to review the latest update."
    let request = UNNotificationRequest(
      identifier: "monthly.attention", content: content, trigger: nil)
    try? await center.add(request)
  }
}
