import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

@MainActor
private final class DeviceControlsViewState: ObservableObject {
    @Published var remotePullPath: String = "/sdcard/Download/"
    @Published var isAutoRotationEnabled: Bool = true
    @Published var isDropTargeted: Bool = false
    @Published var isAddingPinnedApp: Bool = false
    @Published var newAppName: String = ""
    @Published var newAppPackage: String = ""
    @Published var installedPackages: [String] = []
    @Published var isLoadingPackages: Bool = false
    @Published var appSearchQuery: String = ""
}

struct DeviceControlsView: View {
    enum Mode {
        case stream
        case audio
        case tools
    }

    @ObservedObject var appState: AppState
    let device: PairedDevice
    let isConnected: Bool
    let mode: Mode

    @Environment(\.openWindow) private var openWindow
    @StateObject private var viewState = DeviceControlsViewState()

    private let fpsOptions = [30, 60, 90, 120]
    private let resolutionOptions: [(label: String, value: Int?)] = [
        ("Native", nil),
        ("1920px", 1920),
        ("1600px", 1600),
        ("1280px", 1280),
        ("960px", 960)
    ]

    var body: some View {
        switch mode {
        case .stream:
            VStack(alignment: .leading, spacing: 8) {
                streamModeCard
                presetsCard
                tuningCard
                featureChipsCard
            }
        case .audio:
            VStack(alignment: .leading, spacing: 8) {
                audioRoutingCard
                continuityAndSecurityCard
            }
        case .tools:
            VStack(alignment: .leading, spacing: 8) {
                hardwareControlsCard
                clipboardAndCaptureCard
                fileTransferCard
                pinnedAppsCard
            }
        }
    }

    // MARK: - Stream: Stream Mode

    private var streamModeCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Stream Mode")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 3) {
                ForEach(StreamMode.allCases, id: \.self) { streamMode in
                    let selected = device.preferences.streamMode == streamMode
                    Button {
                        var updated = device.preferences
                        updated.streamMode = streamMode
                        Task { await appState.updatePreferences(updated, for: device.id) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: streamModeIcon(streamMode))
                                .font(.system(size: 10.5))
                            Text(streamMode.displayName)
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Color.accentColor : Color.clear)
                        )
                        .foregroundStyle(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            )
        }
        .padding(10)
        .modernCard()
    }

    private func streamModeIcon(_ streamMode: StreamMode) -> String {
        switch streamMode {
        case .mirror: return "iphone"
        case .audioOnly: return "waveform"
        case .camera: return "camera.aperture"
        }
    }

    // MARK: - Stream: Performance Presets

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Performance Profile")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(PerformanceProfile.allCases, id: \.self) { profile in
                    let active = isProfileActive(profile)
                    Button {
                        var updated = device.preferences
                        updated.apply(profile: profile)
                        Task { await appState.updatePreferences(updated, for: device.id) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.displayName)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(presetSubtitle(profile))
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(active ? Color.accentColor.opacity(0.9) : .secondary)
                            }
                            Spacer()
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(active ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .modernCard()
    }

    // MARK: - Stream: Video Tuning

    private var tuningCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Frame Rate")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 3) {
                    ForEach(fpsOptions, id: \.self) { fps in
                        let selected = device.preferences.maxFPS == fps
                        Button {
                            var updated = device.preferences
                            updated.maxFPS = fps
                            Task { await appState.updatePreferences(updated, for: device.id) }
                        } label: {
                            Text("\(fps)")
                                .font(.system(size: 11, weight: selected ? .semibold : .medium).monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(selected ? Color.accentColor : Color.clear)
                                )
                                .foregroundStyle(selected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }

            HStack(spacing: 8) {
                Text("Resolution & Codec")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Resolution", selection: preferenceBinding(\.maxSize)) {
                    ForEach(resolutionOptions, id: \.label) { option in
                        Text(option.label).tag(option.value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 96)

                Picker("Codec", selection: preferenceBinding(\.videoCodec)) {
                    ForEach(VideoCodec.allCases, id: \.self) { codec in
                        Text(codec.displayName).tag(codec)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 112)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Bitrate")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(device.preferences.videoBitRateMbps) Mbps")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                Slider(
                    value: Binding(
                        get: { Double(device.preferences.videoBitRateMbps) },
                        set: { newValue in
                            let rounded = Int(newValue.rounded())
                            guard rounded != device.preferences.videoBitRateMbps else { return }
                            var updated = device.preferences
                            updated.videoBitRateMbps = rounded
                            Task { await appState.updatePreferences(updated, for: device.id) }
                        }
                    ),
                    in: 2...24
                )
                .controlSize(.small)
            }
        }
        .padding(10)
        .modernCard()
    }

    // MARK: - Stream: Audio & Headphone Routing

    private var audioRoutingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Audio & Headphone Routing")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    appState.refreshAudioDevices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Refresh Mac audio devices")
            }

            HStack(spacing: 8) {
                Text("Mac Headphones / Output")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Mac Headphones / Output", selection: preferenceBinding(\.preferredMacOutputUID)) {
                    Text("System Default").tag(String?.none)
                    ForEach(appState.macOutputDevices) { dev in
                        Text(dev.isDefault ? "\(dev.name) (Default)" : dev.name)
                            .tag(Optional(dev.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 155)
            }

            HStack(spacing: 8) {
                Text("Mac Mic Input")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Mac Mic Input", selection: preferenceBinding(\.preferredMacInputUID)) {
                    Text("System Default").tag(String?.none)
                    ForEach(appState.macInputDevices) { dev in
                        Text(dev.isDefault ? "\(dev.name) (Default)" : dev.name)
                            .tag(Optional(dev.id))
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 155)
            }

            Button {
                Task { await appState.toggleMacMicForwarding(for: device.id) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: appState.isMacMicForwarding ? "mic.fill" : "mic")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appState.isMacMicForwarding ? Color.green : (isConnected ? Color.accentColor : .secondary))
                    Text("Forward Mac Mic to Phone")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    if appState.isMacMicForwarding {
                        Text("Streaming tcp:28765")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(appState.isMacMicForwarding ? Color.green.opacity(0.14) : Color.primary.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(appState.isMacMicForwarding ? Color.green.opacity(0.4) : Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)
            .disabled(!isConnected || appState.isPerformingAction)

            HStack(spacing: 8) {
                Text("Android Audio Source")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Android Audio Source", selection: preferenceBinding(\.audioSource)) {
                    ForEach(ScrcpyAudioSource.allCases, id: \.self) { source in
                        Text(source.displayName).tag(source)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 155)
            }

            if device.preferences.audioSource == .playback {
                Toggle("Keep Playing on Phone (--audio-dup)", isOn: preferenceBinding(\.audioDup))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
            }

            HStack(spacing: 8) {
                Text("Codec & Bitrate")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Audio Codec", selection: preferenceBinding(\.audioCodec)) {
                    ForEach(ScrcpyAudioCodec.allCases, id: \.self) { codec in
                        Text(codec.displayName).tag(codec)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 95)

                Picker("Audio Bitrate", selection: preferenceBinding(\.audioBitRateKbps)) {
                    ForEach([64, 128, 192, 256], id: \.self) { kbps in
                        Text("\(kbps)K").tag(kbps)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 72)
                .disabled(device.preferences.audioCodec == .raw)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text("Audio Buffer")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(device.preferences.audioBufferMs) ms")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                Slider(
                    value: Binding(
                        get: { Double(device.preferences.audioBufferMs) },
                        set: { newValue in
                            let rounded = Int((newValue / 10.0).rounded() * 10.0)
                            guard rounded != device.preferences.audioBufferMs else { return }
                            var updated = device.preferences
                            updated.audioBufferMs = rounded
                            Task { await appState.updatePreferences(updated, for: device.id) }
                        }
                    ),
                    in: 20...300
                )
                .controlSize(.small)
            }

            Text("Android audio auto-uses >=100 ms wireless buffer. Mac Mic injects into Voice Recorder & VoIP via AudioPolicy (cellular SIM calls require Bluetooth HFP / USB-C).")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .modernCard()
    }

    // MARK: - Stream: Feature Chips

    private var featureChipsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Video & Input")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                featureChip("Low-Latency", icon: "hare.fill", keyPath: \.lowLatencyMode)
                featureChip("Always on Top", icon: "pin.fill", keyPath: \.alwaysOnTop)
                featureChip("Virtual Display", icon: "rectangle.on.rectangle", keyPath: \.virtualDisplayEnabled)
                uhidInputChip
                featureChip("Gamepad", icon: "gamecontroller.fill", keyPath: \.gamepadEnabled)
                featureChip("Keyboard", icon: "keyboard.fill", keyPath: \.keyboardInput)
                featureChip("Mouse", icon: "cursorarrow.click", keyPath: \.mouseInput)
                featureChip("Stay Awake", icon: "sun.max.fill", keyPath: \.stayAwake)
                featureChip("Screen Off", icon: "iphone.slash", keyPath: \.turnScreenOff)
                featureChip("Show Touches", icon: "hand.tap.fill", keyPath: \.showTouches)
            }
        }
        .padding(10)
        .modernCard()
    }

    private var continuityAndSecurityCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Continuity & Security")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                featureChip("Android Audio", icon: "speaker.wave.2.fill", keyPath: \.audioEnabled)
                featureChip("Clipboard Sync", icon: "doc.on.clipboard", keyPath: \.clipboardSync)
                autoClipboardChip
                notificationMirrorChip
                touchIDLockChip
                hotkeyChip
            }
        }
        .padding(10)
        .modernCard()
    }

    private var touchIDLockChip: some View {
        let enabled = appState.isScreenAuthRequired
        return Button {
            appState.setScreenAuthRequired(!enabled)
        } label: {
            chipLabel("Touch ID Lock", icon: "lock.shield.fill", enabled: enabled)
        }
        .buttonStyle(.plain)
    }

    private var uhidInputChip: some View {
        let enabled = device.preferences.hidInputMode == .uhid
        return Button {
            var updated = device.preferences
            updated.hidInputMode = enabled ? .sdk : .uhid
            Task { await appState.updatePreferences(updated, for: device.id) }
        } label: {
            chipLabel("UHID Input", icon: "keyboard.badge.ellipsis", enabled: enabled)
        }
        .buttonStyle(.plain)
    }

    private var notificationMirrorChip: some View {
        let enabled = device.preferences.notificationMirroring
        return Button {
            Task { await appState.setNotificationMirroringEnabled(!enabled, for: device.id) }
        } label: {
            chipLabel("Notifications", icon: "bell.badge.fill", enabled: enabled)
        }
        .buttonStyle(.plain)
    }

    private var autoClipboardChip: some View {
        let enabled = appState.isAutoClipboardSyncEnabled
        return Button {
            appState.setAutoClipboardSyncEnabled(!enabled)
        } label: {
            chipLabel("Auto Clipboard", icon: "arrow.triangle.2.circlepath.doc.on.clipboard", enabled: enabled)
        }
        .buttonStyle(.plain)
    }

    private func chipLabel(_ title: String, icon: String, enabled: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(enabled ? Color.accentColor : .secondary)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11, weight: enabled ? .semibold : .regular))
                .lineLimit(1)
            Spacer()
            Circle()
                .fill(enabled ? Color.accentColor : Color.primary.opacity(0.16))
                .frame(width: 6, height: 6)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(enabled ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(enabled ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.5)
        )
    }

    private var hotkeyChip: some View {
        let enabled = appState.isGlobalHotkeyEnabled
        return Button {
            appState.setGlobalHotkeyEnabled(!enabled)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "command.square.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(enabled ? Color.accentColor : .secondary)
                    .frame(width: 14)
                Text("⌘⇧P Hotkey")
                    .font(.system(size: 11, weight: enabled ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
                Circle()
                    .fill(enabled ? Color.accentColor : Color.primary.opacity(0.16))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(enabled ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(enabled ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    private func featureChip(
        _ title: String,
        icon: String,
        keyPath: WritableKeyPath<DisplayPreferences, Bool>
    ) -> some View {
        let enabled = device.preferences[keyPath: keyPath]
        return Button {
            var updated = device.preferences
            updated[keyPath: keyPath] = !enabled
            Task { await appState.updatePreferences(updated, for: device.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10.5))
                    .foregroundStyle(enabled ? Color.accentColor : .secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11, weight: enabled ? .semibold : .regular))
                    .lineLimit(1)
                Spacer()
                Circle()
                    .fill(enabled ? Color.accentColor : Color.primary.opacity(0.16))
                    .frame(width: 6, height: 6)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(enabled ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(enabled ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Tools: Hardware Controls

    private var hardwareControlsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Hardware Controls")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)],
                spacing: 5
            ) {
                hardwareButton("Wake/Lock", icon: "power") {
                    Task { await appState.sendKeyEvent(.power, to: device.id) }
                }
                hardwareButton("Vol -", icon: "speaker.minus.fill") {
                    Task { await appState.sendKeyEvent(.volumeDown, to: device.id) }
                }
                hardwareButton("Vol +", icon: "speaker.plus.fill") {
                    Task { await appState.sendKeyEvent(.volumeUp, to: device.id) }
                }
                hardwareButton("Mute", icon: "speaker.slash.fill") {
                    Task { await appState.sendKeyEvent(.volumeMute, to: device.id) }
                }
                hardwareButton("Back", icon: "chevron.left") {
                    Task { await appState.sendKeyEvent(.back, to: device.id) }
                }
                hardwareButton("Home", icon: "circle.circle") {
                    Task { await appState.sendKeyEvent(.home, to: device.id) }
                }
                hardwareButton("Recents", icon: "square.stack") {
                    Task { await appState.sendKeyEvent(.appSwitch, to: device.id) }
                }
                hardwareButton(
                    viewState.isAutoRotationEnabled ? "Auto-Rotate" : "Locked Rot.",
                    icon: viewState.isAutoRotationEnabled ? "rotate.right.fill" : "lock.rotation",
                    tint: viewState.isAutoRotationEnabled ? .accentColor : .orange
                ) {
                    let next = !viewState.isAutoRotationEnabled
                    viewState.isAutoRotationEnabled = next
                    Task { await appState.setAutoRotation(next, for: device.id) }
                }
                hardwareButton("Restart ADB", icon: "arrow.clockwise.circle", tint: .orange) {
                    Task { await appState.restartADBServer() }
                }
            }
            .disabled(appState.isPerformingAction)
        }
        .padding(10)
        .modernCard()
    }

    private func hardwareButton(
        _ title: String,
        icon: String,
        tint: Color = .accentColor,
        action: @escaping () -> Void
    ) -> some View {
        let requiresConnection = title != "Restart ADB"
        let enabled = !requiresConnection || isConnected
        return Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 11.5))
                    .foregroundStyle(enabled ? tint : .secondary)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(enabled ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Tools: Pinned Apps

    private var pinnedAppsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Pinned Apps")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    viewState.isAddingPinnedApp.toggle()
                    if viewState.isAddingPinnedApp && viewState.installedPackages.isEmpty && isConnected {
                        viewState.isLoadingPackages = true
                        Task {
                            let packages = await appState.loadInstalledPackages(for: device.id)
                            viewState.installedPackages = packages
                            viewState.isLoadingPackages = false
                        }
                    }
                } label: {
                    Label(viewState.isAddingPinnedApp ? "Cancel" : "Pin", systemImage: viewState.isAddingPinnedApp ? "xmark" : "plus")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            if device.pinnedApps.isEmpty && !viewState.isAddingPinnedApp {
                Text("Pin your favorite Android apps for 1-tap launch.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else if !device.pinnedApps.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(device.pinnedApps) { app in
                        let info = friendlyAppInfo(for: app.packageName)
                        HStack(spacing: 4) {
                            Button {
                                Task { await appState.launchPinnedApp(app, deviceID: device.id) }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: info.icon)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(isConnected ? info.color : .secondary)
                                    Text(app.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(!isConnected || appState.isPerformingAction)

                            Button {
                                Task { await appState.launchVirtualPinnedApp(app, deviceID: device.id) }
                            } label: {
                                Image(systemName: "macwindow.badge.plus")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Open in Virtual Window")
                            .disabled(!isConnected || appState.isPerformingAction)

                            Button {
                                Task { await appState.forceStopApp(packageName: app.packageName, deviceID: device.id) }
                            } label: {
                                Image(systemName: "stop.circle")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(.plain)
                            .help("Force Stop")
                            .disabled(!isConnected || appState.isPerformingAction)

                            Button {
                                Task { await appState.unpinApp(id: app.id, deviceID: device.id) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.primary.opacity(0.045))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                    }
                }
            }

            if viewState.isAddingPinnedApp {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Search apps by name or package…", text: $viewState.appSearchQuery)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    if viewState.isLoadingPackages {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.mini)
                            Text("Loading installed apps…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else if !viewState.installedPackages.isEmpty {
                        let query = viewState.appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        let filteredPackages = viewState.installedPackages.filter { pkg in
                            guard !query.isEmpty else { return true }
                            let info = friendlyAppInfo(for: pkg)
                            return info.name.lowercased().contains(query) || pkg.lowercased().contains(query)
                        }

                        if filteredPackages.isEmpty {
                            Text("No matching apps found.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 3) {
                                    ForEach(filteredPackages, id: \.self) { pkg in
                                        let info = friendlyAppInfo(for: pkg)
                                        Button {
                                            viewState.appSearchQuery = ""
                                            viewState.isAddingPinnedApp = false
                                            Task { await appState.pinApp(name: info.name, packageName: pkg, deviceID: device.id) }
                                        } label: {
                                            HStack(spacing: 7) {
                                                Image(systemName: info.icon)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(info.color)
                                                    .frame(width: 20, height: 20)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                            .fill(info.color.opacity(0.14))
                                                    )
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(info.name)
                                                        .font(.system(size: 11, weight: .medium))
                                                        .foregroundStyle(.primary)
                                                        .lineLimit(1)
                                                    Text(pkg)
                                                        .font(.system(size: 9.5, design: .monospaced))
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 4)
                                            .background(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .fill(Color.primary.opacity(0.03))
                                            )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .frame(maxHeight: 150)
                        }
                    }

                    Divider()

                    TextField("App Name (e.g. YouTube)", text: $viewState.newAppName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    TextField("Package (e.g. com.google.android.youtube)", text: $viewState.newAppPackage)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))

                    HStack {
                        Spacer()
                        Button("Save") {
                            let name = viewState.newAppName
                            let pkg = viewState.newAppPackage
                            viewState.newAppName = ""
                            viewState.newAppPackage = ""
                            viewState.appSearchQuery = ""
                            viewState.isAddingPinnedApp = false
                            Task { await appState.pinApp(name: name, packageName: pkg, deviceID: device.id) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(viewState.newAppName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || viewState.newAppPackage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }
        }
        .padding(10)
        .modernCard()
    }

    private func friendlyAppInfo(for package: String) -> (name: String, icon: String, color: Color) {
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

    // MARK: - Tools: Clipboard & Capture

    private var clipboardAndCaptureCard: some View {
        let isRecording = appState.isRecordingByDevice[device.id] != nil

        return VStack(alignment: .leading, spacing: 8) {
            Text("Clipboard & Capture")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionTile("Push Clipboard", icon: "arrow.up.doc.on.clipboard") {
                    Task { await appState.pushMacClipboard(to: device.id) }
                }
                actionTile("Pull Clipboard", icon: "arrow.down.doc") {
                    Task { await appState.pullPhoneClipboard(from: device.id) }
                }
                actionTile("Screenshot", icon: "camera.fill") {
                    Task { await appState.takeScreenshot(deviceID: device.id) }
                }
                actionTile(
                    isRecording ? "Stop Recording" : "Record Screen",
                    icon: isRecording ? "stop.circle.fill" : "record.circle",
                    tint: isRecording ? .red : .accentColor
                ) {
                    Task { await appState.toggleRecording(deviceID: device.id) }
                }
            }
            .disabled(!isConnected || appState.isPerformingAction)

            Toggle("Auto Clipboard Sync (2-Way)", isOn: Binding(
                get: { appState.autoClipboardSyncEnabled },
                set: { appState.setAutoClipboardSyncEnabled($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 11))
        }
        .padding(10)
        .modernCard()
    }

    // MARK: - Tools: File Transfer

    private var fileTransferCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("File Transfer & APK Install")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    openWindow(id: "tools-window")
                } label: {
                    Label("Pop Out", systemImage: "arrow.up.forward.app")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help("Open in standalone window for drag & drop from Finder")
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionTile("Send File…", icon: "arrow.up.circle.fill") {
                    Task { await appState.sendFileToPhone(deviceID: device.id) }
                }
                actionTile("Pull File…", icon: "arrow.down.circle.fill") {
                    Task { await appState.pullFileFromPhone(deviceID: device.id, remotePath: viewState.remotePullPath) }
                }
                actionTile("Install APK…", icon: "shippingbox.fill") {
                    Task { await appState.installAPKWithPanel(for: device.id) }
                }
            }
            .disabled(!isConnected || appState.isPerformingAction)

            VStack(spacing: 4) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(viewState.isDropTargeted ? Color.accentColor : .secondary)
                Text("Drop .apk to install or files to send to /sdcard/Download/")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(viewState.isDropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        viewState.isDropTargeted ? Color.accentColor : Color.primary.opacity(0.16),
                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                    )
            )
            .onDrop(of: [.fileURL], isTargeted: $viewState.isDropTargeted) { providers in
                handleDrop(providers: providers)
            }

            if let progress = appState.fileTransferProgress {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(appState.fileTransferLabel ?? "Transferring...")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                            .foregroundStyle(Color.accentColor)
                    }
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
            }

            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField("Remote pull path", text: $viewState.remotePullPath)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            Toggle("Auto-Open Dropped Files on Phone", isOn: Binding(
                get: { appState.autoOpenDroppedFiles },
                set: { appState.setAutoOpenDroppedFiles($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.system(size: 11))
        }
        .padding(10)
        .modernCard()
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard isConnected, !providers.isEmpty else { return false }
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

    private func actionTile(
        _ title: String,
        icon: String,
        tint: Color = .accentColor,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(isConnected ? tint : .secondary)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func isProfileActive(_ profile: PerformanceProfile) -> Bool {
        var copy = device.preferences
        copy.apply(profile: profile)
        return copy.maxSize == device.preferences.maxSize
            && copy.maxFPS == device.preferences.maxFPS
            && copy.videoBitRateMbps == device.preferences.videoBitRateMbps
            && copy.videoCodec == device.preferences.videoCodec
            && copy.lowLatencyMode == device.preferences.lowLatencyMode
    }

    private func presetSubtitle(_ profile: PerformanceProfile) -> String {
        switch profile {
        case .ultraSmooth: return "90 fps · 1280p · HEVC"
        case .balanced: return "60 fps · 1600p · HEVC"
        case .sharp: return "60 fps · 1920p · H.264"
        case .tailscaleSaver: return "60 fps · 1080p · 4M"
        }
    }

    private func preferenceBinding<Value: Equatable>(
        _ keyPath: WritableKeyPath<DisplayPreferences, Value>
    ) -> Binding<Value> {
        Binding(
            get: { device.preferences[keyPath: keyPath] },
            set: { newValue in
                guard device.preferences[keyPath: keyPath] != newValue else { return }
                var updated = device.preferences
                updated[keyPath: keyPath] = newValue
                Task { await appState.updatePreferences(updated, for: device.id) }
            }
        )
    }
}
