import Foundation
import TailDroidCore
import UserNotifications

@MainActor
final class CallNotificationService {
    static let shared = CallNotificationService()

    private var didRequestAuthorization = false

    private init() {}

    func requestAuthorizationIfNeeded() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        guard !didRequestAuthorization else { return }
        didRequestAuthorization = true

        Task {
            guard Bundle.main.bundleIdentifier != nil else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
    }

    func postIncomingCall(number: String?) {
        guard Bundle.main.bundleIdentifier != nil else { return }

        let content = UNMutableNotificationContent()
        content.title = "Incoming Call"
        let trimmed = number?.trimmingCharacters(in: .whitespacesAndNewlines)
        content.body = (trimmed?.isEmpty == false) ? trimmed! : "Unknown caller"
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "taildroid-incoming-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    func postMissedCall(entry: CallLogEntry, displayName: String?) {
        guard Bundle.main.bundleIdentifier != nil else { return }

        let content = UNMutableNotificationContent()
        content.title = "Missed Call"
        let trimmedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        content.body = (trimmedName?.isEmpty == false) ? trimmedName! : entry.number
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "taildroid-missed-\(entry.id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}
