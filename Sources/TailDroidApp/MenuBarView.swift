import AppKit
import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

@MainActor
private final class MenuBarViewState: ObservableObject {
    @Published var selectedTab: MenuBarView.DetailTab = .stream
    @Published var isRevokeConfirmationPresented = false
    @Published var isDropTargeted = false
}

struct MenuBarView: View {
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
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar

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
                    heroDeviceCard(device)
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
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.teal],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("TailDroid")
                .font(.system(size: 14, weight: .semibold))

            Spacer()

            tailscalePill

            Button {
                appState.prepareSetupWizard()
                openWindow(id: "setup-wizard")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text("Pair")
                        .font(.system(size: 11, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
        }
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
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.secondary)
            Text("No Paired Android Devices")
                .font(.system(size: 13, weight: .semibold))
            Text("Plug in your Android device once via USB to enable persistent wireless control over Tailscale.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            Button {
                appState.prepareSetupWizard()
                openWindow(id: "setup-wizard")
                NSApp.activate(ignoringOtherApps: true)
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
                        Image(systemName: "iphone")
                            .font(.system(size: 10))
                        Text(device.name)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .stroke(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
            }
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
                    Text("Auto")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                if state.isConnected {
                    Button {
                        Task { await appState.openScreen(deviceID: device.id) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: scrcpyRunning ? "play.display" : "macwindow")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text(scrcpyRunning ? "Screen Active" : "Open Phone Screen")
                                .font(.system(size: 12, weight: .semibold))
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

                    Button {
                        appState.showDialer()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 11))
                            Text("Dial")
                                .font(.system(size: 12, weight: .medium))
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
                    .help("Open Phone Dialer (⌘⇧C)")

                    Button {
                        Task { await appState.disconnect(deviceID: device.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.slash.fill")
                                .font(.system(size: 11))
                            Text("Disconnect")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 12)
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
                } else {
                    Button {
                        Task { await appState.connect(deviceID: device.id, launchScrcpy: false) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 11.5))
                            Text("Connect")
                                .font(.system(size: 12, weight: .semibold))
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
                }
            }

            if diag?.tailscalePath?.isRelayed == true && device.preferences.videoBitRateMbps > 4 {
                Button {
                    var updated = device.preferences
                    updated.apply(profile: .tailscaleSaver)
                    Task { await appState.updatePreferences(updated, for: device.id) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Relayed via DERP — Use Tailscale Saver (4 Mbps)")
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
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10.5, weight: .medium))
                        Text(tab.rawValue)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(active ? Color.primary.opacity(0.11) : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .foregroundStyle(active ? .primary : .secondary)
                }
                .buttonStyle(.plain)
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
                HStack {
                    Spacer()
                    Button {
                        openWindow(id: "tools-window")
                        NSApp.activate(ignoringOtherApps: true)
                    } label: {
                        Label("Pop Out Tools", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Open Continuity Hub")
            }

            LazyVGrid(
                columns: [
                    GridItem(.adaptive(minimum: 98), spacing: 6)
                ],
                alignment: .leading,
                spacing: 6
            ) {
                continuityQuickPill(title: "App Bubbles", icon: "macwindow.on.rectangle") {
                    appState.continuitySelectedTab = "bubbles"
                }
                continuityQuickPill(title: "Macros ⌘⇧M", icon: "bolt.horizontal.fill") {
                    appState.continuitySelectedTab = "macros"
                }
                continuityQuickPill(title: "Handoff ⌘⇧L", icon: "arrow.left.arrow.right") {
                    appState.continuitySelectedTab = "handoff"
                }
                continuityQuickPill(title: "Hotspot", icon: "personalhotspot") {
                    appState.continuitySelectedTab = "hotspot"
                }
                continuityQuickPill(title: "Webcam", icon: "web.camera") {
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

    private func feedbackToast(text: String, isError: Bool) -> some View {
        let color: Color = isError ? .red : .green
        return HStack(spacing: 7) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer()
            Button {
                appState.clearFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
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
                Button("Revoke Pairing", role: .destructive) {
                    viewState.isRevokeConfirmationPresented = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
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

            Button("Quit TailDroid") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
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
