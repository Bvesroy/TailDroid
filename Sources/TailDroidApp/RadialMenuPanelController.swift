import AppKit
import SwiftUI
import TailDroidCore

/// Floating, multi-monitor `NSPanel` controller that hosts `RadialMenuView` and coordinates
/// mouse (hold-move-release, click-hover-click, right-click back) and keyboard navigation.
@MainActor
final class RadialMenuPanelController {
    static let shared = RadialMenuPanelController()

    public let viewModel = RadialMenuViewModel()

    private var panel: NSPanel?
    private var onSelectSegment: (@MainActor (RadialSegment) -> Void)?
    private var startedWithMouseButtonDown: Bool = false
    private var presentationTimestamp: Date = .distantPast

    nonisolated(unsafe) private var localKeyMonitor: Any?
    nonisolated(unsafe) private var globalKeyMonitor: Any?
    nonisolated(unsafe) private var localMouseMonitor: Any?
    nonisolated(unsafe) private var globalMouseMonitor: Any?

    private let canvasPadding: CGFloat = 22

    init() {}

    deinit {
        removeMonitorsSync()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    /// Presents the radial menu positioned according to `menu.positionMode` and clamped
    /// to the `NSScreen` containing the target point.
    func show(
        menu: RadialMenuDefinition,
        context: RadialContextSnapshot,
        mirrorWindowFrame: CGRect? = nil,
        floatingLauncherAnchor: CGPoint? = nil,
        onSelectSegment: @escaping @MainActor (RadialSegment) -> Void
    ) {
        self.onSelectSegment = onSelectSegment
        self.startedWithMouseButtonDown = (NSEvent.pressedMouseButtons & 1) != 0
        self.presentationTimestamp = Date()

        viewModel.open(menu: menu, context: context)

        let desiredCenter = resolveDesiredCenter(
            for: menu.positionMode,
            mirrorWindowFrame: mirrorWindowFrame,
            floatingLauncherAnchor: floatingLauncherAnchor
        )

        let targetScreen = screen(containing: desiredCenter)
        let visibleFrame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let clampedCenter = RadialMenuEngine.clampedOrigin(
            desiredCenter: desiredCenter,
            radius: menu.appearance.outerRadius,
            visibleFrame: visibleFrame
        )

        let panelDiameter = (CGFloat(menu.appearance.outerRadius) + canvasPadding) * 2
        let panelFrame = NSRect(
            x: clampedCenter.x - panelDiameter * 0.5,
            y: clampedCenter.y - panelDiameter * 0.5,
            width: panelDiameter,
            height: panelDiameter
        )

        let activePanel = ensurePanel(diameter: panelDiameter)
        let rootView = RadialMenuView(
            viewModel: viewModel,
            onSelectSegment: { [weak self] segment in
                self?.executeAndDismiss(segment)
            },
            onDismiss: { [weak self] in
                self?.dismiss()
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: panelFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        activePanel.contentView = hostingView
        activePanel.setFrame(panelFrame, display: true)
        activePanel.alphaValue = 1.0
        activePanel.orderFrontRegardless()

        installEventMonitors()
    }

    /// Toggles the radial menu: dismisses if currently visible, otherwise presents it.
    func toggle(
        menu: RadialMenuDefinition,
        context: RadialContextSnapshot,
        mirrorWindowFrame: CGRect? = nil,
        floatingLauncherAnchor: CGPoint? = nil,
        onSelectSegment: @escaping @MainActor (RadialSegment) -> Void
    ) {
        if isVisible {
            dismiss()
        } else {
            show(
                menu: menu,
                context: context,
                mirrorWindowFrame: mirrorWindowFrame,
                floatingLauncherAnchor: floatingLauncherAnchor,
                onSelectSegment: onSelectSegment
            )
        }
    }

    /// Updates the runtime context while the radial menu is visible.
    func updateContext(_ context: RadialContextSnapshot) {
        guard isVisible else { return }
        viewModel.updateContext(context)
    }

    /// Dismisses the radial menu and removes all active mouse/keyboard event monitors.
    func dismiss() {
        removeEventMonitors()
        viewModel.dismiss()
        startedWithMouseButtonDown = false
        panel?.orderOut(nil)
        onSelectSegment = nil
    }

    // MARK: - Positioning

    private func resolveDesiredCenter(
        for mode: RadialMenuPositionMode,
        mirrorWindowFrame: CGRect?,
        floatingLauncherAnchor: CGPoint?
    ) -> CGPoint {
        switch mode {
        case .mouseCursor:
            return NSEvent.mouseLocation

        case .mirrorWindowCenter:
            if let frame = mirrorWindowFrame ?? findActiveMirrorWindowFrame() {
                return CGPoint(x: frame.midX, y: frame.midY)
            }
            return activeScreenCenter()

        case .screenCenter:
            return activeScreenCenter()

        case .customPoint(let x, let y):
            return CGPoint(x: x, y: y)

        case .floatingLauncher:
            if let anchor = floatingLauncherAnchor {
                return anchor
            }
            let screenFrame = (screen(containing: NSEvent.mouseLocation) ?? NSScreen.main)?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let radius = CGFloat(viewModel.activeMenu.appearance.outerRadius)
            return CGPoint(
                x: screenFrame.maxX - radius - 28,
                y: screenFrame.minY + radius + 28
            )
        }
    }

    private func activeScreenCenter() -> CGPoint {
        let targetScreen = screen(containing: NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
        let frame = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func findActiveMirrorWindowFrame() -> CGRect? {
        NSApp.windows.first(where: { window in
            window.isVisible &&
            window !== panel &&
            (window.title.localizedCaseInsensitiveContains("Mirror") ||
             window.title.localizedCaseInsensitiveContains("Screen"))
        })?.frame
    }

    // MARK: - Panel Setup

    private func ensurePanel(diameter: CGFloat) -> NSPanel {
        if let existing = panel {
            return existing
        }

        let newPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: diameter, height: diameter),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.level = .popUpMenu
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        newPanel.isFloatingPanel = true
        newPanel.hidesOnDeactivate = false
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.isReleasedWhenClosed = false
        newPanel.acceptsMouseMovedEvents = true
        newPanel.ignoresMouseEvents = false

        self.panel = newPanel
        return newPanel
    }

    // MARK: - Event Monitors

    private func installEventMonitors() {
        removeEventMonitors()

        let keyMask: NSEvent.EventTypeMask = [.keyDown]
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: keyMask) { [weak self] event in
            nonisolated(unsafe) let unsafeEvent = event
            let handled = MainActor.assumeIsolated {
                guard let self, self.isVisible else { return false }
                return self.handleKeyDown(unsafeEvent)
            }
            return handled ? nil : event
        }

        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: keyMask) { [weak self] event in
            nonisolated(unsafe) let unsafeEvent = event
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                _ = self.handleKeyDown(unsafeEvent)
            }
        }

        let mouseMask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDragged,
            .leftMouseUp,
            .leftMouseDown,
            .rightMouseDown,
        ]
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask) { [weak self] event in
            nonisolated(unsafe) let unsafeEvent = event
            let handled = MainActor.assumeIsolated {
                guard let self, self.isVisible else { return false }
                return self.handleMouseEvent(unsafeEvent, isLocal: true)
            }
            return handled ? nil : event
        }

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMask) { [weak self] event in
            nonisolated(unsafe) let unsafeEvent = event
            Task { @MainActor [weak self] in
                guard let self, self.isVisible else { return }
                _ = self.handleMouseEvent(unsafeEvent, isLocal: false)
            }
        }
    }

    private func removeEventMonitors() {
        removeMonitorsSync()
    }

    private nonisolated func removeMonitorsSync() {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
            self.localKeyMonitor = nil
        }
        if let globalKeyMonitor {
            NSEvent.removeMonitor(globalKeyMonitor)
            self.globalKeyMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
    }

    // MARK: - Keyboard Handling

    /// Returns `true` if the key event was consumed by the radial menu.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53: // Escape
            dismiss()
            return true

        case 51: // Backspace / Delete
            if viewModel.navigation.canPop {
                viewModel.goBack()
            } else {
                dismiss()
            }
            return true

        case 123, 126: // Left Arrow, Up Arrow
            viewModel.moveSelection(step: -1)
            return true

        case 124, 125: // Right Arrow, Down Arrow
            viewModel.moveSelection(step: 1)
            return true

        case 48: // Tab / Shift+Tab
            let step = event.modifierFlags.contains(.shift) ? -1 : 1
            viewModel.moveSelection(step: step)
            return true

        case 36, 76: // Return, Keypad Enter
            if let segment = viewModel.confirmSelection() {
                executeAndDismiss(segment)
            }
            return true

        default:
            if let chars = event.charactersIgnoringModifiers,
               let digit = Int(chars),
               (1...9).contains(digit) {
                if let segment = viewModel.selectQuickIndex(digit) {
                    executeAndDismiss(segment)
                }
                return true
            }
            return false
        }
    }

    // MARK: - Mouse Handling

    /// Returns `true` if the mouse event was consumed by the radial menu.
    private func handleMouseEvent(_ event: NSEvent, isLocal: Bool) -> Bool {
        guard let panel else { return false }
        let screenPoint = NSEvent.mouseLocation
        let isInsidePanel = panel.frame.contains(screenPoint)

        switch event.type {
        case .mouseMoved, .leftMouseDragged:
            updatePointerFromScreenLocation(screenPoint, panel: panel)
            return false

        case .leftMouseDown:
            if !isInsidePanel {
                dismiss()
                return false
            }
            return false

        case .leftMouseUp:
            guard startedWithMouseButtonDown else { return false }
            startedWithMouseButtonDown = false

            updatePointerFromScreenLocation(screenPoint, panel: panel)
            let elapsed = Date().timeIntervalSince(presentationTimestamp)

            if let segment = viewModel.confirmSelection() {
                executeAndDismiss(segment)
                return isLocal
            }

            // If user dragged outside after holding, dismiss; if released quickly in deadzone, stay open.
            if !isInsidePanel && elapsed > 0.18 {
                dismiss()
            }
            return false

        case .rightMouseDown:
            if viewModel.navigation.canPop {
                viewModel.goBack()
                return isLocal
            } else if isInsidePanel {
                dismiss()
                return isLocal
            } else {
                dismiss()
                return false
            }

        default:
            return false
        }
    }

    private func updatePointerFromScreenLocation(_ screenPoint: CGPoint, panel: NSPanel) {
        let localPoint = CGPoint(
            x: screenPoint.x - panel.frame.minX,
            y: panel.frame.maxY - screenPoint.y
        )
        let center = CGPoint(
            x: panel.frame.width * 0.5,
            y: panel.frame.height * 0.5
        )
        viewModel.updatePointer(localPoint: localPoint, center: center)
    }

    private func executeAndDismiss(_ segment: RadialSegment) {
        let handler = onSelectSegment
        dismiss()
        handler?(segment)
    }
}
