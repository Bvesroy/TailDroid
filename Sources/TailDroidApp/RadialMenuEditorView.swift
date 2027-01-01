import AppKit
import Combine
import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

// MARK: - Action Kind Helper

private enum RadialActionKind: String, CaseIterable, Identifiable {
    case none
    // Device Control
    case home
    case back
    case recents
    case lockScreen
    case wakeDevice
    case powerMenu
    case rotateScreen
    case refreshConnection
    case openScreen
    case closeScreen
    // Communication
    case openDialer
    case makeCall
    case answerCall
    case endCall
    case toggleMacMic
    case audioRouting
    // Applications
    case launchApp
    case launchBubble
    case switchApps
    case openTools
    // Media
    case volumeUp
    case volumeDown
    case volumeMute
    case screenshot
    case screenRecord
    case mediaPlayPause
    case mediaNext
    case mediaPrev
    // Connectivity
    case toggleWifiSettings
    case toggleBluetoothSettings
    case networkStatus
    case tailscaleStatus
    case wakeCompanionADB
    case urlHandoff
    case pushClipboard
    case pullClipboard
    // Custom
    case runMacro
    case customADBCommand
    case openMacApp
    case shellScript

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "None (Submenu / Hub)"
        case .home: return "Home"
        case .back: return "Back"
        case .recents: return "Recents"
        case .lockScreen: return "Lock Screen"
        case .wakeDevice: return "Wake Device"
        case .powerMenu: return "Power Menu"
        case .rotateScreen: return "Rotate Screen"
        case .refreshConnection: return "Refresh Connection"
        case .openScreen: return "Open Screen"
        case .closeScreen: return "Close Screen"
        case .openDialer: return "Open Dialer"
        case .makeCall: return "Make Call"
        case .answerCall: return "Answer Call"
        case .endCall: return "End Call"
        case .toggleMacMic: return "Toggle Mac Mic"
        case .audioRouting: return "Audio Routing"
        case .launchApp: return "Launch App"
        case .launchBubble: return "Launch App Bubble"
        case .switchApps: return "Switch Apps"
        case .openTools: return "Open Tools"
        case .volumeUp: return "Volume Up"
        case .volumeDown: return "Volume Down"
        case .volumeMute: return "Mute Volume"
        case .screenshot: return "Screenshot"
        case .screenRecord: return "Screen Record"
        case .mediaPlayPause: return "Play / Pause"
        case .mediaNext: return "Next Track"
        case .mediaPrev: return "Previous Track"
        case .toggleWifiSettings: return "Wi-Fi Settings"
        case .toggleBluetoothSettings: return "Bluetooth Settings"
        case .networkStatus: return "Network Status"
        case .tailscaleStatus: return "Tailscale Status"
        case .wakeCompanionADB: return "Wake Companion ADB"
        case .urlHandoff: return "URL Handoff"
        case .pushClipboard: return "Push Clipboard"
        case .pullClipboard: return "Pull Clipboard"
        case .runMacro: return "Run Macro"
        case .customADBCommand: return "Custom ADB Command"
        case .openMacApp: return "Open Mac App"
        case .shellScript: return "Shell Script"
        }
    }

    init(action: RadialActionType) {
        switch action {
        case .home: self = .home
        case .back: self = .back
        case .recents: self = .recents
        case .lockScreen: self = .lockScreen
        case .wakeDevice: self = .wakeDevice
        case .powerMenu: self = .powerMenu
        case .rotateScreen: self = .rotateScreen
        case .refreshConnection: self = .refreshConnection
        case .openScreen: self = .openScreen
        case .closeScreen: self = .closeScreen
        case .openDialer: self = .openDialer
        case .makeCall: self = .makeCall
        case .answerCall: self = .answerCall
        case .endCall: self = .endCall
        case .toggleMacMic: self = .toggleMacMic
        case .audioRouting: self = .audioRouting
        case .launchApp: self = .launchApp
        case .launchBubble: self = .launchBubble
        case .switchApps: self = .switchApps
        case .openTools: self = .openTools
        case .volumeUp: self = .volumeUp
        case .volumeDown: self = .volumeDown
        case .volumeMute: self = .volumeMute
        case .screenshot: self = .screenshot
        case .screenRecord: self = .screenRecord
        case .mediaPlayPause: self = .mediaPlayPause
        case .mediaNext: self = .mediaNext
        case .mediaPrev: self = .mediaPrev
        case .toggleWifiSettings: self = .toggleWifiSettings
        case .toggleBluetoothSettings: self = .toggleBluetoothSettings
        case .networkStatus: self = .networkStatus
        case .tailscaleStatus: self = .tailscaleStatus
        case .wakeCompanionADB: self = .wakeCompanionADB
        case .urlHandoff: self = .urlHandoff
        case .pushClipboard: self = .pushClipboard
        case .pullClipboard: self = .pullClipboard
        case .runMacro: self = .runMacro
        case .customADBCommand: self = .customADBCommand
        case .openMacApp: self = .openMacApp
        case .shellScript: self = .shellScript
        case .none: self = .none
        }
    }

    func makeAction(
        packageName: String,
        phoneNumber: String,
        adbCommand: String,
        shellScript: String,
        macAppTarget: String,
        requiresConfirmation: Bool,
        macroID: UUID?
    ) -> RadialActionType {
        switch self {
        case .none: return .none
        case .home: return .home
        case .back: return .back
        case .recents: return .recents
        case .lockScreen: return .lockScreen
        case .wakeDevice: return .wakeDevice
        case .powerMenu: return .powerMenu
        case .rotateScreen: return .rotateScreen
        case .refreshConnection: return .refreshConnection
        case .openScreen: return .openScreen
        case .closeScreen: return .closeScreen
        case .openDialer: return .openDialer
        case .makeCall: return .makeCall(number: phoneNumber)
        case .answerCall: return .answerCall
        case .endCall: return .endCall
        case .toggleMacMic: return .toggleMacMic
        case .audioRouting: return .audioRouting
        case .launchApp: return .launchApp(packageName: packageName)
        case .launchBubble: return .launchBubble(packageName: packageName)
        case .switchApps: return .switchApps
        case .openTools: return .openTools
        case .volumeUp: return .volumeUp
        case .volumeDown: return .volumeDown
        case .volumeMute: return .volumeMute
        case .screenshot: return .screenshot
        case .screenRecord: return .screenRecord
        case .mediaPlayPause: return .mediaPlayPause
        case .mediaNext: return .mediaNext
        case .mediaPrev: return .mediaPrev
        case .toggleWifiSettings: return .toggleWifiSettings
        case .toggleBluetoothSettings: return .toggleBluetoothSettings
        case .networkStatus: return .networkStatus
        case .tailscaleStatus: return .tailscaleStatus
        case .wakeCompanionADB: return .wakeCompanionADB
        case .urlHandoff: return .urlHandoff
        case .pushClipboard: return .pushClipboard
        case .pullClipboard: return .pullClipboard
        case .runMacro: return .runMacro(macroID: macroID ?? UUID())
        case .customADBCommand: return .customADBCommand(command: adbCommand, requiresConfirmation: requiresConfirmation)
        case .openMacApp: return .openMacApp(target: macAppTarget)
        case .shellScript: return .shellScript(script: shellScript, requiresConfirmation: requiresConfirmation)
        }
    }
}

private enum PositionModeOption: String, CaseIterable, Identifiable {
    case mouseCursor = "Mouse Cursor"
    case mirrorWindowCenter = "Mirror Window"
    case screenCenter = "Screen Center"
    case floatingLauncher = "Floating"

    var id: String { rawValue }

    init(mode: RadialMenuPositionMode) {
        switch mode {
        case .mouseCursor: self = .mouseCursor
        case .mirrorWindowCenter: self = .mirrorWindowCenter
        case .screenCenter: self = .screenCenter
        case .floatingLauncher: self = .floatingLauncher
        case .customPoint: self = .mouseCursor
        }
    }

    var mode: RadialMenuPositionMode {
        switch self {
        case .mouseCursor: return .mouseCursor
        case .mirrorWindowCenter: return .mirrorWindowCenter
        case .screenCenter: return .screenCenter
        case .floatingLauncher: return .floatingLauncher
        }
    }
}

// MARK: - Form State

/// Observable editing state for `RadialMenuEditorView` (TailDroid Radial Studio).
@MainActor
final class RadialEditorFormState: ObservableObject {
    @Published var selectedMenuID: UUID?
    @Published var selectedSegmentID: UUID?
    @Published var submenuPath: [UUID] = []
    @Published var hoveredPreviewSegmentID: UUID?
    @Published var simulateConnectedPreview: Bool = true
    @Published var feedbackMessage: String?
    @Published var feedbackIsError: Bool = false
    @Published var isRenameSheetPresented: Bool = false
    @Published var renameDraft: String = ""

    let previewViewModel = RadialMenuViewModel()

    static let commonSymbols: [String] = [
        "house.fill", "chevron.backward", "square.stack.fill", "lock.fill",
        "sun.max.fill", "power", "rotate.right.fill", "arrow.clockwise",
        "phone.fill", "mic.fill", "speaker.wave.2.fill", "message.fill",
        "square.grid.2x2.fill", "gearshape.fill", "globe", "camera.fill",
        "playpause.fill", "forward.fill", "backward.fill", "camera.viewfinder",
        "record.circle", "wifi", "antenna.radiowaves.left.and.right", "network",
        "terminal.fill", "sparkles", "bolt.horizontal.fill", "wrench.and.screwdriver.fill",
    ]

    func syncSelection(with menus: [RadialMenuDefinition], activeMenuID: UUID) {
        if let selectedMenuID, menus.contains(where: { $0.id == selectedMenuID }) {
            return
        }
        self.selectedMenuID = menus.first(where: { $0.id == activeMenuID })?.id ?? menus.first?.id
        self.submenuPath = []
        self.selectedSegmentID = nil
    }

    func selectedMenu(in menus: [RadialMenuDefinition]) -> RadialMenuDefinition? {
        guard let selectedMenuID else { return menus.first }
        return menus.first(where: { $0.id == selectedMenuID }) ?? menus.first
    }

    func currentSegments(in menu: RadialMenuDefinition) -> [RadialSegment] {
        var segments = menu.segments
        for id in submenuPath {
            guard let parent = segments.first(where: { $0.id == id }),
                  let children = parent.submenu else {
                return segments
            }
            segments = children
        }
        return segments
    }

    func breadcrumbs(in menu: RadialMenuDefinition) -> [(id: UUID?, title: String)] {
        var crumbs: [(id: UUID?, title: String)] = [(nil, menu.name)]
        var segments = menu.segments
        for id in submenuPath {
            guard let parent = segments.first(where: { $0.id == id }) else { break }
            crumbs.append((id, parent.label))
            segments = parent.submenu ?? []
        }
        return crumbs
    }

    func refreshPreview(menu: RadialMenuDefinition?, liveContext: RadialContextSnapshot) {
        guard let menu else { return }
        let context: RadialContextSnapshot
        if simulateConnectedPreview {
            context = RadialContextSnapshot(
                isConnected: true,
                isMirroringActive: true,
                isCallActive: true,
                isRinging: false,
                isBubbleActive: true,
                activeDeviceID: liveContext.activeDeviceID,
                activeDeviceName: liveContext.activeDeviceName ?? "Preview Device"
            )
        } else {
            context = liveContext
        }

        let currentList = currentSegments(in: menu)
        var previewMenu = menu
        previewMenu.segments = currentList
        previewViewModel.open(menu: previewMenu, context: context)
        previewViewModel.hoveredSegmentID = hoveredPreviewSegmentID ?? selectedSegmentID
    }

    func showFeedback(_ message: String, isError: Bool = false) {
        feedbackMessage = message
        feedbackIsError = isError
    }

    // MARK: - JSON Import / Export

    func exportMenus(_ menus: [RadialMenuDefinition], using store: RadialMenuConfigurationStore) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "taildroid-radial-menus.json"
        panel.title = "Export Radial Menus"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try store.exportJSON(menus)
            try data.write(to: url, options: .atomic)
            showFeedback("Exported \(menus.count) menu(s) to \(url.lastPathComponent).")
        } catch {
            showFeedback("Export failed: \(error.localizedDescription)", isError: true)
        }
    }

    func importMenus(using store: RadialMenuConfigurationStore) -> [RadialMenuDefinition]? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Import Radial Menus"
        guard panel.runModal() == .OK, let url = panel.url else { return nil }

        do {
            let data = try Data(contentsOf: url)
            let imported = try store.importJSON(data)
            showFeedback("Imported \(imported.count) menu(s) from \(url.lastPathComponent).")
            return imported
        } catch {
            showFeedback("Import failed: \(error.localizedDescription)", isError: true)
            return nil
        }
    }
}

// MARK: - Editor View

struct RadialMenuEditorView: View {
    @ObservedObject var appState: AppState
    @StateObject private var formState = RadialEditorFormState()

    var body: some View {
        HSplitView {
            menuSidebar
                .frame(minWidth: 195, idealWidth: 215, maxWidth: 260)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let menu = selectedMenu {
                        menuSettingsSection(menu: menu)
                        Divider()
                        segmentsSection(menu: menu)
                    } else {
                        Text("Select or create a radial menu.")
                            .foregroundStyle(.secondary)
                            .padding(24)
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 340, idealWidth: 400)

            livePreviewPane
                .frame(minWidth: 285, idealWidth: 360)
        }
        .onAppear {
            formState.syncSelection(with: appState.radialMenus, activeMenuID: appState.activeRadialMenuID)
            syncPreview()
        }
        .onChange(of: appState.radialMenus) { _, _ in
            formState.syncSelection(with: appState.radialMenus, activeMenuID: appState.activeRadialMenuID)
            syncPreview()
        }
        .onChange(of: formState.selectedMenuID) { _, _ in
            formState.submenuPath = []
            formState.selectedSegmentID = nil
            syncPreview()
        }
        .onChange(of: formState.submenuPath) { _, _ in
            formState.selectedSegmentID = nil
            syncPreview()
        }
        .onChange(of: formState.selectedSegmentID) { _, _ in
            syncPreview()
        }
        .onChange(of: formState.simulateConnectedPreview) { _, _ in
            syncPreview()
        }
        .sheet(isPresented: $formState.isRenameSheetPresented) {
            renameSheet
        }
    }

    private var selectedMenu: RadialMenuDefinition? {
        formState.selectedMenu(in: appState.radialMenus)
    }

    private func syncPreview() {
        formState.refreshPreview(menu: selectedMenu, liveContext: appState.currentRadialContext())
    }

    // MARK: - Sidebar

    private var menuSidebar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Radial Menus")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    createMenu()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("Create new radial menu")
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            List(selection: $formState.selectedMenuID) {
                ForEach(appState.radialMenus) { menu in
                    HStack(spacing: 6) {
                        Image(systemName: menu.id == appState.activeRadialMenuID ? "star.fill" : "circle.hexagongrid")
                            .font(.system(size: 11))
                            .foregroundStyle(menu.id == appState.activeRadialMenuID ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(menu.name)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            Text("\(menu.segments.count) segments · \(menu.hotkeyLabel)")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .tag(menu.id)
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.sidebar)

            if let feedback = formState.feedbackMessage {
                Text(feedback)
                    .font(.system(size: 10.5))
                    .foregroundStyle(formState.feedbackIsError ? Color.red : Color.secondary)
                    .padding(.horizontal, 10)
                    .lineLimit(2)
            }

            Divider()

            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Button("Set Active") {
                        if let id = selectedMenu?.id {
                            appState.activeRadialMenuID = id
                            appState.saveRadialMenus()
                            formState.showFeedback("Set active radial menu.")
                        }
                    }
                    .disabled(selectedMenu == nil || selectedMenu?.id == appState.activeRadialMenuID)

                    Button("Rename") {
                        if let menu = selectedMenu {
                            formState.renameDraft = menu.name
                            formState.isRenameSheetPresented = true
                        }
                    }
                    .disabled(selectedMenu == nil)
                }
                .controlSize(.small)

                HStack(spacing: 6) {
                    Button("Duplicate") {
                        duplicateSelectedMenu()
                    }
                    .disabled(selectedMenu == nil)

                    Button("Delete", role: .destructive) {
                        deleteSelectedMenu()
                    }
                    .disabled(appState.radialMenus.count <= 1 || selectedMenu == nil)
                }
                .controlSize(.small)

                HStack(spacing: 6) {
                    Button("Import") {
                        if let imported = formState.importMenus(using: appState.radialMenuStore) {
                            var existingIDs = Set(appState.radialMenus.map(\.id))
                            for var menu in imported {
                                if existingIDs.contains(menu.id) {
                                    menu.id = UUID()
                                    menu.name += " (Imported)"
                                }
                                existingIDs.insert(menu.id)
                                appState.radialMenus.append(menu)
                                formState.selectedMenuID = menu.id
                            }
                            appState.saveRadialMenus()
                        }
                    }

                    Button("Export") {
                        formState.exportMenus(appState.radialMenus, using: appState.radialMenuStore)
                    }
                }
                .controlSize(.small)

                Button("Restore Defaults") {
                    let defaults = appState.radialMenuStore.restoreDefaults()
                    appState.radialMenus = defaults
                    appState.activeRadialMenuID = defaults.first?.id ?? RadialMenuDefinition.defaultMenuID
                    formState.selectedMenuID = appState.activeRadialMenuID
                    formState.submenuPath = []
                    formState.selectedSegmentID = nil
                    formState.showFeedback("Restored default TailDroid radial menu.")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }

    private var renameSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename Radial Menu")
                .font(.headline)
            TextField("Menu Name", text: $formState.renameDraft)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") {
                    formState.isRenameSheetPresented = false
                }
                Button("Save") {
                    let trimmed = formState.renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty, let id = selectedMenu?.id {
                        updateMenu(id: id) { $0.name = trimmed }
                    }
                    formState.isRenameSheetPresented = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 300)
    }

    // MARK: - Menu Settings

    private func menuSettingsSection(menu: RadialMenuDefinition) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Menu Settings")
                .font(.system(size: 13, weight: .semibold))

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Name")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("Name", text: menuBinding(menu.id, \.name))
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("Hotkey Label")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("⌘⇧R", text: menuBinding(menu.id, \.hotkeyLabel))
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("Position Mode")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { PositionModeOption(mode: menu.positionMode) },
                        set: { option in
                            updateMenu(id: menu.id) { $0.positionMode = option.mode }
                        }
                    )) {
                        ForEach(PositionModeOption.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .labelsHidden()
                }

                GridRow {
                    Text("Theme")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: menuBinding(menu.id, \.appearance.theme)) {
                        ForEach(RadialTheme.allCases) { theme in
                            Text(theme.displayName).tag(theme)
                        }
                    }
                    .labelsHidden()
                }

                GridRow {
                    Text("Device")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: menuBinding(menu.id, \.deviceID)) {
                        Text("All Devices").tag(UUID?.none)
                        ForEach(appState.devices) { device in
                            Text(device.name).tag(UUID?.some(device.id))
                        }
                    }
                    .labelsHidden()
                }

                GridRow {
                    Text("Outer Radius (\(Int(menu.appearance.outerRadius))pt)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: menuBinding(menu.id, \.appearance.outerRadius),
                        in: RadialMenuAppearance.outerRadiusRange,
                        step: 1
                    )
                }

                GridRow {
                    Text("Inner Radius (\(Int(menu.appearance.innerRadius))pt)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: menuBinding(menu.id, \.appearance.innerRadius),
                        in: RadialMenuAppearance.innerRadiusRange,
                        step: 1
                    )
                }

                GridRow {
                    Text("Opacity (\(Int(menu.appearance.opacity * 100))%)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: menuBinding(menu.id, \.appearance.opacity),
                        in: RadialMenuAppearance.opacityRange,
                        step: 0.02
                    )
                }

                GridRow {
                    Text("Anim Speed (\(String(format: "%.1fx", menu.appearance.animationSpeed)))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: menuBinding(menu.id, \.appearance.animationSpeed),
                        in: RadialMenuAppearance.animationSpeedRange,
                        step: 0.1
                    )
                }
            }
        }
    }

    // MARK: - Segments & Inspector

    private func segmentsSection(menu: RadialMenuDefinition) -> some View {
        let segments = formState.currentSegments(in: menu)
        let crumbs = formState.breadcrumbs(in: menu)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Segments")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    addSegment(to: menu.id)
                } label: {
                    Label("Add Segment", systemImage: "plus")
                }
                .controlSize(.small)
            }

            // Breadcrumb navigation
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(crumbs.enumerated()), id: \.offset) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            if index == 0 {
                                formState.submenuPath = []
                            } else {
                                formState.submenuPath = Array(formState.submenuPath.prefix(index))
                            }
                        } label: {
                            Text(crumb.title)
                                .font(.system(size: 11, weight: index == crumbs.count - 1 ? .semibold : .regular))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(index == crumbs.count - 1 ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Segment list
            VStack(spacing: 4) {
                if segments.isEmpty {
                    Text("No segments at this level. Click Add Segment to create one.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                        segmentRow(menuID: menu.id, index: index, total: segments.count, segment: segment)
                    }
                }
            }

            // Selected segment inspector
            if let selectedID = formState.selectedSegmentID,
               let segment = segments.first(where: { $0.id == selectedID }) {
                Divider()
                segmentInspector(menuID: menu.id, segment: segment)
            }
        }
    }

    private func segmentRow(menuID: UUID, index: Int, total: Int, segment: RadialSegment) -> some View {
        let isSelected = formState.selectedSegmentID == segment.id
        return HStack(spacing: 8) {
            Image(systemName: segment.sfSymbol)
                .font(.system(size: 12))
                .frame(width: 18)
                .foregroundStyle(segment.isEnabled ? Color.accentColor : .secondary)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(segment.label)
                        .font(.system(size: 12, weight: .medium))
                    if segment.hasSubmenu {
                        Text("Submenu (\(segment.submenu?.count ?? 0))")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                    }
                }
                Text("Ring \(segment.ringIndex) · \(segment.action.displayName)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Edit Submenu") {
                if segment.submenu == nil {
                    updateSegment(menuID: menuID, segmentID: segment.id) { $0.submenu = [] }
                }
                formState.submenuPath.append(segment.id)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                moveSegment(menuID: menuID, from: index, direction: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)

            Button {
                moveSegment(menuID: menuID, from: index, direction: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .buttonStyle(.borderless)
            .disabled(index >= total - 1)

            Button(role: .destructive) {
                removeSegment(menuID: menuID, segmentID: segment.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isSelected ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            formState.selectedSegmentID = segment.id
        }
    }

    private func segmentInspector(menuID: UUID, segment: RadialSegment) -> some View {
        let actionKind = RadialActionKind(action: segment.action)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Inspector: \(segment.label)")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("Edit Submenu") {
                    if segment.submenu == nil {
                        updateSegment(menuID: menuID, segmentID: segment.id) { $0.submenu = [] }
                    }
                    formState.submenuPath.append(segment.id)
                }
                .controlSize(.small)
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Label")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("Label", text: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.label))
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("SF Symbol")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Image(systemName: segment.sfSymbol)
                            .frame(width: 18)
                        TextField("sf.symbol.name", text: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.sfSymbol))
                            .textFieldStyle(.roundedBorder)
                    }
                }

                GridRow {
                    Text("Symbol Presets")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            ForEach(RadialEditorFormState.commonSymbols, id: \.self) { symbol in
                                Button {
                                    updateSegment(menuID: menuID, segmentID: segment.id) { $0.sfSymbol = symbol }
                                } label: {
                                    Image(systemName: symbol)
                                        .font(.system(size: 11))
                                        .frame(width: 22, height: 22)
                                        .background(
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(segment.sfSymbol == symbol ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                GridRow {
                    Text("Weight (\(String(format: "%.2f", segment.weight)))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Slider(
                        value: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.weight),
                        in: 0.5...2.5,
                        step: 0.05
                    )
                }

                GridRow {
                    Text("Ring")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.ringIndex)) {
                        Text("Inner (0)").tag(0)
                        Text("Outer (1)").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                GridRow {
                    Text("Context")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.requiredContext)) {
                        ForEach(RadialContextRequirement.allCases) { req in
                            Text(req.displayName).tag(req)
                        }
                    }
                    .labelsHidden()
                }

                GridRow {
                    Text("Options")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Toggle("Enabled", isOn: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.isEnabled))
                        Toggle("Separator", isOn: segmentBinding(menuID: menuID, segmentID: segment.id, keyPath: \.isSeparator))
                    }
                    .toggleStyle(.checkbox)
                }

                GridRow {
                    Text("Action")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Picker("", selection: Binding(
                        get: { actionKind },
                        set: { newKind in
                            updateSegment(menuID: menuID, segmentID: segment.id) { seg in
                                seg.action = newKind.makeAction(
                                    packageName: extractPackageName(seg.action),
                                    phoneNumber: extractPhoneNumber(seg.action),
                                    adbCommand: extractADBCommand(seg.action),
                                    shellScript: extractShellScript(seg.action),
                                    macAppTarget: extractMacAppTarget(seg.action),
                                    requiresConfirmation: extractRequiresConfirmation(seg.action),
                                    macroID: extractMacroID(seg.action) ?? appState.macros.first?.id
                                )
                            }
                        }
                    )) {
                        ForEach(RadialActionKind.allCases) { kind in
                            Text(kind.displayName).tag(kind)
                        }
                    }
                    .labelsHidden()
                }

                actionParameterRows(menuID: menuID, segment: segment, kind: actionKind)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.03))
        )
    }

    @ViewBuilder
    private func actionParameterRows(menuID: UUID, segment: RadialSegment, kind: RadialActionKind) -> some View {
        switch kind {
        case .launchApp, .launchBubble:
            GridRow {
                Text("Package Name")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("com.example.app", text: Binding(
                    get: { extractPackageName(segment.action) },
                    set: { value in
                        updateSegment(menuID: menuID, segmentID: segment.id) { seg in
                            seg.action = kind == .launchApp ? .launchApp(packageName: value) : .launchBubble(packageName: value)
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }

        case .makeCall:
            GridRow {
                Text("Phone Number")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("+15551234567", text: Binding(
                    get: { extractPhoneNumber(segment.action) },
                    set: { value in
                        updateSegment(menuID: menuID, segmentID: segment.id) { $0.action = .makeCall(number: value) }
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }

        case .customADBCommand:
            GridRow {
                Text("ADB Command")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("shell input keyevent 26", text: Binding(
                    get: { extractADBCommand(segment.action) },
                    set: { value in
                        let confirm = extractRequiresConfirmation(segment.action)
                        updateSegment(menuID: menuID, segmentID: segment.id) {
                            $0.action = .customADBCommand(command: value, requiresConfirmation: confirm)
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("")
                Toggle("Requires Confirmation", isOn: Binding(
                    get: { extractRequiresConfirmation(segment.action) },
                    set: { confirm in
                        let cmd = extractADBCommand(segment.action)
                        updateSegment(menuID: menuID, segmentID: segment.id) {
                            $0.action = .customADBCommand(command: cmd, requiresConfirmation: confirm)
                        }
                    }
                ))
                .toggleStyle(.checkbox)
            }

        case .shellScript:
            GridRow {
                Text("Shell Script")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("echo 'Hello'", text: Binding(
                    get: { extractShellScript(segment.action) },
                    set: { value in
                        let confirm = extractRequiresConfirmation(segment.action)
                        updateSegment(menuID: menuID, segmentID: segment.id) {
                            $0.action = .shellScript(script: value, requiresConfirmation: confirm)
                        }
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }
            GridRow {
                Text("")
                Toggle("Requires Confirmation", isOn: Binding(
                    get: { extractRequiresConfirmation(segment.action) },
                    set: { confirm in
                        let script = extractShellScript(segment.action)
                        updateSegment(menuID: menuID, segmentID: segment.id) {
                            $0.action = .shellScript(script: script, requiresConfirmation: confirm)
                        }
                    }
                ))
                .toggleStyle(.checkbox)
            }

        case .openMacApp:
            GridRow {
                Text("Mac App")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("Terminal", text: Binding(
                    get: { extractMacAppTarget(segment.action) },
                    set: { value in
                        updateSegment(menuID: menuID, segmentID: segment.id) { $0.action = .openMacApp(target: value) }
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }

        case .runMacro:
            GridRow {
                Text("Macro")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                if appState.macros.isEmpty {
                    Text("No macros configured")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Picker("", selection: Binding(
                        get: { extractMacroID(segment.action) ?? appState.macros[0].id },
                        set: { value in
                            updateSegment(menuID: menuID, segmentID: segment.id) { $0.action = .runMacro(macroID: value) }
                        }
                    )) {
                        ForEach(appState.macros) { macro in
                            Text(macro.name).tag(macro.id)
                        }
                    }
                    .labelsHidden()
                }
            }

        default:
            EmptyView()
        }
    }

    // MARK: - Live Preview Pane

    private var livePreviewPane: some View {
        VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live Interactive Preview")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Click wedges to inspect submenus or test actions.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Simulate Connected", isOn: $formState.simulateConnectedPreview)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.black.opacity(0.72), Color(red: 0.08, green: 0.11, blue: 0.15)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )

                RadialMenuView(
                    viewModel: formState.previewViewModel,
                    onSelectSegment: { segment in
                        formState.selectedSegmentID = segment.id
                    },
                    onDismiss: {
                        if !formState.submenuPath.isEmpty {
                            formState.submenuPath.removeLast()
                        }
                    }
                )
                .scaleEffect(previewScale)
            }
            .padding(.horizontal, 14)

            HStack {
                Button("Test Floating Launcher") {
                    if let menu = selectedMenu {
                        appState.activeRadialMenuID = menu.id
                        appState.openRadialMenu()
                    }
                }
                .controlSize(.small)

                Spacer()

                if !formState.submenuPath.isEmpty {
                    Button("Back to Parent") {
                        formState.submenuPath.removeLast()
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private var previewScale: CGFloat {
        guard let menu = selectedMenu else { return 1.0 }
        let diameter = (menu.appearance.outerRadius + 22) * 2
        if diameter > 340 {
            return 340 / diameter
        }
        return 1.0
    }

    // MARK: - Mutations & Bindings

    private func createMenu() {
        let newMenu = RadialMenuDefinition(
            name: "Custom Menu \(appState.radialMenus.count + 1)",
            hotkeyLabel: "⌘⇧R",
            positionMode: .mouseCursor,
            appearance: RadialMenuAppearance(),
            segments: [
                RadialSegment(label: "Home", sfSymbol: "house.fill", action: .home, requiredContext: .connected),
                RadialSegment(label: "Back", sfSymbol: "chevron.backward", action: .back, requiredContext: .connected),
                RadialSegment(label: "Screenshot", sfSymbol: "camera.viewfinder", action: .screenshot, requiredContext: .connected),
                RadialSegment(label: "Refresh", sfSymbol: "arrow.clockwise", action: .refreshConnection, requiredContext: .always),
            ]
        )
        appState.radialMenus.append(newMenu)
        formState.selectedMenuID = newMenu.id
        appState.saveRadialMenus()
        formState.showFeedback("Created \(newMenu.name).")
    }

    private func duplicateSelectedMenu() {
        guard var copy = selectedMenu else { return }
        copy.id = UUID()
        copy.name += " Copy"
        appState.radialMenus.append(copy)
        formState.selectedMenuID = copy.id
        appState.saveRadialMenus()
        formState.showFeedback("Duplicated menu.")
    }

    private func deleteSelectedMenu() {
        guard appState.radialMenus.count > 1, let id = selectedMenu?.id else { return }
        appState.radialMenus.removeAll { $0.id == id }
        if appState.activeRadialMenuID == id, let first = appState.radialMenus.first {
            appState.activeRadialMenuID = first.id
        }
        formState.selectedMenuID = appState.radialMenus.first?.id
        appState.saveRadialMenus()
        formState.showFeedback("Deleted menu.")
    }

    private func menuBinding<T>(_ menuID: UUID, _ keyPath: WritableKeyPath<RadialMenuDefinition, T>) -> Binding<T> {
        Binding(
            get: {
                appState.radialMenus.first(where: { $0.id == menuID })?[keyPath: keyPath]
                    ?? RadialMenuDefinition.defaultTailDroidMenu()[keyPath: keyPath]
            },
            set: { newValue in
                updateMenu(id: menuID) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    private func updateMenu(id: UUID, transform: (inout RadialMenuDefinition) -> Void) {
        guard let index = appState.radialMenus.firstIndex(where: { $0.id == id }) else { return }
        transform(&appState.radialMenus[index])
        appState.saveRadialMenus()
        syncPreview()
    }

    private func mutateSegmentsAtCurrentPath(in segments: inout [RadialSegment], path: ArraySlice<UUID>, transform: (inout [RadialSegment]) -> Void) {
        guard let nextID = path.first else {
            transform(&segments)
            return
        }
        guard let index = segments.firstIndex(where: { $0.id == nextID }) else { return }
        var children = segments[index].submenu ?? []
        mutateSegmentsAtCurrentPath(in: &children, path: path.dropFirst(), transform: transform)
        segments[index].submenu = children
    }

    private func addSegment(to menuID: UUID) {
        let newSegment = RadialSegment(
            label: "New Action",
            sfSymbol: "sparkles",
            action: .refreshConnection,
            ringIndex: 0,
            requiredContext: .always
        )
        updateMenu(id: menuID) { menu in
            mutateSegmentsAtCurrentPath(in: &menu.segments, path: formState.submenuPath[...]) { list in
                list.append(newSegment)
            }
        }
        formState.selectedSegmentID = newSegment.id
    }

    private func removeSegment(menuID: UUID, segmentID: UUID) {
        updateMenu(id: menuID) { menu in
            mutateSegmentsAtCurrentPath(in: &menu.segments, path: formState.submenuPath[...]) { list in
                list.removeAll { $0.id == segmentID }
            }
        }
        if formState.selectedSegmentID == segmentID {
            formState.selectedSegmentID = nil
        }
    }

    private func moveSegment(menuID: UUID, from index: Int, direction: Int) {
        let destination = index + direction
        updateMenu(id: menuID) { menu in
            mutateSegmentsAtCurrentPath(in: &menu.segments, path: formState.submenuPath[...]) { list in
                guard list.indices.contains(index), list.indices.contains(destination) else { return }
                let item = list.remove(at: index)
                list.insert(item, at: destination)
            }
        }
    }

    private func updateSegment(menuID: UUID, segmentID: UUID, transform: (inout RadialSegment) -> Void) {
        updateMenu(id: menuID) { menu in
            mutateSegmentsAtCurrentPath(in: &menu.segments, path: formState.submenuPath[...]) { list in
                guard let idx = list.firstIndex(where: { $0.id == segmentID }) else { return }
                transform(&list[idx])
            }
        }
    }

    private func segmentBinding<T>(menuID: UUID, segmentID: UUID, keyPath: WritableKeyPath<RadialSegment, T>) -> Binding<T> {
        Binding(
            get: {
                if let menu = appState.radialMenus.first(where: { $0.id == menuID }),
                   let segment = formState.currentSegments(in: menu).first(where: { $0.id == segmentID }) {
                    return segment[keyPath: keyPath]
                }
                return RadialSegment(label: "", sfSymbol: "circle")[keyPath: keyPath]
            },
            set: { newValue in
                updateSegment(menuID: menuID, segmentID: segmentID) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    // MARK: - Action Parameter Extractors

    private func extractPackageName(_ action: RadialActionType) -> String {
        switch action {
        case .launchApp(let pkg), .launchBubble(let pkg): return pkg
        default: return ""
        }
    }

    private func extractPhoneNumber(_ action: RadialActionType) -> String {
        if case .makeCall(let num) = action { return num }
        return ""
    }

    private func extractADBCommand(_ action: RadialActionType) -> String {
        if case .customADBCommand(let cmd, _) = action { return cmd }
        return ""
    }

    private func extractShellScript(_ action: RadialActionType) -> String {
        if case .shellScript(let script, _) = action { return script }
        return ""
    }

    private func extractMacAppTarget(_ action: RadialActionType) -> String {
        if case .openMacApp(let target) = action { return target }
        return ""
    }

    private func extractRequiresConfirmation(_ action: RadialActionType) -> Bool {
        switch action {
        case .customADBCommand(_, let confirm), .shellScript(_, let confirm): return confirm
        default: return false
        }
    }

    private func extractMacroID(_ action: RadialActionType) -> UUID? {
        if case .runMacro(let id) = action { return id }
        return nil
    }
}
