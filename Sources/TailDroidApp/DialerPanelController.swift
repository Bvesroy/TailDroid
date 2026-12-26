import AppKit
import SwiftUI

/// Manages a floating, Space-spanning `NSPanel` for `PhoneDialerView` so `⌘⇧C` opens
/// instantaneously from anywhere on macOS with a smooth entrance animation.
@MainActor
final class DialerPanelController {
    static let shared = DialerPanelController()

    private var panel: NSPanel?

    private init() {}

    func show(appState: AppState, alwaysOnTop: Bool) {
        let panel = ensurePanel(appState: appState)
        applyAlwaysOnTop(alwaysOnTop, to: panel)

        if !panel.isVisible {
            let targetFrame = panel.frame
            var startFrame = targetFrame
            startFrame.origin.y -= 10
            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0

            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.20
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func updateAlwaysOnTop(_ alwaysOnTop: Bool) {
        guard let panel else { return }
        applyAlwaysOnTop(alwaysOnTop, to: panel)
    }

    private func applyAlwaysOnTop(_ alwaysOnTop: Bool, to panel: NSPanel) {
        panel.level = alwaysOnTop ? .floating : .normal
        panel.collectionBehavior = alwaysOnTop
            ? [.canJoinAllSpaces, .fullScreenAuxiliary]
            : [.managed]
    }

    private func ensurePanel(appState: AppState) -> NSPanel {
        if let existing = panel {
            return existing
        }

        let hostingView = NSHostingView(rootView: PhoneDialerView(appState: appState))
        hostingView.translatesAutoresizingMaskIntoConstraints = false

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 520),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "TailDroid Phone"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.contentView = hostingView
        newPanel.center()

        self.panel = newPanel
        return newPanel
    }
}
