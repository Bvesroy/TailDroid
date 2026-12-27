import AppKit
import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

// MARK: - Continuity Tab

public enum ContinuityTab: String, CaseIterable, Identifiable, Sendable {
    case appBubbles = "bubbles"
    case macros = "macros"
    case handoff = "handoff"
    case camera = "webcam"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .appBubbles: return "App Bubbles"
        case .macros: return "Macros"
        case .handoff: return "Handoff & Hotspot"
        case .camera: return "Virtual Webcam"
        }
    }

    public var systemImage: String {
        switch self {
        case .appBubbles: return "macwindow.on.rectangle"
        case .macros: return "bolt.horizontal.circle"
        case .handoff: return "arrow.triangle.2.circlepath"
        case .camera: return "web.camera"
        }
    }

    public static func resolve(_ raw: String) -> ContinuityTab {
        switch raw.lowercased() {
        case "bubbles", "appbubbles": return .appBubbles
        case "macros": return .macros
        case "handoff", "hotspot": return .handoff
        case "webcam", "camera": return .camera
        default: return .appBubbles
        }
    }
}

// MARK: - ContinuityView

public struct ContinuityView: View {
    @ObservedObject public var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    private var activeTab: ContinuityTab {
        ContinuityTab.resolve(appState.continuitySelectedTab)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            tabBar
            connectionBanner

            Group {
                switch activeTab {
                case .appBubbles:
                    AppBubblesView(appState: appState)
                case .macros:
                    MacroLibraryView(appState: appState)
                case .handoff:
                    HandoffView(appState: appState)
                case .camera:
                    CameraView(appState: appState)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(14)
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            TailDroidMorphLogoView(size: 30, cornerRadius: 8, interactivePause: true)
            HStack(spacing: 4) {
                ForEach(ContinuityTab.allCases) { tab in
                    let isSelected = activeTab == tab
                    Button {
                        appState.continuitySelectedTab = tab.rawValue
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab.title)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color.clear)
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
        }
    }

    @ViewBuilder
    private var connectionBanner: some View {
        if let device = appState.selectedDevice {
            if !appState.selectedState.isConnected {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.slash.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                    Text("\(device.name) is disconnected. Connect via Tailscale or USB to launch bubbles, run macros, or toggle hotspot.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.orange.opacity(0.10))
                )
            }
        } else {
            HStack(spacing: 8) {
                Image(systemName: "iphone.slash")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text("No Android device selected. Pair or select a device to use live ADB Continuity features.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .modernCard()
        }
    }
}

// MARK: - AppBubblesView

fileprivate enum AppFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case favorites = "Favorites"
    case running = "Running"

    var id: String { rawValue }
}

@MainActor
private final class AppBubblesViewState: ObservableObject {
    @Published var searchQuery: String = ""
    @Published var installedPackages: [String] = []
    @Published var isLoadingPackages: Bool = false
    @Published var selectedPreset: BubbleWindowPreset = .compact
    @Published var cornerSnap: TailDroidCore.BubbleCornerSnap = .topRight
    @Published var fps: Int = 60
    @Published var alwaysOnTop: Bool = true
    @Published var borderless: Bool = false
    @Published var bubbleAudioEnabled: Bool = false
    @Published var appFilter: AppFilter = .all
    @Published var manualPackageName: String = ""
    @Published var isCustomPackageExpanded: Bool = false
}

public struct AppBubblesView: View {
    @ObservedObject public var appState: AppState
    @StateObject private var viewState = AppBubblesViewState()

    private let fpsOptions = [30, 60, 90, 120]

    public init(appState: AppState) {
        self.appState = appState
    }

    private var selectedDevice: PairedDevice? { appState.selectedDevice }
    private var isConnected: Bool { appState.selectedState.isConnected }
    private var activeTarget: String? { appState.selectedState.activeTarget }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                favoritesDockCard
                bubbleOptionsCard
                installedAppsCard
                activeSessionsCard
            }
        }
        .task(id: selectedDevice?.id) {
            await loadPackagesIfNeeded()
        }
    }

    private var favoritesDockCard: some View {
        let favorites = favoriteAppsForSelectedDevice

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Favorites Dock", systemImage: "star.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)
                FeatureInfoBadge(text: "Pinned apps for 1-click bubble launch. A green dot indicates an active running bubble.")
                Spacer()
                Button {
                    appState.showBubbleLauncher()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "command")
                            .font(.system(size: 10, weight: .semibold))
                        Text("⌘⇧B Quick Launcher")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Open the floating Quick App Bubble Launcher (⌘⇧B)")
            }

            if favorites.isEmpty {
                Text("Star any app below to pin it to your Favorites Dock for 1-click launch.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(favorites, id: \.packageName) { fav in
                            favoriteDockTile(packageName: fav.packageName, displayName: fav.displayName)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(11)
        .modernCard()
    }

    private func favoriteDockTile(packageName: String, displayName: String) -> some View {
        let info = ContinuityAppCatalog.friendlyInfo(for: packageName)
        let runningSession = runningSession(for: packageName)
        let isRunning = runningSession != nil

        return VStack(spacing: 5) {
            ZStack(alignment: .topTrailing) {
                Button {
                    Task {
                        await launchBubble(packageName: packageName, displayName: displayName)
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [info.color.opacity(0.92), info.color.opacity(0.62)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 44, height: 44)
                            .overlay(
                                Image(systemName: info.icon)
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white)
                            )
                            .shadow(color: info.color.opacity(0.25), radius: 3, y: 1)

                        if isRunning {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 10, height: 10)
                                .overlay(
                                    Circle()
                                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                                )
                                .offset(x: 2, y: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(!isConnected || activeTarget == nil)
                .help(isRunning ? "\(displayName) is running — click to focus or reuse" : "Launch \(displayName) bubble")

                if let runningSession {
                    Button {
                        appState.appBubbleManager.closeBubble(sessionID: runningSession.id)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white, Color.black.opacity(0.65))
                    }
                    .buttonStyle(.plain)
                    .offset(x: 4, y: -4)
                    .help("Close \(displayName) bubble")
                }
            }

            Text(displayName)
                .font(.system(size: 10.5, weight: .medium))
                .lineLimit(1)
                .frame(width: 58)
        }
    }

    private var bubbleOptionsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Bubble Controls", systemImage: "macwindow")
                    .font(.system(size: 12, weight: .semibold))
                FeatureInfoBadge(text: "Configure virtual display preset, screen snap corner, frame rate, and window behavior for launched bubbles.")
                Spacer()
                Text("\(viewState.selectedPreset.windowSize.width)×\(viewState.selectedPreset.windowSize.height)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(BubbleWindowPreset.allCases) { preset in
                        let isSelected = viewState.selectedPreset == preset
                        Button {
                            viewState.selectedPreset = preset
                        } label: {
                            Text(presetLabel(preset))
                                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isSelected ? Color.accentColor : Color.clear)
                                )
                                .foregroundStyle(isSelected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .help(presetHelpText(preset))
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

                HStack(spacing: 4) {
                    Menu {
                        ForEach(TailDroidCore.BubbleCornerSnap.allCases) { snap in
                            Button {
                                viewState.cornerSnap = snap
                            } label: {
                                HStack {
                                    Text(snap.displayName)
                                    if viewState.cornerSnap == snap {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: viewState.cornerSnap.systemImage)
                                .font(.system(size: 10.5))
                            Text(viewState.cornerSnap.displayName)
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .fixedSize()
                    .help("Choose which screen corner new bubble windows snap to")
                    FeatureInfoBadge(text: "Snaps newly launched bubble windows to a screen corner, center, or free placement.")
                }
            }

            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Text("FPS")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Target frame rate for the app bubble stream. Higher FPS is smoother but uses more bandwidth.")
                    Picker("FPS", selection: $viewState.fps) {
                        ForEach(fpsOptions, id: \.self) { value in
                            Text("\(value)").tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 168)
                    .help("Target frame rate (30–120 FPS) for the bubble virtual display")
                }

                Spacer()

                HStack(spacing: 4) {
                    Toggle("Always on Top", isOn: $viewState.alwaysOnTop)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .help("Keep launched app bubble windows floating above other Mac windows")
                    FeatureInfoBadge(text: "Keeps the app bubble window floating above other Mac windows.")
                }

                HStack(spacing: 4) {
                    Toggle("Borderless PiP", isOn: $viewState.borderless)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .help("Hide the macOS window titlebar for a sleek Picture-in-Picture bubble")
                    FeatureInfoBadge(text: "Launches the bubble without a macOS titlebar for compact Picture-in-Picture mode.")
                }

                HStack(spacing: 4) {
                    Toggle("Audio", isOn: $viewState.bubbleAudioEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .help("Forward audio from this app bubble to your Mac")
                    FeatureInfoBadge(text: "Enables audio streaming for newly launched app bubbles.")
                }
            }
        }
        .padding(11)
        .modernCard()
    }

    private var installedAppsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Installed Apps", systemImage: "square.grid.2x2")
                    .font(.system(size: 12, weight: .semibold))
                FeatureInfoBadge(text: "Star apps to pin them to the Favorites Dock. Click Launch to open an app in its own virtual display window.")
                Spacer()
                Button {
                    Task { await reloadPackages() }
                } label: {
                    HStack(spacing: 4) {
                        if viewState.isLoadingPackages {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5))
                        }
                        Text("Refresh")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isConnected || viewState.isLoadingPackages)
                .help("Reload installed Android packages from the connected device")
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(AppFilter.allCases) { filter in
                        let isSelected = viewState.appFilter == filter
                        Button {
                            viewState.appFilter = filter
                        } label: {
                            Text(filter.rawValue)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.06))
                                )
                                .foregroundStyle(isSelected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                        .help("Filter installed apps by \(filter.rawValue.lowercased())")
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("Search apps or package names...", text: $viewState.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !viewState.searchQuery.isEmpty {
                        Button {
                            viewState.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }

            if filteredPackages.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(emptyFilterMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 8)], spacing: 8) {
                        ForEach(filteredPackages.prefix(80), id: \.self) { package in
                            installedAppCard(package: package)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 240)
            }

            Divider()

            DisclosureGroup("Custom Package…", isExpanded: $viewState.isCustomPackageExpanded) {
                HStack(spacing: 6) {
                    TextField("Launch by package (e.g. com.whatsapp)", text: $viewState.manualPackageName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                    Button("Launch Bubble") {
                        let pkg = viewState.manualPackageName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !pkg.isEmpty else { return }
                        let info = ContinuityAppCatalog.friendlyInfo(for: pkg)
                        Task {
                            await launchBubble(packageName: pkg, displayName: info.name)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!isConnected || activeTarget == nil || viewState.manualPackageName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Open this package in its own virtual display bubble window")
                    FeatureInfoBadge(text: "Launches the entered Android package in an isolated virtual display window.")
                }
                .padding(.top, 6)
            }
            .font(.system(size: 11.5, weight: .medium))
        }
        .padding(11)
        .modernCard()
    }

    private func installedAppCard(package: String) -> some View {
        let info = ContinuityAppCatalog.friendlyInfo(for: package)
        let isFav = isFavorite(packageName: package)
        let isRunning = runningSession(for: package) != nil

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(info.color.opacity(0.16))
                        .frame(width: 30, height: 30)
                    Image(systemName: info.icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(info.color)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(info.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(package)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 2)

                Button {
                    toggleFavorite(packageName: package, displayName: info.name)
                } label: {
                    Image(systemName: isFav ? "star.fill" : "star")
                        .font(.system(size: 11.5))
                        .foregroundStyle(isFav ? .yellow : .secondary)
                }
                .buttonStyle(.plain)
                .help(isFav ? "Remove from Favorites" : "Favorite App")
                .disabled(selectedDevice == nil)
            }

            HStack {
                Spacer()
                if isRunning {
                    Button {
                        Task {
                            await launchBubble(packageName: package, displayName: info.name)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 6, height: 6)
                            Text("Running")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.green.opacity(0.14)))
                        .foregroundStyle(.green)
                    }
                    .buttonStyle(.plain)
                    .disabled(!isConnected || activeTarget == nil)
                    .help("\(info.name) bubble is running")
                } else {
                    Button("Launch") {
                        Task {
                            await launchBubble(packageName: package, displayName: info.name)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!isConnected || activeTarget == nil)
                    .help("Open \(info.name) in its own virtual display bubble window")
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isRunning ? Color.green.opacity(0.35) : Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private var activeSessionsCard: some View {
        let hasUnsupportedSession = appState.appBubbleManager.sessions.contains { $0.state == .unsupported }

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Active Sessions", systemImage: "rectangle.stack")
                    .font(.system(size: 12, weight: .semibold))
                FeatureInfoBadge(text: "Close ends the virtual display session; Reopen relaunches it with its saved window configuration.")
                Spacer()
                if hasUnsupportedSession, let device = selectedDevice {
                    Button("Open Main Screen") {
                        Task { await appState.openScreen(deviceID: device.id) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Open the full Android main screen mirror as a fallback")
                }
                Button("Refresh States") {
                    appState.appBubbleManager.refreshSessionStates()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if appState.appBubbleManager.sessions.isEmpty {
                Text("No app bubble sessions yet. Launch an app above to open it in its own virtual display.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(appState.appBubbleManager.sessions) { session in
                        sessionRow(session)
                    }
                }
            }
        }
        .padding(11)
        .modernCard()
    }

    private func sessionRow(_ session: FloatingAppSession) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("\(session.packageName) · \(session.configuration.width)×\(session.configuration.height) @ \(session.configuration.fps)fps")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                statusPill(for: session.state)

                if session.state == .running || session.state == .starting {
                    Button("Close") {
                        appState.appBubbleManager.closeBubble(sessionID: session.id)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Stop and close this app bubble session")
                } else {
                    Button("Reopen") {
                        guard let target = activeTarget else { return }
                        Task {
                            await appState.appBubbleManager.reopenBubble(sessionID: session.id, target: target)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!isConnected || activeTarget == nil)
                    .help("Relaunch this app bubble with its saved configuration")
                }
            }

            if let errorMessage = session.errorMessage, !errorMessage.isEmpty {
                HStack(spacing: 8) {
                    Text(errorMessage)
                        .font(.system(size: 10))
                        .foregroundStyle(session.state == .unsupported ? .orange : .red)
                    if session.state == .unsupported, let device = selectedDevice {
                        Spacer()
                        Button("Open Main Screen") {
                            Task { await appState.openScreen(deviceID: device.id) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Mirror the main Android screen instead of a virtual display")
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private func statusPill(for state: AppBubbleState) -> some View {
        let color: Color
        switch state {
        case .running: color = .green
        case .starting: color = .blue
        case .unsupported: color = .orange
        case .stopped, .disconnected: color = .secondary
        case .failed: color = .red
        }

        return Text(state.rawValue)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }

    private var emptyFilterMessage: String {
        if viewState.isLoadingPackages {
            return "Loading installed packages..."
        }
        switch viewState.appFilter {
        case .all:
            return "No matching installed packages."
        case .favorites:
            return "No matching favorite apps."
        case .running:
            return "No matching running app bubbles."
        }
    }

    private var favoriteAppsForSelectedDevice: [(packageName: String, displayName: String)] {
        guard let deviceID = selectedDevice?.id else { return [] }
        let prefix = "\(deviceID.uuidString)|"
        return appState.appBubbleManager.savedPreferences
            .filter { $0.key.hasPrefix(prefix) && $0.value.isFavorite }
            .map { (packageName: $0.value.packageName, displayName: $0.value.displayName) }
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    private func runningSession(for packageName: String) -> FloatingAppSession? {
        guard let deviceID = selectedDevice?.id else { return nil }
        return appState.appBubbleManager.sessions.first {
            $0.deviceID == deviceID && $0.packageName == packageName && ($0.state == .running || $0.state == .starting)
        }
    }

    private var filteredPackages: [String] {
        let query = viewState.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = viewState.installedPackages.filter { pkg in
            switch viewState.appFilter {
            case .all:
                break
            case .favorites:
                if !isFavorite(packageName: pkg) { return false }
            case .running:
                if runningSession(for: pkg) == nil { return false }
            }

            guard !query.isEmpty else { return true }
            let info = ContinuityAppCatalog.friendlyInfo(for: pkg)
            return pkg.lowercased().contains(query) || info.name.lowercased().contains(query)
        }

        return base.sorted { lhs, rhs in
            let lhsFav = isFavorite(packageName: lhs)
            let rhsFav = isFavorite(packageName: rhs)
            if lhsFav != rhsFav { return lhsFav && !rhsFav }
            let lhsName = ContinuityAppCatalog.friendlyInfo(for: lhs).name
            let rhsName = ContinuityAppCatalog.friendlyInfo(for: rhs).name
            return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
        }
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

    private func launchBubble(packageName: String, displayName: String) async {
        guard let deviceID = selectedDevice?.id, let target = activeTarget else { return }
        let config = VirtualDisplayConfiguration(
            preset: viewState.selectedPreset,
            fps: viewState.fps,
            alwaysOnTop: viewState.alwaysOnTop,
            borderless: viewState.borderless,
            cornerSnap: viewState.cornerSnap,
            audioEnabled: viewState.bubbleAudioEnabled
        )
        let pref = AppBubblePreferences(
            packageName: packageName,
            displayName: displayName,
            preset: viewState.selectedPreset,
            displayConfig: config,
            isFavorite: isFavorite(packageName: packageName)
        )
        appState.appBubbleManager.savePreference(pref, for: deviceID)
        _ = await appState.appBubbleManager.launchBubble(
            deviceID: deviceID,
            target: target,
            packageName: packageName,
            displayName: displayName,
            configuration: config,
            screenFrame: NSScreen.main?.visibleFrame
        )
    }

    private func loadPackagesIfNeeded() async {
        guard viewState.installedPackages.isEmpty, isConnected, let deviceID = selectedDevice?.id else { return }
        await reloadPackages(deviceID: deviceID)
    }

    private func reloadPackages(deviceID: UUID? = nil) async {
        guard let id = deviceID ?? selectedDevice?.id, isConnected else { return }
        viewState.isLoadingPackages = true
        defer { viewState.isLoadingPackages = false }
        viewState.installedPackages = await appState.loadInstalledPackages(for: id)
    }

    private func presetLabel(_ preset: BubbleWindowPreset) -> String {
        switch preset {
        case .compact: return "Compact"
        case .wide: return "Wide"
        case .mini: return "Mini"
        }
    }

    private func presetHelpText(_ preset: BubbleWindowPreset) -> String {
        switch preset {
        case .compact: return "Compact phone-sized bubble window (\(preset.windowSize.width)×\(preset.windowSize.height))"
        case .wide: return "Wide tablet-style bubble window (\(preset.windowSize.width)×\(preset.windowSize.height))"
        case .mini: return "Mini floating bubble window (\(preset.windowSize.width)×\(preset.windowSize.height))"
        }
    }
}

// MARK: - MacroLibraryView

@MainActor
private final class MacroLibraryViewState: ObservableObject {
    @Published var editingMacro: MacroDefinition?
    @Published var isPresentingEditor: Bool = false
    @Published var previewMacro: MacroDefinition?
    @Published var feedbackMessage: String?
    @Published var isErrorFeedback: Bool = false
}

public struct MacroLibraryView: View {
    @ObservedObject public var appState: AppState
    @StateObject private var viewState = MacroLibraryViewState()

    public init(appState: AppState) {
        self.appState = appState
    }

    private var isConnected: Bool { appState.selectedState.isConnected }
    private var activeTarget: String? { appState.selectedState.activeTarget }

    private var isRunningMacro: Bool {
        if case .running = appState.macroRunner.playbackState {
            return true
        }
        return false
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            toolbarCard
            playbackStatusBanner

            if let feedback = viewState.feedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: viewState.isErrorFeedback ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(viewState.isErrorFeedback ? .red : .green)
                    Text(feedback)
                        .font(.system(size: 11))
                    Spacer()
                    Button("Dismiss") {
                        viewState.feedbackMessage = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .modernCard()
            }

            if appState.macros.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No saved macros yet.")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Create a macro to automate taps, swipes, app launches, and text entry over ADB.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .modernCard()
            } else {
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(appState.macros) { macro in
                            macroRow(macro)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $viewState.isPresentingEditor) {
            if let editing = viewState.editingMacro {
                MacroEditorView(
                    appState: appState,
                    macro: editing,
                    onSave: { updated in
                        saveMacro(updated)
                        viewState.isPresentingEditor = false
                    },
                    onSaveAndRun: { updated in
                        saveMacro(updated)
                        viewState.isPresentingEditor = false
                        runMacro(updated)
                    },
                    onCancel: {
                        viewState.isPresentingEditor = false
                    }
                )
                .frame(minWidth: 640, minHeight: 540)
            }
        }
        .sheet(item: $viewState.previewMacro) { macro in
            macroPreviewSheet(macro)
                .frame(minWidth: 460, minHeight: 360)
        }
    }

    private var toolbarCard: some View {
        HStack(spacing: 8) {
            Button {
                viewState.editingMacro = MacroDefinition(name: "New Macro")
                viewState.isPresentingEditor = true
            } label: {
                Label("New Macro", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                importMacroJSON()
            } label: {
                Label("Import JSON", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Import a macro definition from a .json file")

            FeatureInfoBadge(text: "Import or Export macros as JSON files to back up or share automation steps.")

            Spacer()

            FeatureInfoBadge(text: "Immediately stops any running macro playback. Press ⌘⇧M to run the top macro.")

            Button {
                appState.macroRunner.stop()
            } label: {
                Label("Stop Macro", systemImage: "stop.fill")
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .controlSize(.small)
            .disabled(!isRunningMacro)
            .help("Kill-switch to immediately cancel running macro playback")
        }
        .padding(10)
        .modernCard()
    }

    @ViewBuilder
    private var playbackStatusBanner: some View {
        switch appState.macroRunner.playbackState {
        case .idle:
            EmptyView()
        case .recording:
            statusStrip(icon: "record.circle", color: .red, text: "Recording macro steps...")
        case .running(_, let stepIndex, let totalSteps):
            statusStrip(
                icon: "play.circle.fill",
                color: .accentColor,
                text: "Running step \(min(stepIndex + 1, max(1, totalSteps))) of \(totalSteps)..."
            )
        case .completed:
            statusStrip(icon: "checkmark.circle.fill", color: .green, text: "Macro completed.")
        case .cancelled:
            statusStrip(icon: "stop.circle.fill", color: .orange, text: "Macro playback stopped.")
        case .failed(let message):
            statusStrip(icon: "exclamationmark.triangle.fill", color: .red, text: "Macro failed: \(message)")
        }
    }

    private func statusStrip(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11.5))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11, weight: .medium))
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.12))
        )
    }

    private func macroRow(_ macro: MacroDefinition) -> some View {
        let isFirst = appState.macros.first?.id == macro.id

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(macro.name)
                        .font(.system(size: 12, weight: .semibold))
                    Text("\(macro.steps.count) steps")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .foregroundStyle(.secondary)
                }

                if let targetPackage = macro.targetPackage, !targetPackage.isEmpty {
                    Text(targetPackage)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Group {
                if isFirst {
                    Button {
                        viewState.previewMacro = macro
                    } label: {
                        Label("Run (⌘⇧M)", systemImage: "play.fill")
                    }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .help("Preview and run this macro (shortcut: ⌘⇧M)")
                } else {
                    Button {
                        viewState.previewMacro = macro
                    } label: {
                        Label("Run", systemImage: "play.fill")
                    }
                    .help("Preview and run this macro")
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(!isConnected || activeTarget == nil || isRunningMacro)

            Button("Edit") {
                viewState.editingMacro = macro
                viewState.isPresentingEditor = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Edit macro steps and target package")

            Button("Duplicate") {
                duplicateMacro(macro)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Create a copy of this macro")

            Button("Export") {
                exportMacroJSON(macro)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Export this macro as a .json file")

            Button(role: .destructive) {
                deleteMacro(macro)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Delete Macro")
        }
        .padding(10)
        .modernCard()
    }

    private func macroPreviewSheet(_ macro: MacroDefinition) -> some View {
        let hasSensitiveText = macro.steps.contains { step in
            if let text = step.text, MacroRunner.containsSensitivePattern(text) {
                return true
            }
            return false
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Preview Before Run")
                        .font(.headline)
                    Text("\(macro.name) · \(macro.steps.count) step(s)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if hasSensitiveText {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .foregroundStyle(.red)
                    Text("Warning: This macro contains text matching sensitive credential/OTP patterns and may be blocked by MacroRunner.")
                        .font(.system(size: 11))
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.12)))
            }

            List(Array(macro.steps.enumerated()), id: \.element.id) { index, step in
                HStack(spacing: 8) {
                    Text("\(index + 1).")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(stepSummary(step))
                        .font(.system(size: 11.5))
                    Spacer()
                }
            }

            HStack {
                Button("Cancel") {
                    viewState.previewMacro = nil
                }
                Spacer()
                Button("Run Now") {
                    viewState.previewMacro = nil
                    runMacro(macro)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isConnected || activeTarget == nil || isRunningMacro)
            }
        }
        .padding(16)
    }

    private func runMacro(_ macro: MacroDefinition) {
        guard let target = activeTarget else { return }
        let maxSize = appState.selectedDevice?.preferences.maxSize ?? 1920
        let width = min(1080, maxSize)
        let height = 2400
        appState.macroRunner.run(
            macro: macro,
            target: target,
            displayWidth: width,
            displayHeight: height,
            adb: appState.adbClient
        )
    }

    private func saveMacro(_ macro: MacroDefinition) {
        var updatedList = appState.macros
        if let idx = updatedList.firstIndex(where: { $0.id == macro.id }) {
            updatedList[idx] = macro
        } else {
            updatedList.insert(macro, at: 0)
        }
        appState.macros = updatedList
        do {
            try MacroRepository.saveMacros(updatedList)
            viewState.isErrorFeedback = false
            viewState.feedbackMessage = "Saved '\(macro.name)'."
        } catch {
            viewState.isErrorFeedback = true
            viewState.feedbackMessage = error.localizedDescription
        }
    }

    private func duplicateMacro(_ macro: MacroDefinition) {
        let copy = MacroDefinition(
            name: "\(macro.name) Copy",
            deviceID: macro.deviceID,
            targetPackage: macro.targetPackage,
            shortcutKey: macro.shortcutKey,
            steps: macro.steps
        )
        saveMacro(copy)
    }

    private func deleteMacro(_ macro: MacroDefinition) {
        appState.macros.removeAll { $0.id == macro.id }
        do {
            try MacroRepository.saveMacros(appState.macros)
        } catch {
            viewState.isErrorFeedback = true
            viewState.feedbackMessage = error.localizedDescription
        }
    }

    private func exportMacroJSON(_ macro: MacroDefinition) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(macro.name.replacingOccurrences(of: " ", with: "_")).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try MacroRepository.exportMacro(macro, to: url)
            viewState.isErrorFeedback = false
            viewState.feedbackMessage = "Exported '\(macro.name)'."
        } catch {
            viewState.isErrorFeedback = true
            viewState.feedbackMessage = error.localizedDescription
        }
    }

    private func importMacroJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let imported = try MacroRepository.importMacro(from: url)
            saveMacro(imported)
        } catch {
            viewState.isErrorFeedback = true
            viewState.feedbackMessage = error.localizedDescription
        }
    }

    private func stepSummary(_ step: MacroStep) -> String {
        switch step.kind {
        case .launchApp:
            return "Launch \(step.packageName ?? "app")"
        case .tap:
            let p = step.startPoint ?? NormalizedPoint(x: 0.5, y: 0.5)
            return String(format: "Tap (%.2f, %.2f)", p.x, p.y)
        case .longPress:
            let p = step.startPoint ?? NormalizedPoint(x: 0.5, y: 0.5)
            return String(format: "Long Press (%.2f, %.2f) · %dms", p.x, p.y, step.durationMs ?? 800)
        case .swipe:
            let s = step.startPoint ?? NormalizedPoint(x: 0.5, y: 0.7)
            let e = step.endPoint ?? NormalizedPoint(x: 0.5, y: 0.3)
            return String(format: "Swipe (%.2f, %.2f) → (%.2f, %.2f)", s.x, s.y, e.x, e.y)
        case .inputText:
            return "Input Text \"\(step.text ?? "")\""
        case .keyEvent:
            return "Key Event: \(step.keyEvent?.displayName ?? "Back")"
        case .wait:
            return "Wait \(step.waitMs ?? 500)ms"
        case .screenshot:
            return "Capture Screenshot"
        case .waitForFocus:
            return "Wait for Focus: \(step.expectedPackageOrFocus ?? "")"
        }
    }
}

// MARK: - MacroEditorView

@MainActor
private final class MacroEditorViewState: ObservableObject {
    let macroID: UUID
    let createdAt: Date
    @Published var name: String
    @Published var targetPackage: String
    @Published var steps: [MacroStep]
    @Published var newStepKind: MacroActionKind = .tap
    @Published var showPreview: Bool = false
    @Published var validationError: String?

    init(macro: MacroDefinition) {
        self.macroID = macro.id
        self.createdAt = macro.createdAt
        self.name = macro.name
        self.targetPackage = macro.targetPackage ?? ""
        self.steps = macro.steps
    }

    func buildMacro() -> MacroDefinition {
        let trimmedPackage = targetPackage.trimmingCharacters(in: .whitespacesAndNewlines)
        return MacroDefinition(
            id: macroID,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            targetPackage: trimmedPackage.isEmpty ? nil : trimmedPackage,
            steps: steps,
            createdAt: createdAt,
            updatedAt: Date()
        )
    }
}

public struct MacroEditorView: View {
    @ObservedObject public var appState: AppState
    @StateObject private var viewState: MacroEditorViewState
    public let onSave: (MacroDefinition) -> Void
    public let onSaveAndRun: (MacroDefinition) -> Void
    public let onCancel: () -> Void

    public init(
        appState: AppState,
        macro: MacroDefinition,
        onSave: @escaping (MacroDefinition) -> Void,
        onSaveAndRun: @escaping (MacroDefinition) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.appState = appState
        _viewState = StateObject(wrappedValue: MacroEditorViewState(macro: macro))
        self.onSave = onSave
        self.onSaveAndRun = onSaveAndRun
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Macro Editor")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Preview") {
                    viewState.showPreview.toggle()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("Macro name", text: $viewState.name)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Target Package (optional)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("com.example.app", text: $viewState.targetPackage)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                }
            }

            recorderCard

            HStack(spacing: 8) {
                Picker("Step Kind", selection: $viewState.newStepKind) {
                    ForEach(MacroActionKind.allCases, id: \.self) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .frame(width: 220)

                Button {
                    appendDefaultStep(kind: viewState.newStepKind)
                } label: {
                    Label("Add Step", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()
            }

            List {
                ForEach(Array(viewState.steps.enumerated()), id: \.element.id) { index, _ in
                    stepEditorRow(index: index)
                }
                .onMove { source, destination in
                    viewState.steps.move(fromOffsets: source, toOffset: destination)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            if viewState.showPreview {
                previewBanner
            }

            if let error = viewState.validationError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Save") {
                    commit(runAfterSave: false)
                }
                .buttonStyle(.bordered)
                Button("Save & Run") {
                    commit(runAfterSave: true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!appState.selectedState.isConnected)
            }
        }
        .padding(16)
    }

    private var recorderCard: some View {
        let recorder = appState.macroRecorder
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    if recorder.isRecording {
                        recorder.stopRecording()
                    } else {
                        recorder.startRecording()
                    }
                } label: {
                    Label(
                        recorder.isRecording ? "Stop Recording" : "Record Steps",
                        systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(recorder.isRecording ? .red : .accentColor)
                .controlSize(.small)
                .help(recorder.isRecording ? "Stop capturing mouse clicks and drags" : "Record live clicks and drags as macro steps (requires Accessibility permission)")

                FeatureInfoBadge(text: "Captures live mouse clicks and drags as normalized coordinates. Requires macOS Accessibility permission; manual step entry works without it.")

                if !recorder.recordedSteps.isEmpty {
                    Button("Append \(recorder.recordedSteps.count) Recorded Step(s)") {
                        viewState.steps.append(contentsOf: recorder.recordedSteps)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                if !recorder.accessibilityGranted {
                    Button("Open Accessibility Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            Text(
                recorder.accessibilityGranted
                    ? "Accessibility permission granted. Live click/drag recording captures normalized (x, y) coordinates; you can also add or edit steps manually below."
                    : "Accessibility permission is not granted for live CGEventTap capture. Grant Accessibility in System Settings, or use manual step entry below as a full fallback."
            )
            .font(.system(size: 10.5))
            .foregroundStyle(recorder.accessibilityGranted ? Color.secondary : Color.orange)
        }
        .padding(10)
        .modernCard()
    }

    private func stepEditorRow(index: Int) -> some View {
        let step = viewState.steps[index]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("#\(index + 1)")
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(.secondary)

                Text(step.kind.rawValue)
                    .font(.system(size: 11.5, weight: .semibold))

                Spacer()

                Button {
                    guard index > 0 else { return }
                    viewState.steps.swapAt(index, index - 1)
                } label: {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)

                Button {
                    guard index + 1 < viewState.steps.count else { return }
                    viewState.steps.swapAt(index, index + 1)
                } label: {
                    Image(systemName: "arrow.down")
                }
                .buttonStyle(.borderless)
                .disabled(index + 1 >= viewState.steps.count)

                Button(role: .destructive) {
                    viewState.steps.remove(at: index)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }

            stepFieldsEditor(index: index, kind: step.kind)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func stepFieldsEditor(index: Int, kind: MacroActionKind) -> some View {
        switch kind {
        case .launchApp:
            TextField("Package name (e.g. com.android.settings)", text: Binding(
                get: { viewState.steps[index].packageName ?? "" },
                set: { viewState.steps[index].packageName = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))

        case .tap:
            normalizedPointEditor(label: "Point", point: Binding(
                get: { viewState.steps[index].startPoint ?? NormalizedPoint(x: 0.5, y: 0.5) },
                set: { viewState.steps[index].startPoint = $0 }
            ))

        case .longPress:
            HStack(spacing: 10) {
                normalizedPointEditor(label: "Point", point: Binding(
                    get: { viewState.steps[index].startPoint ?? NormalizedPoint(x: 0.5, y: 0.5) },
                    set: { viewState.steps[index].startPoint = $0 }
                ))
                TextField("ms", value: Binding(
                    get: { viewState.steps[index].durationMs ?? 800 },
                    set: { viewState.steps[index].durationMs = max(100, $0) }
                ), format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 70)
            }

        case .swipe:
            VStack(alignment: .leading, spacing: 4) {
                normalizedPointEditor(label: "Start", point: Binding(
                    get: { viewState.steps[index].startPoint ?? NormalizedPoint(x: 0.5, y: 0.7) },
                    set: { viewState.steps[index].startPoint = $0 }
                ))
                normalizedPointEditor(label: "End", point: Binding(
                    get: { viewState.steps[index].endPoint ?? NormalizedPoint(x: 0.5, y: 0.3) },
                    set: { viewState.steps[index].endPoint = $0 }
                ))
            }

        case .inputText:
            TextField("Text to type", text: Binding(
                get: { viewState.steps[index].text ?? "" },
                set: { viewState.steps[index].text = $0 }
            ))
            .textFieldStyle(.roundedBorder)

        case .keyEvent:
            Picker("Key Event", selection: Binding(
                get: { viewState.steps[index].keyEvent ?? .back },
                set: { viewState.steps[index].keyEvent = $0 }
            )) {
                ForEach(AndroidKeyEvent.allCases, id: \.self) { key in
                    Text(key.displayName).tag(key)
                }
            }
            .frame(width: 200)

        case .wait:
            HStack(spacing: 6) {
                Text("Duration (ms):")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("500", value: Binding(
                    get: { viewState.steps[index].waitMs ?? 500 },
                    set: { viewState.steps[index].waitMs = max(0, $0) }
                ), format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 90)
            }

        case .screenshot:
            Text("Captures a device screenshot during execution.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)

        case .waitForFocus:
            TextField("Expected focused package or window", text: Binding(
                get: { viewState.steps[index].expectedPackageOrFocus ?? "" },
                set: { viewState.steps[index].expectedPackageOrFocus = $0 }
            ))
            .textFieldStyle(.roundedBorder)
            .font(.system(size: 11, design: .monospaced))
        }
    }

    private func normalizedPointEditor(label: String, point: Binding<NormalizedPoint>) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .leading)
            Text("x:")
                .font(.system(size: 10.5))
            TextField("0.5", value: Binding(
                get: { point.wrappedValue.x },
                set: { point.wrappedValue = NormalizedPoint(x: $0, y: point.wrappedValue.y) }
            ), format: .number.precision(.fractionLength(2)))
            .textFieldStyle(.roundedBorder)
            .frame(width: 62)

            Text("y:")
                .font(.system(size: 10.5))
            TextField("0.5", value: Binding(
                get: { point.wrappedValue.y },
                set: { point.wrappedValue = NormalizedPoint(x: point.wrappedValue.x, y: $0) }
            ), format: .number.precision(.fractionLength(2)))
            .textFieldStyle(.roundedBorder)
            .frame(width: 62)
        }
    }

    private var previewBanner: some View {
        let candidate = viewState.buildMacro()
        return VStack(alignment: .leading, spacing: 4) {
            Text("Preview: \(candidate.name.isEmpty ? "Untitled" : candidate.name) (\(candidate.steps.count) steps)")
                .font(.system(size: 11, weight: .semibold))
            Text(candidate.steps.map { $0.kind.rawValue }.joined(separator: " → "))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modernCard()
    }

    private func appendDefaultStep(kind: MacroActionKind) {
        let step: MacroStep
        switch kind {
        case .launchApp:
            let pkg = viewState.targetPackage.isEmpty ? "com.android.settings" : viewState.targetPackage
            step = MacroStep(kind: .launchApp, packageName: pkg)
        case .tap:
            step = MacroStep(kind: .tap, startPoint: NormalizedPoint(x: 0.5, y: 0.5))
        case .swipe:
            step = MacroStep(
                kind: .swipe,
                startPoint: NormalizedPoint(x: 0.5, y: 0.75),
                endPoint: NormalizedPoint(x: 0.5, y: 0.25),
                durationMs: 300
            )
        case .longPress:
            step = MacroStep(kind: .longPress, startPoint: NormalizedPoint(x: 0.5, y: 0.5), durationMs: 800)
        case .inputText:
            step = MacroStep(kind: .inputText, text: "")
        case .keyEvent:
            step = MacroStep(kind: .keyEvent, keyEvent: .back)
        case .wait:
            step = MacroStep(kind: .wait, waitMs: 500)
        case .screenshot:
            step = MacroStep(kind: .screenshot)
        case .waitForFocus:
            let pkg = viewState.targetPackage.isEmpty ? "com.android.settings" : viewState.targetPackage
            step = MacroStep(kind: .waitForFocus, expectedPackageOrFocus: pkg)
        }
        viewState.steps.append(step)
    }

    private func commit(runAfterSave: Bool) {
        let macro = viewState.buildMacro()
        do {
            try MacroRepository.validate(macro)
            viewState.validationError = nil
            if runAfterSave {
                onSaveAndRun(macro)
            } else {
                onSave(macro)
            }
        } catch {
            viewState.validationError = error.localizedDescription
        }
    }
}

// MARK: - HandoffView

@MainActor
private final class HandoffViewState: ObservableObject {
    @Published var manualURLString: String = ""
    @Published var browserTabURL: String = ""
    @Published var browserTabTitle: String?
    @Published var browserTabAppName: String?
    @Published var feedbackText: String?
    @Published var isError: Bool = false
}

public struct HandoffView: View {
    @ObservedObject public var appState: AppState
    @StateObject private var viewState = HandoffViewState()

    public init(appState: AppState) {
        self.appState = appState
    }

    private var selectedDevice: PairedDevice? { appState.selectedDevice }
    private var isConnected: Bool { appState.selectedState.isConnected }
    private var activeTarget: String? { appState.selectedState.activeTarget }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                sendURLCard
                handoffHistoryCard
                remoteHotspotCard
            }
        }
        .onAppear {
            refreshBrowserTab()
        }
    }

    private var sendURLCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("URL Handoff", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Toggle("Auto-open incoming on Mac", isOn: Binding(
                        get: { appState.handoffService.preferences.autoOpenOnMac },
                        set: { appState.handoffService.preferences.autoOpenOnMac = $0 }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
                    .help("Automatically open URLs sent from Android in your Mac's default browser")
                    FeatureInfoBadge(text: "When enabled, URLs received from your Android device open automatically on your Mac.")
                }
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewState.browserTabAppName ?? "Active Mac Browser Tab")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    if viewState.browserTabURL.isEmpty {
                        Text("No active Safari or Chrome tab detected.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(viewState.browserTabTitle ?? viewState.browserTabURL)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Text(viewState.browserTabURL)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Button("Detect Tab") {
                    refreshBrowserTab()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Grab the active Safari or Chrome browser tab URL")
                FeatureInfoBadge(text: "Grabs the URL from your frontmost Safari or Chrome tab so you can hand it off to your phone.")
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )

            HStack(spacing: 8) {
                TextField("https://example.com", text: $viewState.manualURLString)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))

                Button {
                    Task { await sendManualOrTabURL() }
                } label: {
                    Label("Send to Phone (⌘⇧L)", systemImage: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!isConnected || activeTarget == nil)
                .help("Send this URL to open on your Android phone (⌘⇧L)")
                FeatureInfoBadge(text: "Pushes the URL to your connected Android device and opens it in its browser (⌘⇧L).")
            }

            if let feedback = viewState.feedbackText {
                Text(feedback)
                    .font(.system(size: 10.5))
                    .foregroundStyle(viewState.isError ? .red : .green)
            }
        }
        .padding(11)
        .modernCard()
    }

    private var handoffHistoryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("Handoff History", systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 12, weight: .semibold))
                FeatureInfoBadge(text: "Open on Mac launches the URL locally; Open on Android sends it back to your phone.")
            }

            if appState.handoffService.history.isEmpty {
                Text("No handoff events recorded yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(appState.handoffService.history) { item in
                        historyRow(item)
                    }
                }
            }
        }
        .padding(11)
        .modernCard()
    }

    private func historyRow(_ item: HandoffPayload) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.direction == .macToAndroid ? "laptopcomputer.and.iphone" : "iphone.and.arrow.forward")
                .font(.system(size: 12))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title ?? item.urlString)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Text(item.urlString)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button("Open on Mac") {
                if let url = HandoffService.validateURL(item.urlString) {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open this URL in your Mac's default browser")

            Button("Open on Android") {
                guard let url = HandoffService.validateURL(item.urlString) else { return }
                Task { await sendURL(url, title: item.title) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!isConnected || activeTarget == nil)
            .help("Send and open this URL on your Android phone")

            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(item.urlString, forType: .string)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }

    private var remoteHotspotCard: some View {
        let hotspotState = selectedDevice.flatMap { appState.hotspotController.stateByDevice[$0.id] } ?? HotspotState()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Remote Hotspot", systemImage: "personalhotspot")
                    .font(.system(size: 12, weight: .semibold))
                FeatureInfoBadge(text: "Probe checks tether state, Toggle/Disable switches the Android hotspot over ADB, and Open Tethering Settings opens Android's hotspot screen.")
                Spacer()
                hotspotPill(hotspotState.status)
            }

            if !hotspotState.detailMessage.isEmpty {
                Text(hotspotState.detailMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Probe Status") {
                    guard let deviceID = selectedDevice?.id, let target = activeTarget else { return }
                    Task {
                        await appState.hotspotController.refreshState(
                            deviceID: deviceID,
                            target: target,
                            adb: appState.adbClient
                        )
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isConnected || activeTarget == nil || appState.hotspotController.isBusy)
                .help("Query the current Android hotspot status over ADB")

                Button(hotspotState.status == .enabled ? "Disable Hotspot" : "Toggle Hotspot") {
                    guard let deviceID = selectedDevice?.id, let target = activeTarget else { return }
                    let enable = hotspotState.status != .enabled
                    Task {
                        _ = await appState.hotspotController.toggleHotspot(
                            deviceID: deviceID,
                            target: target,
                            enable: enable,
                            adb: appState.adbClient
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!isConnected || activeTarget == nil || appState.hotspotController.isBusy)
                .help(hotspotState.status == .enabled ? "Turn off the Android Wi-Fi hotspot" : "Enable or toggle the Android Wi-Fi hotspot")

                Button("Open Tethering Settings") {
                    guard let target = activeTarget else { return }
                    Task {
                        try? await appState.adbClient.openTetheringSettings(target: target)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!isConnected || activeTarget == nil)
                .help("Open Android's Hotspot & Tethering settings screen on the phone")

                Spacer()
            }
        }
        .padding(11)
        .modernCard()
    }

    private func hotspotPill(_ status: HotspotStatus) -> some View {
        let color: Color
        switch status {
        case .enabled: color = .green
        case .disabled: color = .secondary
        case .unsupported, .permissionRequired: color = .orange
        case .unknown: color = .secondary
        }

        return Text(status.rawValue)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }

    private func refreshBrowserTab() {
        if let tab = HandoffService.extractActiveBrowserTab() {
            viewState.browserTabURL = tab.url.absoluteString
            viewState.browserTabTitle = tab.title
            viewState.browserTabAppName = tab.appName
            if viewState.manualURLString.isEmpty {
                viewState.manualURLString = tab.url.absoluteString
            }
        } else {
            viewState.browserTabURL = ""
            viewState.browserTabTitle = nil
            viewState.browserTabAppName = nil
        }
    }

    private func sendManualOrTabURL() async {
        let raw = viewState.manualURLString.isEmpty ? viewState.browserTabURL : viewState.manualURLString
        guard let validURL = HandoffService.validateURL(raw) else {
            viewState.isError = true
            viewState.feedbackText = "Enter a valid http or https URL."
            return
        }
        await sendURL(validURL, title: viewState.browserTabTitle)
    }

    private func sendURL(_ url: URL, title: String?) async {
        guard let deviceID = selectedDevice?.id, let target = activeTarget else { return }
        do {
            try await appState.handoffService.sendToAndroid(
                url: url,
                title: title,
                deviceID: deviceID,
                target: target,
                adb: appState.adbClient
            )
            viewState.isError = false
            viewState.feedbackText = "Sent \(url.absoluteString) to phone."
        } catch {
            viewState.isError = true
            viewState.feedbackText = error.localizedDescription
        }
    }
}

// MARK: - CameraView

@MainActor
private final class CameraViewState: ObservableObject {
    @Published var lens: CameraLens = .rear
    @Published var profile: CameraProfile = .p1080x30
    @Published var bitrateKbps: Int = 4000
}

public struct CameraView: View {
    @ObservedObject public var appState: AppState
    @StateObject private var viewState = CameraViewState()

    private let bitrateOptions = [1500, 2500, 4000, 6000, 8000]

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        let streamState = appState.cameraStreamManager.state

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                streamControlsCard(streamState)
                liveMetricsCard(streamState)
                extensionStatusCard
            }
        }
    }

    private func streamControlsCard(_ streamState: CameraStreamState) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Virtual Webcam Receiver", systemImage: "video.fill")
                    .font(.system(size: 12, weight: .semibold))
                FeatureInfoBadge(text: "Listens for incoming Android camera video frames and feeds them to the macOS virtual webcam.")
                Spacer()
                Button(streamState.isStreaming ? "Stop Receiver" : "Start Receiver") {
                    if streamState.isStreaming {
                        appState.cameraStreamManager.stopListening()
                    } else {
                        appState.cameraStreamManager.updateSettings(
                            lens: viewState.lens,
                            profile: viewState.profile,
                            bitrateKbps: viewState.bitrateKbps
                        )
                        appState.cameraStreamManager.startListening()
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(streamState.isStreaming ? .red : .accentColor)
                .controlSize(.small)
                .help(streamState.isStreaming ? "Stop listening for Android camera frames" : "Start listening for Android camera frames")
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text("Lens")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        FeatureInfoBadge(text: "Selects the Android phone's Rear or Front camera lens.")
                    }
                    Picker("Lens", selection: $viewState.lens) {
                        Text("Rear").tag(CameraLens.rear)
                        Text("Front").tag(CameraLens.front)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .help("Choose Rear or Front Android camera")
                    .onChange(of: viewState.lens) { _, _ in applyCameraSettings() }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text("Profile")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        FeatureInfoBadge(text: "Sets the virtual webcam stream resolution and frame rate (720p30 or 1080p30).")
                    }
                    Picker("Profile", selection: $viewState.profile) {
                        Text("720p30").tag(CameraProfile.p720x30)
                        Text("1080p30").tag(CameraProfile.p1080x30)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .help("Choose 720p30 or 1080p30 stream resolution")
                    .onChange(of: viewState.profile) { _, _ in applyCameraSettings() }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Bitrate")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Picker("Bitrate", selection: $viewState.bitrateKbps) {
                        ForEach(bitrateOptions, id: \.self) { kbps in
                            Text("\(kbps) kbps").tag(kbps)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)
                    .onChange(of: viewState.bitrateKbps) { _, _ in applyCameraSettings() }
                }
            }

            if let errorMessage = streamState.errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
            }
        }
        .padding(11)
        .modernCard()
    }

    private func liveMetricsCard(_ streamState: CameraStreamState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Live Stream Metrics", systemImage: "waveform.path.ecg")
                .font(.system(size: 12, weight: .semibold))

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                metricTile(title: "FPS", value: String(format: "%.1f", streamState.fps))
                metricTile(title: "Latency", value: "\(streamState.latencyMs) ms")
                metricTile(title: "Dropped", value: "\(streamState.droppedFrames)")
                metricTile(
                    title: "Battery Temp",
                    value: streamState.batteryTempC.map { String(format: "%.1f °C", $0) } ?? "—"
                )
            }
        }
        .padding(11)
        .modernCard()
    }

    private func metricTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private var extensionStatusCard: some View {
        let status = appState.virtualCameraManager.extensionStatus
        let detail = appState.virtualCameraManager.statusDetail

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("macOS Camera Extension (CMIO)", systemImage: "puzzlepiece.extension")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                extensionStatusPill(status)
            }

            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Setup & Approval Requirements:")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("1. Build/install TailDroid as a Developer ID signed app in /Applications/TailDroid.app.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("2. Click Activate System Extension, then approve TailDroid Camera Extension in System Settings → General → Login Items & Extensions → Camera Extensions.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            )

            HStack(spacing: 8) {
                Button("Activate System Extension") {
                    appState.virtualCameraManager.requestActivation()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Install and register the CMIO Camera Extension with macOS")

                FeatureInfoBadge(text: "Registers the macOS Camera Extension (requires approval in Login Items & Extensions); Deactivate removes it.")

                Button("Deactivate System Extension") {
                    appState.virtualCameraManager.requestDeactivation()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Uninstall and deactivate the macOS Camera Extension")

                Button("Open Login Items & Extensions") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(11)
        .modernCard()
    }

    private func extensionStatusPill(_ status: CameraExtensionStatus) -> some View {
        let color: Color
        switch status {
        case .active: color = .green
        case .awaitingUserApproval: color = .orange
        case .blockedOrNeedsXcodeSigning, .error: color = .red
        case .notInstalled: color = .secondary
        }

        return Text(status.rawValue)
            .font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.16)))
            .foregroundStyle(color)
    }

    private func applyCameraSettings() {
        appState.cameraStreamManager.updateSettings(
            lens: viewState.lens,
            profile: viewState.profile,
            bitrateKbps: viewState.bitrateKbps
        )
    }
}

// MARK: - Friendly App Catalog Helper

private enum ContinuityAppCatalog {
    static func friendlyInfo(for package: String) -> (name: String, icon: String, color: Color) {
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
