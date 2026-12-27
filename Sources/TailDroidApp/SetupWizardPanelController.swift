import AppKit
import SwiftUI

/// Manages a compact, floating `NSPanel` for `SetupWizardView` so pairing opens
/// cleanly above the menu bar or anywhere on macOS with a smooth entrance animation.
@MainActor
final class SetupWizardPanelController {
    static let shared = SetupWizardPanelController()

    private var panel: NSPanel?

    private init() {}

    func show(appState: AppState) {
        let panel = ensurePanel(appState: appState)
        let targetFrame = centeredTopFrame(for: NSSize(width: 440, height: 420))

        if !panel.isVisible {
            let startFrame = NSRect(
                x: targetFrame.origin.x + targetFrame.width * 0.02,
                y: targetFrame.origin.y + targetFrame.height * 0.02 - 10,
                width: targetFrame.width * 0.96,
                height: targetFrame.height * 0.96
            )

            panel.setFrame(startFrame, display: false)
            panel.alphaValue = 0

            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)

            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1.0
                panel.animator().setFrame(targetFrame, display: true)
            }
        } else {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.panel?.orderOut(nil)
                self?.panel?.alphaValue = 1.0
            }
        })
    }

    private func centeredTopFrame(for size: NSSize) -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(origin: .zero, size: size)
        }

        let visibleFrame = screen.visibleFrame
        let rawX = visibleFrame.midX - size.width / 2
        let rawY = visibleFrame.midY + 75 - size.height / 2

        let x = min(max(rawX, visibleFrame.minX), visibleFrame.maxX - size.width)
        let y = min(max(rawY, visibleFrame.minY), visibleFrame.maxY - size.height)

        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func ensurePanel(appState: AppState) -> NSPanel {
        let rootView = SetupWizardView(
            coordinator: appState.setupWizardCoordinator,
            onComplete: { [weak self] in
                self?.hide()
            },
            onProvisionUSB: { token in
                Task { @MainActor in
                    await appState.provisionCompanionViaUSB(token: token)
                }
            }
        )

        if let existing = panel {
            let hostingView = NSHostingView(rootView: rootView)
            hostingView.autoresizingMask = [.width, .height]
            existing.contentView = hostingView
            return existing
        }

        let panelSize = NSSize(width: 440, height: 420)
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.autoresizingMask = [.width, .height]

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "TailDroid Setup Wizard"
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.contentView = hostingView
        newPanel.setFrame(centeredTopFrame(for: panelSize), display: false)

        self.panel = newPanel
        return newPanel
    }
}
