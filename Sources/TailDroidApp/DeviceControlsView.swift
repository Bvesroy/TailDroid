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
                    .help(streamModeHelp(streamMode))
                    .overlay(alignment: .topTrailing) {
                        FeatureInfoBadge(text: streamModeHelp(streamMode), size: 8.5)
                            .padding(3)
                    }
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

    private func streamModeHelp(_ streamMode: StreamMode) -> String {
        switch streamMode {
        case .mirror: return "Mirror phone screen, audio, and input to your Mac."
        case .audioOnly: return "Stream Android audio only without mirroring the screen."
        case .camera: return "Stream your Android camera feed as a video source."
        }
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
                            FeatureInfoBadge(text: presetHelp(profile), size: 9)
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
                    .help(presetHelp(profile))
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
                HStack(spacing: 4) {
                    Text("Frame Rate")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Cap maximum video frame rate sent from Android.", size: 9)
                }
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
                        .help("Set maximum frame rate to \(fps) fps.")
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text("Resolution & Codec")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Set max video dimension and compression codec.", size: 9)
                }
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
                .help("Choose maximum video resolution.")

                Picker("Codec", selection: preferenceBinding(\.videoCodec)) {
                    ForEach(VideoCodec.allCases, id: \.self) { codec in
                        Text(codec.displayName).tag(codec)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 112)
                .help("Choose video compression codec.")
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    HStack(spacing: 4) {
                        Text("Bitrate")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        FeatureInfoBadge(text: "Adjust video stream bandwidth from 2 to 24 Mbps.", size: 9)
                    }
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
                .help("Adjust video stream bitrate (2–24 Mbps).")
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
                HStack(spacing: 4) {
                    Button {
                        appState.refreshAudioDevices()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Refresh Mac audio devices")
                    FeatureInfoBadge(text: "Rescan connected Mac audio inputs and outputs.", size: 9)
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text("Mac Headphones / Output")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Select which Mac output device plays Android audio.", size: 9)
                }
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
                .help("Select which Mac output device plays Android audio.")
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text("Mac Mic Input")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Select which Mac microphone forwards audio to your phone.", size: 9)
                }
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
                .help("Select which Mac microphone forwards audio to your phone.")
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
                    FeatureInfoBadge(text: "Stream your Mac microphone to Android apps over TCP.", size: 9.5)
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
            .help("Stream your Mac microphone to Android apps over TCP.")
            .disabled(!isConnected || appState.isPerformingAction)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text("Android Audio Source")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Choose whether to capture app playback or phone mic.", size: 9)
                }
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
                .help("Choose whether to capture app playback or phone mic.")
            }

            if device.preferences.audioSource == .playback {
                HStack(spacing: 5) {
                    Toggle("Keep Playing on Phone (--audio-dup)", isOn: preferenceBinding(\.audioDup))
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .help("Keep audio playing on the phone speaker while streaming to Mac.")
                    FeatureInfoBadge(text: "Keep audio playing on the phone speaker while streaming to Mac.", size: 9)
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text("Codec & Bitrate")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    FeatureInfoBadge(text: "Set audio compression format and streaming bitrate.", size: 9)
                }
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
                .help("Choose audio compression codec.")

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
                .help("Choose audio streaming bitrate.")
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    HStack(spacing: 4) {
                        Text("Audio Buffer")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        FeatureInfoBadge(text: "Adjust audio latency buffer; higher values reduce stutter.", size: 9)
                    }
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
                .help("Adjust audio latency buffer (20–300 ms).")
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
                featureChip("Low-Latency", icon: "hare.fill", keyPath: \.lowLatencyMode, info: "Minimize buffering for faster touch and input response.")
                featureChip("Always on Top", icon: "pin.fill", keyPath: \.alwaysOnTop, info: "Keep the mirrored phone window floating above other windows.")
                featureChip("Virtual Display", icon: "rectangle.on.rectangle", keyPath: \.virtualDisplayEnabled, info: "Create an isolated virtual display instead of mirroring the main screen.")
                uhidInputChip
                featureChip("Gamepad", icon: "gamecontroller.fill", keyPath: \.gamepadEnabled, info: "Forward Mac game controller inputs to Android.")
                featureChip("Keyboard", icon: "keyboard.fill", keyPath: \.keyboardInput, info: "Type on Android using your Mac keyboard.")
                featureChip("Mouse", icon: "cursorarrow.click", keyPath: \.mouseInput, info: "Click, scroll, and drag on Android with your Mac mouse.")
                featureChip("Stay Awake", icon: "sun.max.fill", keyPath: \.stayAwake, info: "Prevent the phone screen from sleeping while connected.")
                featureChip("Screen Off", icon: "iphone.slash", keyPath: \.turnScreenOff, info: "Turn off the physical phone display while mirroring.")
                featureChip("Show Touches", icon: "hand.tap.fill", keyPath: \.showTouches, info: "Show visual tap indicators on the Android screen.")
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
                featureChip("Android Audio", icon: "speaker.wave.2.fill", keyPath: \.audioEnabled, info: "Stream audio from your Android device to your Mac.")
                featureChip("Clipboard Sync", icon: "doc.on.clipboard", keyPath: \.clipboardSync, info: "Sync copied text between Mac and Android during a session.")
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
        let info = "Require Touch ID to unlock and view the mirrored screen."
        return Button {
            appState.setScreenAuthRequired(!enabled)
        } label: {
            chipLabel("Touch ID Lock", icon: "lock.shield.fill", enabled: enabled, info: info)
        }
        .buttonStyle(.plain)
        .help(info)
    }

    private var uhidInputChip: some View {
        let enabled = device.preferences.hidInputMode == .uhid
        let info = "Use kernel UHID for native keyboard layouts and hardware-like input."
        return Button {
            var updated = device.preferences
            updated.hidInputMode = enabled ? .sdk : .uhid
            Task { await appState.updatePreferences(updated, for: device.id) }
        } label: {
            chipLabel("UHID Input", icon: "keyboard.badge.ellipsis", enabled: enabled, info: info)
        }
        .buttonStyle(.plain)
        .help(info)
    }

    private var notificationMirrorChip: some View {
        let enabled = device.preferences.notificationMirroring
        let info = "Mirror Android notifications to your Mac notification center."
        return Button {
            Task { await appState.setNotificationMirroringEnabled(!enabled, for: device.id) }
        } label: {
            chipLabel("Notifications", icon: "bell.badge.fill", enabled: enabled, info: info)
        }
        .buttonStyle(.plain)
        .help(info)
    }

    private var autoClipboardChip: some View {
        let enabled = appState.isAutoClipboardSyncEnabled
        let info = "Automatically sync clipboard changes both ways in the background."
        return Button {
            appState.setAutoClipboardSyncEnabled(!enabled)
        } label: {
            chipLabel("Auto Clipboard", icon: "arrow.triangle.2.circlepath.doc.on.clipboard", enabled: enabled, info: info)
        }
        .buttonStyle(.plain)
        .help(info)
    }

    private func chipLabel(_ title: String, icon: String, enabled: Bool, info: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundStyle(enabled ? Color.accentColor : .secondary)
                .frame(width: 14)
            Text(title)
                .font(.system(size: 11, weight: enabled ? .semibold : .regular))
                .lineLimit(1)
            Spacer()
            FeatureInfoBadge(text: info, size: 9)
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
        let info = "Toggle the global ⌘⇧P shortcut to show or hide TailDroid."
        return Button {
            appState.setGlobalHotkeyEnabled(!enabled)
        } label: {
            chipLabel("⌘⇧P Hotkey", icon: "command.square.fill", enabled: enabled, info: info)
        }
        .buttonStyle(.plain)
        .help(info)
    }

    private func featureChip(
        _ title: String,
        icon: String,
        keyPath: WritableKeyPath<DisplayPreferences, Bool>,
        info: String
    ) -> some View {
        let enabled = device.preferences[keyPath: keyPath]
        return Button {
            var updated = device.preferences
            updated[keyPath: keyPath] = !enabled
            Task { await appState.updatePreferences(updated, for: device.id) }
        } label: {
            chipLabel(title, icon: icon, enabled: enabled, info: info)
        }
        .buttonStyle(.plain)
        .help(info)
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
                hardwareButton("Wake/Lock", icon: "power", info: "Toggle the phone screen wake or lock state.") {
                    Task { await appState.sendKeyEvent(.power, to: device.id) }
                }
                hardwareButton("Screen Off", icon: "moon.zzz.fill", tint: .indigo, info: "Turn off the phone's physical display while keeping the stream active.") {
                    Task { await appState.togglePhysicalScreenPower(for: device.id, on: false) }
                }
                hardwareButton("Wake Screen", icon: "sun.max.fill", tint: .orange, info: "Wake the phone's physical display.") {
                    Task { await appState.togglePhysicalScreenPower(for: device.id, on: true) }
                }
                hardwareButton("Vol -", icon: "speaker.minus.fill", info: "Decrease Android volume.") {
                    Task { await appState.sendKeyEvent(.volumeDown, to: device.id) }
                }
                hardwareButton("Vol +", icon: "speaker.plus.fill", info: "Increase Android volume.") {
                    Task { await appState.sendKeyEvent(.volumeUp, to: device.id) }
                }
                hardwareButton("Mute", icon: "speaker.slash.fill", info: "Mute or unmute Android volume.") {
                    Task { await appState.sendKeyEvent(.volumeMute, to: device.id) }
                }
                hardwareButton("Back", icon: "chevron.left", info: "Trigger the Android Back navigation button.") {
                    Task { await appState.sendKeyEvent(.back, to: device.id) }
                }
                hardwareButton("Home", icon: "circle.circle", info: "Return to the Android Home screen.") {
                    Task { await appState.sendKeyEvent(.home, to: device.id) }
                }
                hardwareButton("Recents", icon: "square.stack", info: "Open the Android recent apps switcher.") {
                    Task { await appState.sendKeyEvent(.appSwitch, to: device.id) }
                }
                hardwareButton(
                    viewState.isAutoRotationEnabled ? "Auto-Rotate" : "Locked Rot.",
                    icon: viewState.isAutoRotationEnabled ? "rotate.right.fill" : "lock.rotation",
                    tint: viewState.isAutoRotationEnabled ? .accentColor : .orange,
                    info: "Toggle Android screen auto-rotation on or off."
                ) {
                    let next = !viewState.isAutoRotationEnabled
                    viewState.isAutoRotationEnabled = next
                    Task { await appState.setAutoRotation(next, for: device.id) }
                }
                hardwareButton("Restart ADB", icon: "arrow.clockwise.circle", tint: .orange, info: "Restart the local ADB server to fix connection issues.") {
                    Task { await appState.restartADBServer() }
                }
            }
            .disabled(appState.isPerformingAction)

            HStack(spacing: 6) {
                actionTile(
                    "Auto-Reconnect on Reboot",
                    icon: "bolt.horizontal.circle",
                    info: "Grants WRITE_SECURE_SETTINGS once to TailDroid Companion so Wireless Debugging re-enables automatically after phone reboot."
                ) {
                    Task { await appState.enableZeroCableRebootReconnect() }
                }
                .disabled(!isConnected || appState.isPerformingAction)

                Button {
                    Task { await appState.wakeWirelessADBViaCompanion() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.accentColor)
                        Text("Wake ADB via Companion")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        FeatureInfoBadge(
                            text: "Sends a wake signal over the Tailscale/LAN Companion Bridge to re-enable Wireless Debugging even when ADB is disconnected.",
                            size: 9
                        )
                    }
                    .padding(.horizontal, 9)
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
                .help("Sends a wake signal over the Tailscale/LAN Companion Bridge to re-enable Wireless Debugging even when ADB is disconnected.")
                .disabled(appState.isPerformingAction)

                Button {
                    Task { await appState.checkAndInstallCompanionUpdate() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.accentColor)
                        Text("Update Companion")
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                        FeatureInfoBadge(
                            text: "Downloads the latest TailDroid Companion APK from your hosted Vercel/GitHub release hub and installs it with all permissions granted.",
                            size: 9
                        )
                    }
                    .padding(.horizontal, 9)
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
                .help("Downloads the latest TailDroid Companion APK from your hosted Vercel/GitHub release hub and installs it with all permissions granted.")
                .disabled(appState.isPerformingAction)

                HStack(spacing: 4) {
                    Circle()
                        .fill(appState.isCompanionBridgeOnline ? Color.green : Color.secondary.opacity(0.6))
                        .frame(width: 6, height: 6)
                    Text(appState.isCompanionBridgeOnline ? "Bridge Online" : "Bridge Standby")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(appState.isCompanionBridgeOnline ? Color.green : .secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(appState.isCompanionBridgeOnline ? Color.green.opacity(0.12) : Color.primary.opacity(0.06))
                )

                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.branch")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isConnected || appState.isCompanionBridgeOnline ? Color.accentColor : .secondary)
                    Text(appState.activeParallelPathsSummary)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isConnected || appState.isCompanionBridgeOnline ? Color.primary : .secondary)
                        .lineLimit(1)
                    FeatureInfoBadge(
                        text: "TailDroid races USB, Local Wi-Fi, mDNS, ARP, and Tailscale in parallel, with the optional Companion Bridge as a hot-standby fallback.",
                        size: 9
                    )
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(0.06))
                )
            }
        }
        .padding(10)
        .modernCard()
    }

    private func hardwareButton(
        _ title: String,
        icon: String,
        tint: Color = .accentColor,
        info: String,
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
            .overlay(alignment: .topTrailing) {
                FeatureInfoBadge(text: info, size: 8.5)
                    .padding(4)
            }
        }
        .buttonStyle(.plain)
        .help(info)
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
                HStack(spacing: 4) {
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
                    .help("Browse or enter an app package to pin for 1-tap launch.")
                    FeatureInfoBadge(text: "Browse or enter an app package to pin for 1-tap launch.", size: 9)
                }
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
                            .help("Launch \(app.name) on the phone.")
                            .disabled(!isConnected || appState.isPerformingAction)

                            Button {
                                Task { await appState.launchVirtualPinnedApp(app, deviceID: device.id) }
                            } label: {
                                Image(systemName: "macwindow.badge.plus")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Launch \(app.name) in an isolated virtual window.")
                            .disabled(!isConnected || appState.isPerformingAction)

                            Button {
                                Task { await appState.forceStopApp(packageName: app.packageName, deviceID: device.id) }
                            } label: {
                                Image(systemName: "stop.circle")
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(.plain)
                            .help("Force stop \(app.name) on the phone.")
                            .disabled(!isConnected || appState.isPerformingAction)

                            Button {
                                Task { await appState.unpinApp(id: app.id, deviceID: device.id) }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Remove \(app.name) from pinned apps.")

                            FeatureInfoBadge(text: "Tap name to launch, or use icons to pop out, force stop, or remove.", size: 8.5)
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
                actionTile("Push Clipboard", icon: "arrow.up.doc.on.clipboard", info: "Copy your Mac clipboard text to the phone.") {
                    Task { await appState.pushMacClipboard(to: device.id) }
                }
                actionTile("Pull Clipboard", icon: "arrow.down.doc", info: "Copy the phone clipboard text to your Mac.") {
                    Task { await appState.pullPhoneClipboard(from: device.id) }
                }
                actionTile("Screenshot", icon: "camera.fill", info: "Capture a PNG screenshot of the phone screen to your Mac.") {
                    Task { await appState.takeScreenshot(deviceID: device.id) }
                }
                actionTile(
                    isRecording ? "Stop Recording" : "Record Screen",
                    icon: isRecording ? "stop.circle.fill" : "record.circle",
                    tint: isRecording ? .red : .accentColor,
                    info: "Start or stop recording the phone screen to a video file."
                ) {
                    Task { await appState.toggleRecording(deviceID: device.id) }
                }
            }
            .disabled(!isConnected || appState.isPerformingAction)

            HStack(spacing: 5) {
                Toggle("Auto Clipboard Sync (2-Way)", isOn: Binding(
                    get: { appState.autoClipboardSyncEnabled },
                    set: { appState.setAutoClipboardSyncEnabled($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11))
                .help("Automatically keep Mac and phone clipboards in sync.")
                FeatureInfoBadge(text: "Automatically keep Mac and phone clipboards in sync.", size: 9)
            }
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
                HStack(spacing: 4) {
                    Button {
                        openWindow(id: "tools-window")
                    } label: {
                        Label("Pop Out", systemImage: "arrow.up.forward.app")
                            .font(.system(size: 10.5, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Open in standalone window for drag & drop from Finder")
                    FeatureInfoBadge(text: "Open tools in a standalone window for Finder drag & drop.", size: 9)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                actionTile("Send File…", icon: "arrow.up.circle.fill", info: "Pick a file on Mac to send to the phone's Downloads folder.") {
                    Task { await appState.sendFileToPhone(deviceID: device.id) }
                }
                actionTile("Pull File…", icon: "arrow.down.circle.fill", info: "Download the file at the remote path from phone to Mac.") {
                    Task { await appState.pullFileFromPhone(deviceID: device.id, remotePath: viewState.remotePullPath) }
                }
                actionTile("Install APK…", icon: "shippingbox.fill", info: "Select an APK file on Mac to install on the phone.") {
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

            HStack(spacing: 5) {
                Toggle("Auto-Open Dropped Files on Phone", isOn: Binding(
                    get: { appState.autoOpenDroppedFiles },
                    set: { appState.setAutoOpenDroppedFiles($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11))
                .help("Automatically open files on the phone right after dropping them.")
                FeatureInfoBadge(text: "Automatically open files on the phone right after dropping them.", size: 9)
            }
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
        info: String,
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
                FeatureInfoBadge(text: info, size: 9)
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
        .help(info)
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

    private func presetHelp(_ profile: PerformanceProfile) -> String {
        switch profile {
        case .ultraSmooth: return "Prioritize 90 fps fluidity at 1280p using HEVC."
        case .balanced: return "Balance 60 fps smoothness and 1600p clarity with HEVC."
        case .sharp: return "Maximize sharpness at 1920p using H.264."
        case .tailscaleSaver: return "Lower 4 Mbps bitrate for smooth Tailscale remote streaming."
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
