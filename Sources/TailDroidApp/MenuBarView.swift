import AppKit
import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

@MainActor
private final class MenuBarViewState: ObservableObject {
    @Published var selectedTab: MenuBarView.DetailTab = .stream
    @Published var isRevokeConfirmationPresented = false
    @Published var isDropTargeted = false
    @Published var oneTimeUnlockPIN: String = ""
    @Published var showPINUnlockField = false
    @Published var showNotificationsPopover = false
}

struct MenuBarView: View {
    private static let brandTeal = Color(red: 45 / 255, green: 212 / 255, blue: 191 / 255)
    private static let brandObsidian = Color(red: 11 / 255, green: 13 / 255, blue: 17 / 255)

    @ObservedObject var appState: AppState
    @Environment(\.openWindow) private var openWindow

    @StateObject private var viewState = MenuBarViewState()

    fileprivate enum DetailTab: String, CaseIterable, Identifiable {
        case stream = "Stream"
        case audio = "Audio"
        case tools = "Tools"
        case diagnostics = "Status"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .stream: return "sparkles.tv"
            case .audio: return "headphones"
            case .tools: return "wrench.and.screwdriver"
            case .diagnostics: return "waveform.path.ecg"
            }
        }

        var helpText: String {
            switch self {
            case .stream: return "Video resolution, bitrate, FPS, and display options."
            case .audio: return "Audio forwarding, volume, and microphone routing."
            case .tools: return "Continuity Hub, file transfer, clipboard, and ADB tools."
            case .diagnostics: return "Connection health, Tailscale latency, and battery status."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

            if viewState.showNotificationsPopover {
                notificationsFeedCard
            }

            if appState.devices.isEmpty {
                emptyStateCard
            } else {
                if appState.devices.count > 1 {
                    deviceSwitcher
                }
                if let device = appState.selectedDevice {
                    if case let .ringing(caller) = appState.incomingCallState {
                        incomingCallBanner(caller: caller, deviceID: device.id)
                    }
                    if appState.lockedScreenDeviceID == device.id {
                        phoneLockedBanner(deviceID: device.id)
                    }
                    heroDeviceCard(device)
                    activeBubblesStrip(for: device)
                    tabSelector
                    ScrollView(.vertical, showsIndicators: true) {
                        tabContent(for: device)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                    .id(viewState.selectedTab)
                    .frame(height: 320)
                }
            }

            if let errorMessage = appState.errorMessage {
                feedbackToast(text: errorMessage, isError: true)
            } else if let statusMessage = appState.statusMessage {
                feedbackToast(text: statusMessage, isError: false)
            }

            if let progress = appState.fileTransferProgress {
                fileTransferProgressCard(progress: progress)
            }

            footerBar
        }
        .padding(14)
        .frame(width: 392)
        .overlay {
            if viewState.isDropTargeted, appState.selectedDevice != nil, appState.selectedState.isConnected {
                dropOverlay
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $viewState.isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onChange(of: appState.continuityTriggerNonce) { _, _ in
            openWindow(id: "continuity-window")
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private var dropOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to send to Phone (/sdcard/Download/)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
        }
        .padding(8)
        .allowsHitTesting(false)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let device = appState.selectedDevice,
              appState.selectedState.isConnected,
              !providers.isEmpty else {
            return false
        }
        let deviceID = device.id
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    await appState.handleDroppedURLs([url], for: deviceID)
                }
            }
        }
        return true
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .fill(Self.brandObsidian)
                    .frame(width: 31, height: 31)
                TailDroidMorphLogoView(size: 28, cornerRadius: 8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                    .stroke(Self.brandTeal.opacity(0.45), lineWidth: 1)
            )
            .shadow(color: Self.brandTeal.opacity(0.16), radius: 4, y: 1)

            VStack(alignment: .leading, spacing: 1) {
                Text("TailDroid")
                    .font(.system(size: 14, weight: .semibold))
                HStack(spacing: 4) {
                    Circle()
                        .fill(Self.brandTeal)
                        .frame(width: 5, height: 5)
                    Text("CONTINUITY HUB")
                        .font(.system(size: 8.5, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(Self.brandTeal.opacity(0.9))
                }
            }

            Spacer()

            tailscalePill

            notificationsBellButton

            Button {
                appState.openSetupWizard()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Self.brandTeal)
                    Text("Pair")
                        .font(.system(size: 11, weight: .semibold))
                    FeatureInfoBadge(
                        text: "Pair a new Android device via USB for wireless Tailscale control.",
                        size: 9
                    )
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Self.brandTeal.opacity(0.11))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Self.brandTeal.opacity(0.32), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .help("Pair a new Android device via USB for wireless Tailscale control.")
        }
    }

    private var notificationsBellButton: some View {
        let count = appState.notificationMirrorService.recentNotifications.count
        let isActive = viewState.showNotificationsPopover
        return Button {
            viewState.showNotificationsPopover.toggle()
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: (isActive || count > 0) ? "bell.fill" : "bell")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(isActive ? Self.brandTeal : Color.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isActive ? Self.brandTeal.opacity(0.14) : Color.primary.opacity(0.08))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(isActive ? Self.brandTeal.opacity(0.4) : Color.primary.opacity(0.1), lineWidth: 0.5)
                    )

                if count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule(style: .continuous).fill(Color.red))
                        .offset(x: 4, y: -4)
                }
            }
        }
        .buttonStyle(.plain)
        .help("View recent mirrored Android notifications.")
    }

    private var notificationsFeedCard: some View {
        let notifications = appState.notificationMirrorService.recentNotifications
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Notifications")
                    .font(.system(size: 12, weight: .semibold))
                if !notifications.isEmpty {
                    Text("\(notifications.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.08)))
                }
                Spacer()
                if !notifications.isEmpty {
                    Button("Clear") {
                        appState.notificationMirrorService.clearRecentNotifications()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                }
                Button {
                    viewState.showNotificationsPopover = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if notifications.isEmpty {
                Text("No recent mirrored notifications.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(notifications) { item in
                            notificationFeedRow(item)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
            }
        }
        .padding(10)
        .modernCard()
    }

    private func notificationFeedRow(_ item: MirroredNotificationItem) -> some View {
        let appLabel = item.appName.isEmpty ? item.packageName : item.appName
        let copyText = [item.title, item.body]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(appLabel)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                    )

                if !item.deviceName.isEmpty {
                    Text(item.deviceName)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if let postTime = item.postTime {
                    Text(postTime, style: .relative)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if !item.title.isEmpty {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !item.body.isEmpty {
                Text(item.body)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(copyText, forType: .string)
                    appState.statusMessage = "Copied notification."
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(copyText.isEmpty)

                Button {
                    Task {
                        await appState.openScreen(deviceID: item.deviceID)
                    }
                } label: {
                    Label("Open Screen", systemImage: "iphone")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Spacer()
            }
            .padding(.top, 2)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }

    private var tailscalePill: some View {
        let running = appState.connectionManager.isTailscaleRunning
        let color: Color = running ? .green : .orange
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(running ? "Tailscale" : "Tailscale Off")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(running ? Color.primary : Color.orange)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.12))
        )
    }

    // MARK: - Empty State

    private var emptyStateCard: some View {
        VStack(spacing: 10) {
            TailDroidMorphLogoView(size: 56, cornerRadius: 14, interactivePause: true)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Self.brandTeal.opacity(0.38), lineWidth: 1)
                )
                .shadow(color: Self.brandTeal.opacity(0.14), radius: 6, y: 2)
            Text("No Paired Android Devices")
                .font(.system(size: 13, weight: .semibold))
            Text("Plug in your Android device once via USB to enable persistent wireless control over Tailscale.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Button {
                appState.openSetupWizard()
            } label: {
                Text("Pair Your First Device")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .modernCard()
    }

    // MARK: - Multi-Device Switcher

    private var deviceSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(appState.devices) { device in
                let isSelected = device.id == appState.selectedDevice?.id
                Button {
                    appState.selectedDeviceID = device.id
                } label: {
                    HStack(spacing: 5) {
                        if isSelected {
                            Circle()
                                .fill(Self.brandTeal)
                                .frame(width: 5, height: 5)
                        }
                        Image(systemName: "iphone")
                            .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? Self.brandTeal : .secondary)
                        Text(device.name)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? Self.brandTeal.opacity(0.15) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(isSelected ? Self.brandTeal.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1 : 0.5)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private func activeBubblesStrip(for device: PairedDevice) -> some View {
        let runningBubbles = appState.appBubbleManager.sessions.filter {
            $0.deviceID == device.id && $0.state == .running
        }

        if !runningBubbles.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("Active Bubbles")
                            .font(.system(size: 11, weight: .semibold))
                        FeatureInfoBadge(
                            text: "Currently running floating app bubble windows for this device.",
                            size: 9
                        )
                    }

                    Spacer()

                    HStack(spacing: 3) {
                        Button {
                            appState.showBubbleLauncher()
                        } label: {
                            Text("⌘⇧B")
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Open Quick App Bubble Launcher (⌘⇧B)")
                        FeatureInfoBadge(
                            text: "Opens the floating Quick App Bubble Launcher (⌘⇧B).",
                            size: 8.5
                        )
                    }

                    HStack(spacing: 3) {
                        Button("Close All") {
                            appState.appBubbleManager.closeAllBubbles(for: device.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("Close all running app bubbles for \(device.name)")
                        FeatureInfoBadge(
                            text: "Terminates all active app bubble sessions for this device.",
                            size: 8.5
                        )
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(runningBubbles) { session in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                                Text(session.displayName)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                                Button {
                                    appState.appBubbleManager.closeBubble(sessionID: session.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Close \(session.displayName) bubble")
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color.primary.opacity(0.06))
                            )
                        }
                    }
                }
            }
            .padding(9)
            .modernCard()
        }
    }

    // MARK: - Hero Device Card

    private func heroDeviceCard(_ device: PairedDevice) -> some View {
        let state = appState.selectedState
        let diag = appState.selectedDiagnostic
        let scrcpyRunning = diag?.scrcpyRunning ?? false

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(statusColor(for: state).opacity(0.14))
                        .frame(width: 36, height: 36)
                    Image(systemName: "iphone.gen3")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(statusColor(for: state))
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(device.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        connectionPill(
                            for: state,
                            rttMs: diag?.tailscaleLatencyMs,
                            tailscalePath: diag?.tailscalePath
                        )
                        if let battery = diag?.battery {
                            batteryPill(battery)
                        }
                    }

                    Text(deviceSubtitle(device: device, state: state))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                VStack(alignment: .trailing, spacing: 2) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { device.autoConnect },
                            set: { _ in
                                Task { await appState.toggleAutoConnect(deviceID: device.id) }
                            }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    HStack(spacing: 3) {
                        Text("Auto")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        FeatureInfoBadge(
                            text: "Automatically reconnect to this device when TailDroid launches or detects it.",
                            size: 9
                        )
                    }
                }
                .help("Automatically reconnect to this device when TailDroid launches or detects it.")
            }

            HStack(spacing: 8) {
                if state.isConnected {
                    Button {
                        Task { await appState.openScreen(deviceID: device.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: scrcpyRunning ? "play.display" : "macwindow")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(scrcpyRunning ? "Screen Active" : "Open Phone Screen")
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.9)
                            FeatureInfoBadge(
                                text: scrcpyRunning
                                    ? "Phone screen mirror is active; click to focus or relaunch."
                                    : "Mirror and control your phone screen over scrcpy.",
                                size: 9
                            )
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(scrcpyRunning ? Color.green.opacity(0.22) : Color.accentColor)
                        )
                        .foregroundStyle(scrcpyRunning ? Color.green : Color.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(appState.isPerformingAction)
                    .help(
                        scrcpyRunning
                            ? "Phone screen mirror is active; click to focus or relaunch."
                            : "Mirror and control your phone screen over scrcpy."
                    )

                    Button {
                        appState.showDialer()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 11))
                            Text("Dial")
                                .font(.system(size: 12, weight: .medium))
                            FeatureInfoBadge(
                                text: "Open Phone Dialer (⌘⇧C) to place calls from your Mac.",
                                size: 9
                            )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.green.opacity(0.16))
                        )
                        .foregroundStyle(.green)
                    }
                    .buttonStyle(.plain)
                    .help("Open Phone Dialer (⌘⇧C) to place calls from your Mac.")

                    Button {
                        Task { await appState.disconnect(deviceID: device.id) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.slash.fill")
                                .font(.system(size: 11))
                            Text("Disconnect")
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                            FeatureInfoBadge(
                                text: "Close the active ADB and scrcpy session for this device.",
                                size: 9
                            )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                    .help("Close the active ADB and scrcpy session for this device.")
                } else {
                    Button {
                        Task { await appState.connect(deviceID: device.id, launchScrcpy: false) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11.5))
                            Text("Connect")
                                .font(.system(size: 12, weight: .semibold))
                            FeatureInfoBadge(
                                text: "Establish an ADB connection over USB, Wi-Fi, or Tailscale.",
                                size: 9
                            )
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.accentColor)
                        )
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .help("Establish an ADB connection over USB, Wi-Fi, or Tailscale.")
                }
            }

            let highLatencyTailscale = diag?.mode == .tailscale && (diag?.tailscaleLatencyMs ?? 0) >= 60
            if (diag?.tailscalePath?.isRelayed == true || highLatencyTailscale) && device.preferences.videoBitRateMbps > 3 {
                Button {
                    var updated = device.preferences
                    updated.apply(profile: .tailscaleSaver)
                    Task { await appState.updatePreferences(updated, for: device.id) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(
                            diag?.tailscalePath?.isRelayed == true
                                ? "Relayed via DERP — Use Tailscale Smooth (3M · H.264)"
                                : "High Latency (\(Int(diag?.tailscaleLatencyMs ?? 0))ms) — Use Tailscale Smooth (3M · H.264)"
                        )
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.orange.opacity(0.35), lineWidth: 0.5)
                    )
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }

            if requiresRecovery(state) {
                Button {
                    appState.prepareRecoveryGuide(for: device.id)
                    openWindow(id: "recovery-guide")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "wrench.and.screwdriver.fill")
                        Text("View Recovery Instructions")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.18))
                    )
                    .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .modernCard()
    }

    // MARK: - Segmented Tab Bar

    private var tabSelector: some View {
        HStack(spacing: 4) {
            ForEach(DetailTab.allCases) { tab in
                let active = viewState.selectedTab == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewState.selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(active ? Self.brandTeal : .secondary)
                        Text(tab.rawValue)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                        FeatureInfoBadge(text: tab.helpText, size: 9)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(active ? Self.brandTeal.opacity(0.13) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(active ? Self.brandTeal.opacity(0.32) : Color.clear, lineWidth: 0.6)
                    )
                    .contentShape(Rectangle())
                    .foregroundStyle(active ? .primary : .secondary)
                }
                .buttonStyle(.plain)
                .help(tab.helpText)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func tabContent(for device: PairedDevice) -> some View {
        let state = appState.selectedState
        switch viewState.selectedTab {
        case .stream:
            DeviceControlsView(
                appState: appState,
                device: device,
                isConnected: state.isConnected,
                mode: .stream
            )
        case .audio:
            DeviceControlsView(
                appState: appState,
                device: device,
                isConnected: state.isConnected,
                mode: .audio
            )
        case .tools:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        appState.toggleRadialMenu()
                    } label: {
                        HStack(spacing: 4) {
                            Label("Radial Menu", systemImage: "circle.hexagongrid.fill")
                                .font(.system(size: 11, weight: .medium))
                            FeatureInfoBadge(
                                text: "Opens the customizable Opie-inspired Radial Command Launcher (⌘⇧R).",
                                size: 9
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open Radial Command Launcher (⌘⇧R)")

                    Button {
                        openWindow(id: "radial-editor-window")
                        NSApp.activate(ignoringOtherApps: true)
                    } label: {
                        Label("Customize", systemImage: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open TailDroid Radial Studio to customize radial menus and segments.")

                    Spacer()
                    Button {
                        openWindow(id: "tools-window")
                        NSApp.activate(ignoringOtherApps: true)
                    } label: {
                        HStack(spacing: 4) {
                            Label("Pop Out Tools", systemImage: "arrow.up.forward.app")
                                .font(.system(size: 11, weight: .medium))
                            FeatureInfoBadge(
                                text: "Open Tools in a separate floating window.",
                                size: 9
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Open Tools in a separate floating window.")
                }

                continuityHubCard

                DeviceControlsView(
                    appState: appState,
                    device: device,
                    isConnected: state.isConnected,
                    mode: .tools
                )
            }
        case .diagnostics:
            DiagnosticsView(
                appState: appState,
                device: device,
                state: state,
                diagnostic: appState.selectedDiagnostic
            )
        }
    }

    private var continuityHubCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Continuity Hub", systemImage: "rectangle.3.group")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    openWindow(id: "continuity-window")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        FeatureInfoBadge(
                            text: "Open Continuity Hub in a dedicated window.",
                            size: 9
                        )
                    }
                }
                .buttonStyle(.plain)
                .help("Open Continuity Hub in a dedicated window.")
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 98), spacing: 6)
                ],
                alignment: .leading,
                spacing: 6
            ) {
                continuityQuickPill(
                    title: "App Bubbles",
                    icon: "macwindow.on.rectangle",
                    helpText: "Launch individual Android apps in floating Mac windows."
                ) {
                    appState.continuitySelectedTab = "bubbles"
                }
                continuityQuickPill(
                    title: "Macros ⌘⇧M",
                    icon: "bolt.horizontal.fill",
                    helpText: "Run or trigger saved ADB automation macros (⌘⇧M)."
                ) {
                    appState.continuitySelectedTab = "macros"
                }
                continuityQuickPill(
                    title: "Handoff ⌘⇧L",
                    icon: "arrow.left.arrow.right",
                    helpText: "Send links, text, or clipboard items between Mac and phone (⌘⇧L)."
                ) {
                    appState.continuitySelectedTab = "handoff"
                }
                continuityQuickPill(
                    title: "Hotspot",
                    icon: "personalhotspot",
                    helpText: "Toggle or manage your phone's portable Wi-Fi hotspot."
                ) {
                    appState.continuitySelectedTab = "hotspot"
                }
                continuityQuickPill(
                    title: "Webcam",
                    icon: "web.camera",
                    helpText: "Use your Android phone's camera as a Mac webcam."
                ) {
                    appState.continuitySelectedTab = "webcam"
                }
            }
        }
        .padding(10)
        .modernCard()
    }

    private func continuityQuickPill(
        title: String,
        icon: String,
        helpText: String,
        selectTab: @escaping () -> Void
    ) -> some View {
        Button {
            selectTab()
            openWindow(id: "continuity-window")
            NSApp.activate(ignoringOtherApps: true)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 2)
                FeatureInfoBadge(text: helpText, size: 9)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.primary.opacity(0.09), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .help(helpText)
    }

    // MARK: - Helpers

    private func deviceSubtitle(device: PairedDevice, state: DeviceConnectionState) -> String {
        if case let .connected(_, target) = state {
            if device.model != device.name && !device.model.isEmpty {
                return "\(device.model) · \(target)"
            }
            return target
        }
        if device.model != device.name && !device.model.isEmpty {
            return device.model
        }
        return device.tailscaleIP ?? device.serial
    }

    private func statusColor(for state: DeviceConnectionState) -> Color {
        switch state {
        case let .connected(mode, _):
            switch mode {
            case .usb: return .blue
            case .localWiFi: return .teal
            case .tailscale: return .green
            case .disconnected: return .secondary
            }
        case .disconnected:
            return .secondary
        case .discovering, .connecting:
            return .blue
        case .reconnecting, .rebootDetected:
            return .orange
        case .debuggingDisabled, .error:
            return .red
        }
    }

    private func connectionPill(
        for state: DeviceConnectionState,
        rttMs: Double?,
        tailscalePath: TailscalePathType?
    ) -> some View {
        let isRelayed = tailscalePath?.isRelayed == true
        let color: Color = {
            if case let .connected(mode, _) = state, mode == .tailscale, isRelayed {
                return .orange
            }
            return statusColor(for: state)
        }()
        let label: String = {
            switch state {
            case let .connected(mode, _):
                if mode == .tailscale {
                    let pathLabel: String
                    switch tailscalePath {
                    case .direct:
                        pathLabel = "Direct"
                    case let .derpRelay(region):
                        pathLabel = "Relay (\(region))"
                    case .unknown, .none:
                        pathLabel = mode.displayName
                    }
                    if let rttMs {
                        return String(format: "%@ · %.0f ms", pathLabel, rttMs)
                    }
                    return pathLabel
                }
                return mode.displayName
            case .disconnected: return "Offline"
            case .discovering: return "Discovering"
            case .connecting: return "Connecting"
            case let .reconnecting(attempt, _): return "Retry #\(attempt)"
            case .rebootDetected: return "Rebooted"
            case .debuggingDisabled: return "ADB Disabled"
            case .error: return "Error"
            }
        }()

        return Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    private func batteryPill(_ battery: DeviceBatteryInfo) -> some View {
        let tint: Color = battery.isOverheating ? .red : (battery.isCharging ? .green : .secondary)
        return HStack(spacing: 3) {
            if battery.isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8.5, weight: .bold))
            }
            Text("\(battery.level)%")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
            if let temp = battery.temperatureC {
                Text(String(format: "%.0f°C", temp))
                    .font(.system(size: 9.5, weight: battery.isOverheating ? .bold : .medium).monospacedDigit())
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.13)))
    }

    private func requiresRecovery(_ state: DeviceConnectionState) -> Bool {
        switch state {
        case .rebootDetected, .debuggingDisabled:
            return true
        default:
            return false
        }
    }

    private func incomingCallBanner(caller: String?, deviceID: UUID) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "phone.arrow.down.left.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text("Incoming Call")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.green)
                Text(caller ?? "Unknown")
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            Spacer()
            Button("Answer") {
                Task { await appState.answerIncomingCall(for: deviceID, useMacAudio: true) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.mini)
            Button("Reject") {
                Task { await appState.rejectIncomingCall(for: deviceID) }
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green.opacity(0.14)))
    }

    private func phoneLockedBanner(deviceID: UUID) -> some View {
        let submitPIN = {
            let pin = viewState.oneTimeUnlockPIN
            viewState.oneTimeUnlockPIN = ""
            guard !pin.isEmpty else { return }
            Task { await appState.submitOneTimeUnlockPIN(deviceID: deviceID, pin: pin) }
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Phone Locked — Waiting for Unlock")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                FeatureInfoBadge(
                    text: "Android blocks pattern/PIN capture (FLAG_SECURE). Unlock on your phone with fingerprint, face, or pattern — Screen Off engages automatically.",
                    size: 9
                )
                Spacer(minLength: 0)
                Button {
                    appState.lockedScreenDeviceID = nil
                    appState.isWaitingForUnlockToDarken = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss lock notice")
            }

            Text("Unlock on your phone (Fingerprint / Pattern / Face) — Screen Off will engage automatically.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            DisclosureGroup("Have a numeric PIN? Unlock from Mac", isExpanded: $viewState.showPINUnlockField) {
                HStack(spacing: 6) {
                    SecureField("Your Android PIN (never saved)", text: $viewState.oneTimeUnlockPIN)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .onSubmit(submitPIN)
                    Button("Unlock", action: submitPIN)
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .disabled(viewState.oneTimeUnlockPIN.isEmpty)
                }
                .padding(.top, 4)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.orange.opacity(0.28), lineWidth: 0.5)
        )
    }

    private func feedbackToast(text: String, isError: Bool) -> some View {
        let color: Color = isError ? .red : .green
        return HStack(alignment: .top, spacing: 7) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                appState.clearFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .padding(.top, 1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(color.opacity(0.22), lineWidth: 0.5)
        )
    }

    private func fileTransferProgressCard(progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(appState.fileTransferLabel ?? "Transferring...")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: progress)
                .progressViewStyle(.linear)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .modernCard()
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            if let device = appState.selectedDevice {
                Button(role: .destructive) {
                    viewState.isRevokeConfirmationPresented = true
                } label: {
                    HStack(spacing: 4) {
                        Text("Revoke Pairing")
                        FeatureInfoBadge(
                            text: "Disconnect and remove this device's saved pairing from TailDroid.",
                            size: 9
                        )
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .help("Disconnect and remove this device's saved pairing from TailDroid.")
                .confirmationDialog(
                    "Revoke pairing for \(device.name)?",
                    isPresented: $viewState.isRevokeConfirmationPresented,
                    titleVisibility: .visible
                ) {
                    Button("Revoke Pairing", role: .destructive) {
                        Task { await appState.revokePairing(deviceID: device.id) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This disconnects the device and removes its saved configuration from TailDroid.")
                }
            }

            Spacer()

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 4) {
                    Text("Quit TailDroid")
                    FeatureInfoBadge(
                        text: "Quit TailDroid and close its menu bar icon.",
                        size: 9
                    )
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .help("Quit TailDroid and close its menu bar icon.")
        }
        .padding(.horizontal, 2)
    }
}

extension View {
    func modernCard() -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
    }
}
