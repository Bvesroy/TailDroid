import AppKit
import SwiftUI

/// Represents a mirrored Android notification displayed in the HUD and recent history.
public struct MirroredNotificationItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let deviceID: UUID
    public let deviceName: String
    public let appName: String
    public let packageName: String
    public let title: String
    public let body: String
    public let postTime: Date?

    public init(
        id: String,
        deviceID: UUID,
        deviceName: String,
        appName: String,
        packageName: String,
        title: String,
        body: String,
        postTime: Date? = nil
    ) {
        self.id = id
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.appName = appName
        self.packageName = packageName
        self.title = title
        self.body = body
        self.postTime = postTime
    }
}

/// Observable state for the HUD card without relying on `@State`.
@MainActor
private final class NotificationHUDState: ObservableObject {
    @Published var didCopy: Bool = false
}

/// Displays a floating, frosted-glass notification banner in the top-right corner of the screen.
@MainActor
final class NotificationHUDController {
    static let shared = NotificationHUDController()

    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?
    private var copyFeedbackTask: Task<Void, Never>?
    private var isHovered: Bool = false
    private var currentPresentationID = UUID()
    private let panelWidth: CGFloat = 360
    private let autoDismissDelay: Duration = .seconds(5.5)

    private init() {}

    func show(
        item: MirroredNotificationItem,
        onOpenScreen: @escaping @MainActor () -> Void,
        onCopy: @escaping @MainActor () -> Void
    ) {
        dismissTask?.cancel()
        copyFeedbackTask?.cancel()
        isHovered = false

        let presentationID = UUID()
        currentPresentationID = presentationID

        let hudState = NotificationHUDState()
        let contentView = NotificationHUDCardView(
            item: item,
            hudState: hudState,
            onCopy: { [weak self, weak hudState] in
                onCopy()
                hudState?.didCopy = true
                self?.copyFeedbackTask?.cancel()
                self?.copyFeedbackTask = Task { @MainActor [weak hudState] in
                    try? await Task.sleep(for: .seconds(1.5))
                    guard !Task.isCancelled else { return }
                    hudState?.didCopy = false
                }
            },
            onOpenScreen: { [weak self] in
                self?.dismiss(animated: true)
                onOpenScreen()
            },
            onClose: { [weak self] in
                self?.dismiss(animated: true)
            },
            onHoverChanged: { [weak self] hovering in
                self?.handleHoverChanged(hovering, presentationID: presentationID)
            }
        )

        let hostingView = NSHostingView(rootView: contentView)
        hostingView.frame = NSRect(x: 0, y: 0, width: panelWidth, height: 800)
        hostingView.layoutSubtreeIfNeeded()

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let maxHeight = max(220, screenFrame.height - 48)
        let fittingHeight = hostingView.fittingSize.height
        let panelHeight = min(max(fittingHeight, 96), maxHeight)

        let targetX = screenFrame.maxX - panelWidth - 16
        let targetY = screenFrame.maxY - panelHeight - 16
        let targetFrame = NSRect(x: targetX, y: targetY, width: panelWidth, height: panelHeight)
        let startFrame = NSRect(x: targetX + 48, y: targetY, width: panelWidth, height: panelHeight)

        let activePanel = ensurePanel()
        hostingView.autoresizingMask = [.width, .height]
        activePanel.contentView = hostingView
        activePanel.setFrame(startFrame, display: false)
        activePanel.alphaValue = 0
        activePanel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.36
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 1.08, 0.32, 1.0)
            activePanel.animator().setFrame(targetFrame, display: true)
            activePanel.animator().alphaValue = 1.0
        }

        scheduleAutoDismiss(for: presentationID)
    }

    func dismiss(animated: Bool = true) {
        dismissTask?.cancel()
        dismissTask = nil

        guard let activePanel = panel, activePanel.isVisible else { return }

        if !animated {
            activePanel.orderOut(nil)
            activePanel.alphaValue = 0
            return
        }

        let closingPresentationID = currentPresentationID
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                activePanel.animator().alphaValue = 0
            },
            completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.currentPresentationID == closingPresentationID else { return }
                    self.panel?.orderOut(nil)
                }
            }
        )
    }

    private func handleHoverChanged(_ hovering: Bool, presentationID: UUID) {
        guard currentPresentationID == presentationID else { return }
        isHovered = hovering
        if hovering {
            dismissTask?.cancel()
            dismissTask = nil
        } else {
            scheduleAutoDismiss(for: presentationID)
        }
    }

    private func scheduleAutoDismiss(for presentationID: UUID) {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: self?.autoDismissDelay ?? .seconds(5.5))
            guard !Task.isCancelled,
                  let self,
                  self.currentPresentationID == presentationID,
                  !self.isHovered else {
                return
            }
            self.dismiss(animated: true)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 140),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .statusBar
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.isReleasedWhenClosed = false

        self.panel = newPanel
        return newPanel
    }
}

private struct NotificationHUDCardView: View {
    let item: MirroredNotificationItem
    @ObservedObject var hudState: NotificationHUDState
    let onCopy: @MainActor () -> Void
    let onOpenScreen: @MainActor () -> Void
    let onClose: @MainActor () -> Void
    let onHoverChanged: @MainActor (Bool) -> Void

    private var badgeStyle: (color: Color, symbol: String) {
        let lower = item.packageName.lowercased()
        if lower.contains("whatsapp") || lower.contains("messaging") || lower.contains("telegram") || lower.contains("orca") || lower.contains("signal") || lower.contains("sms") {
            return (.green, "message.fill")
        }
        if lower.contains("gm") || lower.contains("mail") || lower.contains("outlook") {
            return (.red, "envelope.fill")
        }
        if lower.contains("dialer") || lower.contains("phone") {
            return (.mint, "phone.fill")
        }
        if lower.contains("slack") || lower.contains("discord") || lower.contains("teams") {
            return (.indigo, "bubble.left.and.bubble.right.fill")
        }
        if lower.contains("calendar") {
            return (.orange, "calendar")
        }
        if lower.contains("spotify") || lower.contains("music") || lower.contains("youtube") {
            return (.pink, "music.note")
        }
        let palette: [Color] = [.blue, .teal, .indigo, .orange, .purple, .cyan]
        let hash = abs(item.packageName.hashValue)
        return (palette[hash % palette.count], "bell.badge.fill")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(badgeStyle.color.gradient)
                        .frame(width: 32, height: 32)
                    Image(systemName: badgeStyle.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(item.appName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text("·")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.tertiary)

                        Text(item.deviceName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text("Now")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 8)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }

            if !item.title.isEmpty {
                Text(item.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !item.body.isEmpty {
                ViewThatFits(in: .vertical) {
                    Text(item.body)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)

                    ScrollView(.vertical, showsIndicators: true) {
                        Text(item.body)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary.opacity(0.88))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
            }

            HStack(spacing: 8) {
                Button(action: onCopy) {
                    Label(
                        hudState.didCopy ? "Copied" : "Copy",
                        systemImage: hudState.didCopy ? "checkmark" : "doc.on.doc"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button(action: onOpenScreen) {
                    Label("Open Screen", systemImage: "iphone.and.arrow.forward")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 8)
        .onHover { hovering in
            onHoverChanged(hovering)
        }
    }
}
