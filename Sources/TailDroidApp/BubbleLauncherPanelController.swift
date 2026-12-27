import AppKit
import SwiftUI
import TailDroidCore

// MARK: - Bubble Corner Snap

/// Screen corner snap positions for newly launched floating app bubbles.
enum BubbleCornerSnap: String, CaseIterable, Identifiable {
    case free
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var label: String {
        switch self {
        case .free: return "Free"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }

    var shortLabel: String {
        switch self {
        case .free: return "Free"
        case .topLeft: return "TL"
        case .topRight: return "TR"
        case .bottomLeft: return "BL"
        case .bottomRight: return "BR"
        }
    }

    var systemImage: String {
        switch self {
        case .free: return "macwindow"
        case .topLeft: return "arrow.up.left.square"
        case .topRight: return "arrow.up.right.square"
        case .bottomLeft: return "arrow.down.left.square"
        case .bottomRight: return "arrow.down.right.square"
        }
    }

    func windowOrigin(
        for windowSize: (width: Int, height: Int),
        screen: NSScreen? = NSScreen.main
    ) -> (x: Int?, y: Int?) {
        guard self != .free, let screen else {
            return (nil, nil)
        }

        let frame = screen.frame
        let visible = screen.visibleFrame
        let margin = 20

        let topInset = Int(frame.maxY - visible.maxY)
        let bottomY = Int(frame.maxY - visible.minY) - windowSize.height - margin
        let leftX = Int(visible.minX) + margin
        let rightX = Int(visible.maxX) - windowSize.width - margin

        switch self {
        case .free:
            return (nil, nil)
        case .topLeft:
            return (max(0, leftX), max(0, topInset + margin))
        case .topRight:
            return (max(0, rightX), max(0, topInset + margin))
        case .bottomLeft:
            return (max(0, leftX), max(0, bottomY))
        case .bottomRight:
            return (max(0, rightX), max(0, bottomY))
        }
    }
}

// MARK: - Continuity App Catalog

private enum BubbleAppCatalog {
    static func info(for package: String) -> (name: String, icon: String, color: Color) {
        let lower = package.lowercased()
        let lastSegment = lower.split(separator: ".").last.map(String.init) ?? lower

        if lower.contains("whatsapp") {
            return ("WhatsApp", "message.fill", .green)
        } else if lower.contains("youtube") {
            return ("YouTube", "play.rectangle.fill", .red)
        } else if lower.contains("instagram") {
            return ("Instagram", "camera.filters", .pink)
        } else if lower.contains("telegram") {
            return ("Telegram", "paperplane.fill", .cyan)
        } else if lower.contains("chrome") {
            return ("Chrome", "globe", .blue)
        } else if lower.contains("gmail") || lastSegment == "gm" {
            return ("Gmail", "envelope.fill", .red)
        } else if lower.contains("maps") {
            return ("Maps", "map.fill", .green)
        } else if lower.contains("camera") {
            return ("Camera", "camera.fill", .gray)
        } else if lower.contains("settings") {
            return ("Settings", "gearshape.fill", .gray)
        } else if lower.contains("dialer") || lastSegment == "phone" || lower.contains(".phone") {
            return ("Phone", "phone.fill", .green)
        } else if lower.contains("messaging") || lastSegment == "mms" || lower.contains(".mms") {
            return ("Messages", "bubble.left.and.bubble.right.fill", .blue)
        } else if lower.contains("spotify") {
            return ("Spotify", "music.note", .green)
        } else if lower.contains("slack") {
            return ("Slack", "number.square.fill", .purple)
        } else if lower.contains("discord") {
            return ("Discord", "headphones", .indigo)
        } else if lower.contains("twitter") || lastSegment == "x" {
            return ("X", "at", .primary)
        } else if lower.contains("photos") {
            return ("Photos", "photo.fill", .orange)
        } else if lower.contains("drive") {
            return ("Drive", "externaldrive.fill", .yellow)
        } else if lower.contains("calendar") {
            return ("Calendar", "calendar", .blue)
        } else if lower.contains("clock") {
            return ("Clock", "clock.fill", .indigo)
        } else if lower.contains("calculator") {
            return ("Calculator", "plus.forwardslash.minus", .teal)
        } else if lower.contains("vending") || lower.contains("play.store") || lastSegment == "play" {
            return ("Play Store", "bag.fill", .mint)
        }

        let rawLast = package.split(separator: ".").last.map(String.init) ?? package
        let formatted = rawLast
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .capitalized
        return (formatted.isEmpty ? package : formatted, "app.fill", .accentColor)
    }
}

// MARK: - Panel Controller

/// Manages a centered, Spotlight-style floating `NSPanel` for launching Android app bubbles (`⌘⇧B`).
@MainActor
final class BubbleLauncherPanelController {
    static let shared = BubbleLauncherPanelController()

    private var panel: NSPanel?

    private init() {}

    func show(appState: AppState) {
        if let existing = panel, existing.isVisible {
            hide()
            return
        }

        let panel = ensurePanel(appState: appState)
        panel.center()

        let targetFrame = panel.frame
        let startFrame = NSRect(
            x: targetFrame.origin.x + targetFrame.width * 0.02,
            y: targetFrame.origin.y + targetFrame.height * 0.02 - 6,
            width: targetFrame.width * 0.96,
            height: targetFrame.height * 0.96
        )

        panel.setFrame(startFrame, display: false)
        panel.alphaValue = 0

        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1.0
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.panel?.orderOut(nil)
                self?.panel?.alphaValue = 1.0
            }
        })
    }

    private func ensurePanel(appState: AppState) -> NSPanel {
        if let existing = panel {
            let hostingView = NSHostingView(rootView: QuickBubbleLauncherView(appState: appState))
            hostingView.autoresizingMask = [.width, .height]
            existing.contentView = hostingView
            return existing
        }

        let panelSize = NSSize(width: 460, height: 420)
        let hostingView = NSHostingView(rootView: QuickBubbleLauncherView(appState: appState))
        hostingView.autoresizingMask = [.width, .height]

        let newPanel = NSPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.title = "Quick Bubble Launcher"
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
        newPanel.center()

        self.panel = newPanel
        return newPanel
    }
}

// MARK: - QuickBubbleLauncherViewState

@MainActor
final class QuickBubbleLauncherViewState: ObservableObject {
    @Published var searchQuery: String = ""
    @Published var installedPackages: [String] = []
    @Published var isLoadingPackages: Bool = false
    @Published var selectedPreset: BubbleWindowPreset = .compact
    @Published var cornerSnap: BubbleCornerSnap = .free
    @Published var borderlessPiP: Bool = false
    @Published var audioEnabled: Bool = false
}

// MARK: - QuickBubbleLauncherView

struct QuickBubbleLauncherView: View {
    @ObservedObject var appState: AppState
    @StateObject private var viewState = QuickBubbleLauncherViewState()

    private var selectedDevice: PairedDevice? { appState.selectedDevice }
    private var isConnected: Bool { appState.selectedState.isConnected }
    private var activeTarget: String? { appState.selectedState.activeTarget }

    private var runningBubbles: [FloatingAppSession] {
        appState.appBubbleManager.sessions.filter {
            $0.state == .running || $0.state == .starting
        }
    }

    private var filteredPackages: [String] {
        let query = viewState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = viewState.installedPackages.filter { pkg in
            guard !query.isEmpty else { return true }
            let info = BubbleAppCatalog.info(for: pkg)
            return pkg.lowercased().contains(query) || info.name.lowercased().contains(query)
        }

        return base.sorted { lhs, rhs in
            let lhsFav = isFavorite(packageName: lhs)
            let rhsFav = isFavorite(packageName: rhs)
            if lhsFav != rhsFav { return lhsFav && !rhsFav }
            let lhsName = BubbleAppCatalog.info(for: lhs).name
            let rhsName = BubbleAppCatalog.info(for: rhs).name
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchHeader
            quickPillRow
            if !runningBubbles.isEmpty {
                activeBubblesSection
            }
            appsListSection
        }
        .padding(14)
        .frame(width: 460, height: 420)
        .background(.ultraThickMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .task(id: selectedDevice?.id) {
            await loadPackagesIfNeeded()
        }
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search apps to pop into a floating bubble… (⌘⇧B)", text: $viewState.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit {
                    launchTopMatchAndClose()
                }

            if viewState.isLoadingPackages {
                ProgressView()
                    .controlSize(.small)
            } else if !viewState.searchQuery.isEmpty {
                Button {
                    viewState.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Button {
                BubbleLauncherPanelController.shared.hide()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(5)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("Close Quick Bubble Launcher (Esc)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    // MARK: - Quick Pill Row

    private var quickPillRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                presetPill
                cornerSnapPill
                borderlessPill
                audioPill
            }
        }
    }

    private var presetPill: some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(BubbleWindowPreset.allCases) { preset in
                    Button {
                        viewState.selectedPreset = preset
                    } label: {
                        HStack {
                            Text(presetLabel(preset))
                            if viewState.selectedPreset == preset {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "aspectratio")
                        .font(.system(size: 10))
                    Text(presetLabel(viewState.selectedPreset))
                        .font(.system(size: 10.5, weight: .medium))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            FeatureInfoBadge(text: "Bubble window size preset: Compact, Wide, or Mini.")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(Color.primary.opacity(0.07))
        )
    }

    private var cornerSnapPill: some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(BubbleCornerSnap.allCases) { snap in
                    Button {
                        viewState.cornerSnap = snap
                    } label: {
                        Label(snap.label, systemImage: snap.systemImage)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewState.cornerSnap.systemImage)
                        .font(.system(size: 10))
                    Text(viewState.cornerSnap.shortLabel)
                        .font(.system(size: 10.5, weight: .medium))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            FeatureInfoBadge(text: "Snap newly launched bubbles to a screen corner or leave free.")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(
                viewState.cornerSnap == .free
                    ? Color.primary.opacity(0.07)
                    : Color.accentColor.opacity(0.16)
            )
        )
    }

    private var borderlessPill: some View {
        HStack(spacing: 4) {
            Button {
                viewState.borderlessPiP.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "pip")
                        .font(.system(size: 10))
                    Text("Borderless PiP")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(viewState.borderlessPiP ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)

            FeatureInfoBadge(text: "Launch the bubble without a macOS title bar for a clean PiP look.")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(
                viewState.borderlessPiP
                    ? Color.accentColor.opacity(0.16)
                    : Color.primary.opacity(0.07)
            )
        )
    }

    private var audioPill: some View {
        HStack(spacing: 4) {
            Button {
                viewState.audioEnabled.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: viewState.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.system(size: 10))
                    Text("Audio")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(viewState.audioEnabled ? Color.accentColor : Color.primary)
            }
            .buttonStyle(.plain)

            FeatureInfoBadge(text: "Stream app audio alongside the floating bubble window.")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(
                viewState.audioEnabled
                    ? Color.accentColor.opacity(0.16)
                    : Color.primary.opacity(0.07)
            )
        )
    }

    // MARK: - Active Bubbles

    private var activeBubblesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Active Bubbles")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(runningBubbles) { session in
                        let info = BubbleAppCatalog.info(for: session.packageName)
                        HStack(spacing: 5) {
                            Image(systemName: info.icon)
                                .font(.system(size: 10))
                                .foregroundStyle(info.color)

                            Text(session.displayName)
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)

                            Button {
                                appState.closeAppBubble(sessionID: session.id)
                            } label: {
                                Text("×")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Close \(session.displayName) bubble")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(Color.green.opacity(0.12))
                        )
                        .overlay(
                            Capsule().stroke(Color.green.opacity(0.28), lineWidth: 0.5)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Favorites & Matching Apps

    private var appsListSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Favorites & Matching Apps")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !isConnected {
                    Text("Connect device to launch")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                }
            }

            if filteredPackages.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: viewState.isLoadingPackages ? "hourglass" : "square.grid.2x2")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                    Text(
                        viewState.isLoadingPackages
                            ? "Loading installed Android apps…"
                            : (isConnected ? "No matching apps found." : "Connect a paired Android device to browse apps.")
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(filteredPackages.prefix(80), id: \.self) { package in
                            appRow(for: package)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func appRow(for package: String) -> some View {
        let info = BubbleAppCatalog.info(for: package)
        let isFav = isFavorite(packageName: package)

        return HStack(spacing: 9) {
            Button {
                launchAndClose(packageName: package, displayName: info.name)
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(info.color.opacity(0.15))
                            .frame(width: 28, height: 28)
                        Image(systemName: info.icon)
                            .font(.system(size: 13))
                            .foregroundStyle(info.color)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(info.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(package)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isConnected || activeTarget == nil)
            .help("Launch \(info.name) in a floating bubble")

            Button {
                toggleFavorite(packageName: package, displayName: info.name)
            } label: {
                Image(systemName: isFav ? "star.fill" : "star")
                    .font(.system(size: 12))
                    .foregroundStyle(isFav ? .yellow : .secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .disabled(selectedDevice == nil)
            .help(isFav ? "Remove from Favorites" : "Star as Favorite")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    // MARK: - Helpers

    private func loadPackagesIfNeeded() async {
        guard viewState.installedPackages.isEmpty,
              isConnected,
              let deviceID = selectedDevice?.id else {
            return
        }
        viewState.isLoadingPackages = true
        defer { viewState.isLoadingPackages = false }
        viewState.installedPackages = await appState.loadInstalledPackages(for: deviceID)
    }

    private func isFavorite(packageName: String) -> Bool {
        guard let deviceID = selectedDevice?.id else { return false }
        let key = AppBubbleManager.preferenceKey(deviceID: deviceID, packageName: packageName)
        return appState.appBubbleManager.savedPreferences[key]?.isFavorite ?? false
    }

    private func toggleFavorite(packageName: String, displayName: String) {
        guard let deviceID = selectedDevice?.id else { return }
        let key = AppBubbleManager.preferenceKey(deviceID: deviceID, packageName: packageName)
        var pref = appState.appBubbleManager.savedPreferences[key]
            ?? AppBubblePreferences(packageName: packageName, displayName: displayName)
        pref.isFavorite.toggle()
        appState.appBubbleManager.savePreference(pref, for: deviceID)
    }

    private func launchTopMatchAndClose() {
        if let topPackage = filteredPackages.first {
            let info = BubbleAppCatalog.info(for: topPackage)
            launchAndClose(packageName: topPackage, displayName: info.name)
            return
        }

        let trimmed = viewState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("."), !trimmed.contains(" ") {
            let info = BubbleAppCatalog.info(for: trimmed)
            launchAndClose(packageName: trimmed, displayName: info.name)
        }
    }

    private func launchAndClose(packageName: String, displayName: String) {
        guard let deviceID = selectedDevice?.id, isConnected, activeTarget != nil else { return }

        let origin = viewState.cornerSnap.windowOrigin(for: viewState.selectedPreset.windowSize)
        var config = VirtualDisplayConfiguration(
            preset: viewState.selectedPreset,
            alwaysOnTop: true,
            borderless: viewState.borderlessPiP
        )
        config.windowX = origin.x
        config.windowY = origin.y

        let pref = AppBubblePreferences(
            packageName: packageName,
            displayName: displayName,
            preset: viewState.selectedPreset,
            displayConfig: config,
            isFavorite: isFavorite(packageName: packageName)
        )
        appState.appBubbleManager.savePreference(pref, for: deviceID)

        Task {
            await appState.launchAppBubble(
                packageName: packageName,
                displayName: displayName,
                configuration: config
            )
        }
        BubbleLauncherPanelController.shared.hide()
    }

    private func presetLabel(_ preset: BubbleWindowPreset) -> String {
        switch preset {
        case .compact: return "Compact"
        case .wide: return "Wide"
        case .mini: return "Mini"
        }
    }
}
