import Foundation
import UserNotifications

/// Local notifications for new observations. Nothing leaves the device; the
/// notification is built from an insight the engine just computed.
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private let center = UNUserNotificationCenter.current()
    nonisolated private static let insightKey = "insightID"

    /// Set by the app model; receives taps on delivered notifications.
    var onOpen: ((NotificationRoute) -> Void)? {
        didSet {
            if let pending, let onOpen {
                self.pending = nil
                onOpen(pending)
            }
        }
    }
    private var pending: NotificationRoute?

    func activate() {
        center.delegate = self
    }

    func status() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// One notification for a single observation, a grouped one for several.
    func announce(_ insights: [Insight], delay: TimeInterval = 1) async {
        guard let first = insights.first else { return }
        let content = UNMutableNotificationContent()
        content.threadIdentifier = "observations"
        content.sound = .default

        if insights.count == 1 {
            content.title = first.title
            content.subtitle = first.eyebrow.capitalized
            content.body = Self.plain(first.summary)
            content.userInfo = [Self.insightKey: first.id]
        } else {
            content.title = "\(insights.count) new observations"
            content.body = insights.prefix(3).map(\.title).joined(separator: " · ")
        }

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(delay, 1), repeats: false)
        let request = UNNotificationRequest(identifier: "dayline-\(first.id)-\(Int(Date.now.timeIntervalSince1970))", content: content, trigger: trigger)
        try? await center.add(request)
    }

    static func plain(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: "**", with: "")
    }

    private func route(_ route: NotificationRoute) {
        if let onOpen {
            onOpen(route)
        } else {
            pending = route
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.content.userInfo[Self.insightKey] as? String
        Task { @MainActor in
            NotificationService.shared.route(id.map { NotificationRoute.insight($0) } ?? .insights)
        }
        completionHandler()
    }
}
