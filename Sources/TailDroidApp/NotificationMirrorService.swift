import AppKit
import Combine
import Foundation
import TailDroidCore
import UserNotifications

/// Mirrors Android device notifications to macOS Notification Center and the floating HUD.
@MainActor
public final class NotificationMirrorService: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published public private(set) var isAuthorized: Bool = false
    @Published public private(set) var recentNotifications: [MirroredNotificationItem] = []

    public var onNotificationClicked: (@MainActor (UUID) -> Void)?

    private var seenNotificationIDs: Set<String> = []
    private var seenNotificationOrder: [String] = []
    private let maxSeenIDs: Int = 500
    private let maxRecentNotifications: Int = 30

    nonisolated private static let categoryIdentifier = "TAILDROID_ANDROID_NOTIF"
    nonisolated private static let openScreenActionIdentifier = "OPEN_SCREEN"
    nonisolated private static let copyTextActionIdentifier = "COPY_TEXT"

    private var hasAppBundle: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    public init(onNotificationClicked: (@MainActor (UUID) -> Void)? = nil) {
        self.onNotificationClicked = onNotificationClicked
        super.init()
        if hasAppBundle {
            let center = UNUserNotificationCenter.current()
            center.delegate = self

            let openAction = UNNotificationAction(
                identifier: Self.openScreenActionIdentifier,
                title: "Open Screen",
                options: [.foreground]
            )
            let copyAction = UNNotificationAction(
                identifier: Self.copyTextActionIdentifier,
                title: "Copy",
                options: []
            )
            let category = UNNotificationCategory(
                identifier: Self.categoryIdentifier,
                actions: [openAction, copyAction],
                intentIdentifiers: [],
                options: []
            )
            center.setNotificationCategories([category])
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
        let center = hasAppBundle ? UNUserNotificationCenter.current() : nil

        for notification in notifications {
            let dedupeKey = "\(deviceID.uuidString):\(notification.id)"
            guard !seenNotificationIDs.contains(dedupeKey) else {
                continue
            }

            recordSeenID(dedupeKey)

            let appName = Self.friendlyAppName(for: notification.packageName)
            let resolvedTitle = notification.title.isEmpty ? appName : notification.title
            let item = MirroredNotificationItem(
                id: dedupeKey,
                deviceID: deviceID,
                deviceName: deviceName,
                appName: appName,
                packageName: notification.packageName,
                title: resolvedTitle,
                body: notification.text,
                postTime: notification.postTime
            )

            recentNotifications.insert(item, at: 0)
            if recentNotifications.count > maxRecentNotifications {
                recentNotifications.removeLast(recentNotifications.count - maxRecentNotifications)
            }

            NotificationHUDController.shared.show(
                item: item,
                onOpenScreen: { [weak self] in
                    self?.onNotificationClicked?(deviceID)
                },
                onCopy: {
                    let textToCopy = notification.text.isEmpty ? resolvedTitle : notification.text
                    Self.copyToPasteboard(textToCopy)
                }
            )

            if let center {
                let content = UNMutableNotificationContent()
                content.title = resolvedTitle
                content.subtitle = "\(appName) · \(deviceName)"
                content.body = notification.text
                content.sound = .default
                content.categoryIdentifier = Self.categoryIdentifier
                content.userInfo = [
                    "deviceID": deviceID.uuidString,
                    "body": notification.text
                ]

                let request = UNNotificationRequest(
                    identifier: dedupeKey,
                    content: content,
                    trigger: nil
                )
                center.add(request, withCompletionHandler: nil)
            }
        }
    }

    /// Clears the recent mirrored notifications history.
    public func clearRecentNotifications() {
        recentNotifications.removeAll()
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

    private static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private static func friendlyAppName(for packageName: String) -> String {
        let knownApps: [String: String] = [
            "com.whatsapp": "WhatsApp",
            "com.whatsapp.w4b": "WhatsApp Business",
            "com.google.android.gm": "Gmail",
            "com.google.android.apps.messaging": "Messages",
            "com.android.mms": "Messages",
            "com.samsung.android.messaging": "Messages",
            "org.telegram.messenger": "Telegram",
            "org.thoughtcrime.securesms": "Signal",
            "com.Slack": "Slack",
            "com.slack": "Slack",
            "com.discord": "Discord",
            "com.instagram.android": "Instagram",
            "com.facebook.orca": "Messenger",
            "com.facebook.katana": "Facebook",
            "com.twitter.android": "X",
            "com.x.android": "X",
            "com.microsoft.teams": "Teams",
            "com.microsoft.office.outlook": "Outlook",
            "com.google.android.dialer": "Phone",
            "com.android.dialer": "Phone",
            "com.samsung.android.dialer": "Phone",
            "com.google.android.calendar": "Calendar",
            "com.spotify.music": "Spotify",
            "com.google.android.youtube": "YouTube",
            "com.ubercab": "Uber"
        ]

        if let mapped = knownApps[packageName] {
            return mapped
        }

        let genericSegments: Set<String> = [
            "com", "org", "net", "io", "app", "android", "google", "apps",
            "client", "mobile", "lite", "pro", "free", "release", "beta"
        ]
        let segments = packageName
            .split(separator: ".")
            .map(String.init)
            .filter { !$0.isEmpty }

        if let meaningful = segments.last(where: { !genericSegments.contains($0.lowercased()) }) ?? segments.last {
            return meaningful
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
                .capitalized
        }

        return "Android App"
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
        let actionID = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        let bodyText = (userInfo["body"] as? String) ?? response.notification.request.content.body
        let deviceIDString = userInfo["deviceID"] as? String
        let deviceID = deviceIDString.flatMap(UUID.init(uuidString:))

        if actionID == Self.copyTextActionIdentifier {
            Task { @MainActor in
                Self.copyToPasteboard(bodyText)
            }
        } else if let deviceID {
            Task { @MainActor [weak self] in
                self?.onNotificationClicked?(deviceID)
            }
        }
        completionHandler()
    }
}
