import AppKit
import SwiftUI

/// Manages a floating, Space-spanning `NSPanel` for `PhoneDialerView` so `⌘⇧C` opens
/// instantaneously from anywhere on macOS with a smooth entrance animation.
@MainActor
final class DialerPanelController {
    static let shared = DialerPanelController()

    private var panel: NSPanel?
    private var currentAlwaysOnTop: Bool = true
    private var workspaceObserver: NSObjectProtocol?

    private init() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.currentAlwaysOnTop, let panel = self.panel, panel.isVisible else { return }
                panel.level = .statusBar
                panel.orderFrontRegardless()
            }
        }
    }

    func show(appState: AppState, alwaysOnTop: Bool) {
        currentAlwaysOnTop = alwaysOnTop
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
        currentAlwaysOnTop = alwaysOnTop
        guard let panel else { return }
        applyAlwaysOnTop(alwaysOnTop, to: panel)
    }

    private func applyAlwaysOnTop(_ alwaysOnTop: Bool, to panel: NSPanel) {
        panel.isFloatingPanel = alwaysOnTop
        panel.hidesOnDeactivate = false
        panel.level = alwaysOnTop ? .statusBar : .normal
        panel.collectionBehavior = alwaysOnTop
            ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            : [.managed]
        if alwaysOnTop && panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func ensurePanel(appState: AppState) -> NSPanel {
        if let existing = panel {
            return existing
        }

        let hostingView = NSHostingView(rootView: PhoneDialerView(appState: appState))
        hostingView.autoresizingMask = [.width, .height]
        let fitting = hostingView.fittingSize
        let initialSize = NSSize(
            width: max(380, fitting.width),
            height: max(460, fitting.height)
        )

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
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
