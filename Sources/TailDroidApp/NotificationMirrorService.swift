import Combine
import Foundation
import TailDroidCore
import UserNotifications

/// Mirrors Android device notifications to macOS Notification Center.
@MainActor
public final class NotificationMirrorService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published public private(set) var isAuthorized: Bool = false

    public var onNotificationClicked: (@MainActor (UUID) -> Void)?

    private var seenNotificationIDs: Set<String> = []
    private var seenNotificationOrder: [String] = []
    private let maxSeenIDs: Int = 500

    private var hasAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    public init(onNotificationClicked: (@MainActor (UUID) -> Void)? = nil) {
        self.onNotificationClicked = onNotificationClicked
        super.init()
        if hasAppBundle {
            UNUserNotificationCenter.current().delegate = self
        }
    }

    /// Requests user authorization to display mirrored Android notifications.
    @discardableResult
    public func requestAuthorization() async -> Bool {
        guard hasAppBundle else {
            isAuthorized = false
            return false
        }

        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound])
            isAuthorized = granted
            return granted
        } catch {
            isAuthorized = false
            return false
        }
    }

    /// Posts macOS notifications for any Android notifications not previously seen.
    public func publishNewNotifications(
        _ notifications: [AndroidNotification],
        deviceID: UUID,
        deviceName: String
    ) {
        guard hasAppBundle else {
            return
        }

        let center = UNUserNotificationCenter.current()

        for notification in notifications {
            let dedupeKey = "\(deviceID.uuidString):\(notification.id)"
            guard !seenNotificationIDs.contains(dedupeKey) else {
                continue
            }

            recordSeenID(dedupeKey)

            let content = UNMutableNotificationContent()
            content.title = "\(deviceName): \(notification.title)"
            content.body = notification.text
            content.sound = .default
            content.userInfo = ["deviceID": deviceID.uuidString]

            let request = UNNotificationRequest(
                identifier: dedupeKey,
                content: content,
                trigger: nil
            )
            center.add(request, withCompletionHandler: nil)
        }
    }

    /// Clears the deduplication history of previously mirrored notifications.
    public func resetSeenNotifications() {
        seenNotificationIDs.removeAll()
        seenNotificationOrder.removeAll()
    }

    private func recordSeenID(_ id: String) {
        seenNotificationIDs.insert(id)
        seenNotificationOrder.append(id)

        while seenNotificationOrder.count > maxSeenIDs {
            let oldest = seenNotificationOrder.removeFirst()
            seenNotificationIDs.remove(oldest)
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let deviceIDString = response.notification.request.content.userInfo["deviceID"] as? String,
           let deviceID = UUID(uuidString: deviceIDString) {
            Task { @MainActor [weak self] in
                self?.onNotificationClicked?(deviceID)
            }
        }
        completionHandler()
    }
}
