import AppKit
import SwiftUI
import TailDroidCore

/// Guided 9-step macOS wizard for pairing an Android device over USB -> Wireless ADB -> Tailscale.
public struct SetupWizardView: View {
    @ObservedObject public var coordinator: SetupWizardCoordinator
    public var onComplete: () -> Void

    public var onProvisionUSB: ((AnywherePairingToken?) -> Void)?

    @StateObject private var form = SetupWizardFormState()

    public init(
        coordinator: SetupWizardCoordinator,
        onComplete: @escaping () -> Void,
        onProvisionUSB: ((AnywherePairingToken?) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.onComplete = onComplete
        self.onProvisionUSB = onProvisionUSB
    }

    private var activeStep: SetupWizardStep {
        form.stepOverride ?? coordinator.currentStep
    }

    private var activeStepIndex: Int {
        SetupWizardStep.allCases.firstIndex(of: activeStep) ?? 0
    }

    private var totalSteps: Int {
        SetupWizardStep.allCases.count
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZStack {
                        stepContent(for: activeStep)
                            .id(activeStep)
                            .transition(
                                .asymmetric(
                                    insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)
                                )
                            )
                    }
                    .animation(.spring(response: 0.32, dampingFraction: 0.86), value: activeStep)

                    if let error = coordinator.errorMessage, !error.isEmpty {
                        errorBanner(error)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footerSection
        }
        .frame(minWidth: 430, idealWidth: 440, minHeight: 410, idealHeight: 420)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
        .onAppear {
            syncPortFieldsFromCoordinator()
            if activeStep == .detectUSB {
                form.isAutoPolling = true
                if !coordinator.isPollingUSB {
                    coordinator.startUSBPolling()
                }
            }
        }
        .onDisappear {
            form.isAutoPolling = false
            coordinator.stopPolling()
            coordinator.stopWirelessQRPairingSession()
        }
        .onChange(of: coordinator.currentStep) { _, newStep in
            form.stepOverride = nil
            if newStep == .detectUSB {
                form.isAutoPolling = true
                coordinator.startUSBPolling()
            } else {
                form.isAutoPolling = false
                coordinator.stopPolling()
            }
            if newStep != .wirelessPairing {
                coordinator.stopWirelessQRPairingSession()
            }
            if newStep == .configureWirelessADB, form.wirelessHost.isEmpty,
               let ip = coordinator.selectedTailscalePeer?.tailscaleIPs.first {
                form.wirelessHost = ip
            }
        }
    }

    // MARK: - Header & Footer

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                TailDroidMorphLogoView(size: 32, cornerRadius: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair Android Device")
                        .font(.title3.weight(.semibold))
                    Text("Step \(activeStepIndex + 1) of \(totalSteps): \(stepTitle(activeStep))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if coordinator.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            animatedStepProgressTrack
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.background)
    }

    private var animatedStepProgressTrack: some View {
        let progress = totalSteps > 1
            ? Double(activeStepIndex + 1) / Double(totalSteps)
            : 1.0

        return VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.16))
                        .frame(height: 5)

                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.accentColor, .teal],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(8, geo.size.width * progress), height: 5)
                        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: activeStepIndex)
                }
            }
            .frame(height: 5)

            HStack(spacing: 0) {
                ForEach(Array(SetupWizardStep.allCases.enumerated()), id: \.element) { index, step in
                    let isCompleted = index < activeStepIndex
                    let isActive = index == activeStepIndex

                    Button {
                        if isCompleted {
                            form.stepOverride = step
                        }
                    } label: {
                        ZStack {
                            if isActive {
                                Circle()
                                    .stroke(Color.accentColor.opacity(0.35), lineWidth: 3)
                                    .frame(width: 20, height: 20)
                                    .shadow(color: Color.accentColor.opacity(0.45), radius: 4)
                            }

                            Circle()
                                .fill(
                                    isCompleted
                                        ? Color.teal
                                        : (isActive ? Color.accentColor : Color.secondary.opacity(0.22))
                                )
                                .frame(width: 14, height: 14)

                            if isCompleted {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 7.5, weight: .bold))
                                    .foregroundStyle(.white)
                                    .transition(.scale.combined(with: .opacity))
                            } else if isActive {
                                Circle()
                                    .fill(.white)
                                    .frame(width: 5, height: 5)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isCompleted)
                    .help(stepTitle(step))
                    .animation(.spring(response: 0.42, dampingFraction: 0.82), value: activeStepIndex)

                    if index < totalSteps - 1 {
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Button("Start Over") {
                form.stepOverride = nil
                coordinator.reset()
                form.isAutoPolling = true
                coordinator.startUSBPolling()
            }
            .disabled(coordinator.isBusy)

            if activeStepIndex > 0 {
                Button("Back") {
                    goBackOneStep()
                }
                .disabled(coordinator.isBusy)
            }

            Spacer()

            Text(coordinator.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 160, alignment: .trailing)

            primaryFooterAction
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.background)
    }

    @ViewBuilder
    private var primaryFooterAction: some View {
        switch activeStep {
        case .detectUSB:
            Button("Scan USB") {
                Task { await coordinator.detectUSBDevice() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)

        case .verifyAuthorization:
            Button("Verify Authorization") {
                Task { await runStepAction(.verifyAuthorization) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)

        case .verifyTailscale:
            Button("Check Tailscale") {
                Task { await runStepAction(.verifyTailscale) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)

        case .wirelessPairing:
            Button(form.pairingMode == .usbTCPIP ? "Enable TCP/IP" : "Pair Wirelessly") {
                Task { await runWirelessPairing() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)

        case .configureWirelessADB:
            Button("Connect Wireless ADB") {
                Task {
                    let port = Int(form.wirelessADBPortText) ?? coordinator.adbPort
                    let ok = await coordinator.configureWirelessADB(port: port)
                    if ok { form.stepOverride = nil }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy || coordinator.selectedTailscalePeer == nil)

        case .saveConfiguration:
            Button("Save Configuration") {
                Task {
                    let ok = await coordinator.saveConfiguration(customName: coordinator.deviceName)
                    if ok { form.stepOverride = nil }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy || coordinator.selectedTailscalePeer == nil)

        case .verifyScrcpy:
            Button("Verify scrcpy") {
                Task { await runStepAction(.verifyScrcpy) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)

        case .verifyWirelessWithoutUSB:
            Button("Verify Wireless") {
                Task { await runStepAction(.verifyWirelessWithoutUSB) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)

        case .complete:
            Button("Finish") {
                Task {
                    if await coordinator.completeSetup(connectInManager: true, connectInBackground: true) != nil {
                        onComplete()
                    }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(coordinator.isBusy)
        }
    }

    // MARK: - Step Views

    @ViewBuilder
    private func stepContent(for step: SetupWizardStep) -> some View {
        switch step {
        case .detectUSB:
            detectUSBView
        case .verifyAuthorization:
            verifyAuthorizationView
        case .verifyTailscale:
            verifyTailscaleView
        case .wirelessPairing:
            wirelessPairingView
        case .configureWirelessADB:
            configureWirelessADBView
        case .saveConfiguration:
            saveConfigurationView
        case .verifyScrcpy:
            verifyScrcpyView
        case .verifyWirelessWithoutUSB:
            verifyWirelessWithoutUSBView
        case .complete:
            completeView
        }
    }

    private var detectUSBView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Setup Mode", selection: $form.provisioningMode) {
                Text("USB Setup").tag(AnywhereProvisioningMode.usbBootstrap)
                Text("TailDroid Anywhere (QR / No Tailscale)").tag(AnywhereProvisioningMode.wirelessQR)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: form.provisioningMode) { _, newMode in
                if newMode == .wirelessQR, form.pairingToken == nil {
                    generateNewPairingToken()
                }
            }

            if form.provisioningMode == .usbBootstrap {
                stepHeaderCard(
                    icon: "cable.connector",
                    title: "Connect Android Device via USB",
                    subtitle: "Plug in your phone with a data-capable USB cable and enable USB Debugging in Developer options."
                )

                GroupBox("Live USB Detection") {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(coordinator.isUSBPresent ? Color.green : Color.orange)
                            .frame(width: 10, height: 10)

                        VStack(alignment: .leading, spacing: 2) {
                            if let usb = coordinator.detectedUSBDevice {
                                Text("Detected: \(usb.model ?? usb.serial)")
                                    .font(.headline)
                                Text("Serial: \(usb.serial) • State: \(usb.authState.rawValue)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(coordinator.isPollingUSB ? "Scanning for USB devices automatically..." : "No USB device detected yet")
                                    .font(.subheadline.weight(.medium))
                                Text("Ensure Developer options → USB debugging is enabled.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()

                        if coordinator.isPollingUSB || coordinator.isBusy {
                            ProgressView()
                                .controlSize(.small)
                        }

                        Button("Scan Now") {
                            Task { await coordinator.detectUSBDevice(silent: false) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(coordinator.isBusy)

                        Button(coordinator.isPollingUSB ? "Pause" : "Auto-Scan") {
                            if coordinator.isPollingUSB {
                                form.isAutoPolling = false
                                coordinator.stopPolling()
                            } else {
                                form.isAutoPolling = true
                                coordinator.startUSBPolling()
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(8)
                }

                HStack {
                    Spacer()
                    Button("No USB cable? Pair Wirelessly Instead →") {
                        coordinator.skipToWirelessPairing()
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            } else {
                anywhereQRPairingView
            }
        }
        .onAppear {
            if form.provisioningMode == .wirelessQR, form.pairingToken == nil {
                generateNewPairingToken()
            }
        }
    }

    private var anywhereQRPairingView: some View {
        VStack(alignment: .leading, spacing: 12) {
            stepHeaderCard(
                icon: "qrcode.viewfinder",
                title: "TailDroid Anywhere (No Tailscale)",
                subtitle: "Scan this QR code with the TailDroid Android companion app to pair directly without Tailscale."
            )

            GroupBox("QR Pairing Token") {
                HStack(alignment: .center, spacing: 14) {
                    if let token = form.pairingToken,
                       let cgImage = TailDroidAnywhereService.generateQRCodeCGImage(from: token.toPairingURI()) {
                        Image(cgImage, scale: 1.0, label: Text("TailDroid Anywhere QR Code"))
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 132, height: 132)
                            .padding(8)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                            )
                    } else {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.secondary.opacity(0.1))
                            .frame(width: 148, height: 148)
                            .overlay {
                                ProgressView()
                            }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("Pairing Code")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                            FeatureInfoBadge(text: "Enter this 6-digit code in the Android companion app if you cannot scan the QR code.")
                        }

                        Text(form.pairingToken?.pairingCode ?? "------")
                            .font(.system(.title3, design: .monospaced).weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                            .textSelection(.enabled)

                        HStack(spacing: 6) {
                            Button {
                                if let onProvisionUSB {
                                    onProvisionUSB(form.pairingToken)
                                } else {
                                    Task { await coordinator.detectUSBDevice() }
                                }
                            } label: {
                                Label("Install Companion via USB", systemImage: "arrow.down.circle")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(coordinator.isBusy)

                            FeatureInfoBadge(text: "Sideloads the TailDroid Anywhere companion APK onto a USB-connected Android device via ADB.")
                        }

                        HStack(spacing: 6) {
                            Button {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                    generateNewPairingToken()
                                }
                            } label: {
                                Label("Regenerate QR", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            FeatureInfoBadge(text: "Generates a fresh pairing token and invalidates the previous QR code.")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
            }
        }
    }

    private var verifyAuthorizationView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "checkmark.shield",
                title: "Authorize USB Debugging",
                subtitle: "Unlock your Android phone and accept the RSA key fingerprint prompt."
            )

            GroupBox("ADB Authorization Status") {
                VStack(alignment: .leading, spacing: 10) {
                    let state = coordinator.detectedUSBDevice?.authState ?? .notFound
                    HStack {
                        Text("Device:")
                            .foregroundStyle(.secondary)
                        Text(coordinator.detectedUSBDevice?.serial ?? "Unknown")
                            .font(.body.monospaced())
                        Spacer()
                        authBadge(for: state)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("On your Android device:")
                            .font(.subheadline.weight(.medium))
                        Text("1. Unlock the screen.")
                        Text("2. Check \"Always allow from this computer\".")
                        Text("3. Tap \"Allow\" on the \"Allow USB debugging?\" dialog.")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .padding(8)
            }
        }
    }

    private var verifyTailscaleView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "network",
                title: "Verify Tailscale & Select Android Peer",
                subtitle: "Ensure Tailscale is running on both your Mac and Android device on the same Tailnet."
            )

            tailscalePeerPickerSection
        }
    }

    private var wirelessPairingView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "antenna.radiowaves.left.and.right",
                title: "Enable Wireless ADB",
                subtitle: "Choose USB TCP/IP (recommended for initial setup) or Android 11+ Wireless Debugging pairing."
            )

            Picker("Pairing Method", selection: $form.pairingMode) {
                ForEach(WirelessPairingMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if form.pairingMode == .usbTCPIP {
                GroupBox("Option A: USB TCP/IP (Recommended)") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Runs `adb tcpip` over your connected USB cable so the phone listens for ADB over Tailscale.")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        HStack {
                            Text("ADB TCP Port:")
                            TextField("5555", text: $form.tcpipPortText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                            Spacer()
                            if let usb = coordinator.detectedUSBDevice {
                                Text("USB: \(usb.serial)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(8)
                }
            } else {
                GroupBox("Option B: Android 11+ Wireless Debugging") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Wireless Method", selection: $form.wirelessSubMode) {
                            ForEach(WirelessPairingSubMode.allCases) { subMode in
                                Text(subMode.title).tag(subMode)
                            }
                        }
                        .pickerStyle(.segmented)

                        if form.wirelessSubMode == .qrCode {
                            HStack(alignment: .center, spacing: 14) {
                                if let payload = coordinator.wirelessQRPayload,
                                   let cgImage = TailDroidAnywhereService.generateQRCodeCGImage(from: payload.qrString) {
                                    Image(nsImage: NSImage(
                                        cgImage: cgImage,
                                        size: NSSize(width: cgImage.width, height: cgImage.height)
                                    ))
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 132, height: 132)
                                    .padding(8)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                                    )
                                } else {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.secondary.opacity(0.1))
                                        .frame(width: 148, height: 148)
                                        .overlay {
                                            ProgressView()
                                        }
                                }

                                VStack(alignment: .leading, spacing: 10) {
                                    Text("On phone: Developer Options → Wireless debugging → Pair device with QR code")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)

                                    if coordinator.isListeningForQRPair {
                                        HStack(spacing: 8) {
                                            ProgressView()
                                                .controlSize(.small)
                                            Text("Waiting for phone to scan QR...")
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.secondary)
                                        }
                                    }

                                    Button("New QR Code") {
                                        coordinator.startWirelessQRPairingSession()
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        } else {
                            Text("On your phone: Settings → Developer options → Wireless debugging → Pair device with pairing code.")
                                .font(.callout)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 8) {
                                Button {
                                    Task { await coordinator.refreshMdnsEndpoints() }
                                } label: {
                                    Label("Scan Wi-Fi", systemImage: "wifi")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                if coordinator.discoveredMdnsConnectEndpoints.isEmpty {
                                    Text("Discover `_adb-tls-connect._tcp` on local Wi-Fi")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 6) {
                                            ForEach(coordinator.discoveredMdnsConnectEndpoints, id: \.self) { endpoint in
                                                Button {
                                                    form.wirelessHost = endpoint.host
                                                    form.wirelessADBPortText = String(endpoint.port)
                                                } label: {
                                                    Text("\(endpoint.host):\(endpoint.port)")
                                                        .font(.caption.monospaced())
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .controlSize(.small)
                                            }
                                        }
                                    }
                                }
                            }

                            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                                GridRow {
                                    Text("Host / IP:")
                                    TextField("100.64.x.x", text: $form.wirelessHost)
                                        .textFieldStyle(.roundedBorder)
                                }
                                GridRow {
                                    Text("Pairing Port:")
                                    TextField("37123", text: $form.wirelessPairingPortText)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 110)
                                }
                                GridRow {
                                    Text("6-Digit Code:")
                                    TextField("123456", text: $form.wirelessPairingCode)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 110)
                                }
                                GridRow {
                                    Text("Connect Port:")
                                    TextField("5555", text: $form.wirelessADBPortText)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 110)
                                }
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .onChange(of: form.pairingMode) { _, newMode in
            if newMode == .wirelessCode && form.wirelessSubMode == .qrCode {
                coordinator.startWirelessQRPairingSession()
            } else {
                coordinator.stopWirelessQRPairingSession()
            }
        }
        .onChange(of: form.wirelessSubMode) { _, newSubMode in
            if form.pairingMode == .wirelessCode && newSubMode == .qrCode {
                coordinator.startWirelessQRPairingSession()
            } else {
                coordinator.stopWirelessQRPairingSession()
            }
        }
    }

    private var configureWirelessADBView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "link",
                title: "Connect Wireless ADB over Tailscale",
                subtitle: "Connects `adb connect <tailscaleIP>:<port>` and verifies the device's hardware serial."
            )

            tailscalePeerPickerSection

            GroupBox("Target Connection") {
                HStack {
                    Text("Selected IP:")
                        .foregroundStyle(.secondary)
                    Text(coordinator.selectedTailscalePeer?.tailscaleIPs.first ?? "None selected")
                        .font(.body.monospaced())
                    Spacer()
                    Text("Port:")
                        .foregroundStyle(.secondary)
                    TextField("5555", text: $form.wirelessADBPortText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                }
                .padding(8)
            }
        }
    }

    private var saveConfigurationView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "lock.doc",
                title: "Save Encrypted Device Configuration",
                subtitle: "Name your device and review default scrcpy display preferences before saving."
            )

            GroupBox("Device Identity") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Device Name:")
                            .frame(width: 110, alignment: .leading)
                        TextField("Pixel 8 Pro", text: $coordinator.deviceName)
                            .textFieldStyle(.roundedBorder)
                    }
                    HStack {
                        Text("Model:")
                            .frame(width: 110, alignment: .leading)
                            .foregroundStyle(.secondary)
                        Text(coordinator.deviceModel ?? "Android Device")
                        Spacer()
                    }
                    HStack {
                        Text("Wireless Target:")
                            .frame(width: 110, alignment: .leading)
                            .foregroundStyle(.secondary)
                        Text(coordinator.wirelessTarget ?? "Not connected")
                            .font(.body.monospaced())
                        Spacer()
                    }
                }
                .padding(8)
            }

            GroupBox("Display & Input Preferences") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Resolution cap: \(coordinator.preferences.maxSize.map { "\($0)px" } ?? "Native")")
                        Spacer()
                        Text("\(coordinator.preferences.maxFPS) FPS • \(coordinator.preferences.videoBitRateMbps) Mbps")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)

                    Divider()

                    HStack(spacing: 16) {
                        Toggle("Stay Awake", isOn: $coordinator.preferences.stayAwake)
                        Toggle("Audio", isOn: $coordinator.preferences.audioEnabled)
                        Toggle("Clipboard Sync", isOn: $coordinator.preferences.clipboardSync)
                    }
                    .toggleStyle(.checkbox)
                }
                .padding(8)
            }

            companionFallbackToggleCard
        }
    }

    private var companionFallbackToggleCard: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "puzzlepiece.extension")
                .font(.title3)
                .foregroundStyle(coordinator.installCompanionFallback ? Color.accentColor : Color.secondary)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text("Install TailDroid Companion (Optional Fallback)")
                    .font(.subheadline.weight(.semibold))
                Text("Not required for USB, Wi-Fi, or Tailscale. Enables post-reboot ADB wake, LAN/Tailscale bridge, and non-ADB continuity.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: $coordinator.installCompanionFallback)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    coordinator.installCompanionFallback
                        ? Color.accentColor.opacity(0.35)
                        : Color.primary.opacity(0.1),
                    lineWidth: 0.75
                )
        )
        .animation(.easeInOut(duration: 0.2), value: coordinator.installCompanionFallback)
    }

    private var verifyScrcpyView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "display",
                title: "Verify scrcpy Video & Input",
                subtitle: "Launches a quick scrcpy test session over Tailscale to confirm video streaming and input."
            )

            GroupBox("Stream Target") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(coordinator.savedDevice?.name ?? coordinator.deviceName)
                            .font(.headline)
                        Text("Target: \(coordinator.wirelessTarget ?? "Unavailable")")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Launch & Verify scrcpy") {
                        Task { await runStepAction(.verifyScrcpy) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(coordinator.isBusy)
                }
                .padding(8)
            }
        }
    }

    private var verifyWirelessWithoutUSBView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "bolt.horizontal.circle",
                title: "Unplug USB Cable & Verify Wireless",
                subtitle: "Disconnect the USB cable now. TailDroid will confirm USB is gone and Tailscale ADB still responds."
            )

            GroupBox("Cable-Free Check") {
                HStack(spacing: 12) {
                    Image(systemName: coordinator.isUSBPresent ? "cable.connector" : "wifi")
                        .font(.title2)
                        .foregroundStyle(coordinator.isUSBPresent ? .orange : .green)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(coordinator.isUSBPresent ? "USB cable still detected" : "Ready to verify wireless ADB")
                            .font(.subheadline.weight(.medium))
                        Text("Target: \(coordinator.wirelessTarget ?? "Unavailable")")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(8)
            }
        }
    }

    private var completeView: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeaderCard(
                icon: "checkmark.circle.fill",
                title: "Device Paired & Ready",
                subtitle: "Your Android device is configured for remote Tailscale mirroring and file transfer."
            )

            if let device = coordinator.savedDevice {
                GroupBox("Pairing Summary") {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                        GridRow {
                            Text("Name:").foregroundStyle(.secondary)
                            Text(device.name).fontWeight(.medium)
                        }
                        GridRow {
                            Text("Model:").foregroundStyle(.secondary)
                            Text(device.model)
                        }
                        GridRow {
                            Text("Tailscale IP:").foregroundStyle(.secondary)
                            Text(device.tailscaleIP ?? "—").font(.body.monospaced())
                        }
                        GridRow {
                            Text("ADB Port:").foregroundStyle(.secondary)
                            Text("\(device.adbPort)").font(.body.monospaced())
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    // MARK: - Shared Components

    private var tailscalePeerPickerSection: some View {
        GroupBox("Tailscale Peers & Manual IP") {
            VStack(alignment: .leading, spacing: 10) {
                if coordinator.tailscalePeers.isEmpty {
                    Text("No Tailscale peers loaded yet. Click \"Check Tailscale\" or enter your Android device's Tailscale IP manually.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(coordinator.tailscalePeers) { peer in
                        let isSelected = coordinator.selectedTailscalePeer?.id == peer.id
                        Button {
                            coordinator.selectedTailscalePeer = peer
                            if let ip = peer.tailscaleIPs.first {
                                form.wirelessHost = ip
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                Circle()
                                    .fill(peer.online ? Color.green : Color.gray)
                                    .frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(peer.hostName)
                                        .font(.subheadline.weight(.medium))
                                    Text(peer.tailscaleIPs.first ?? "No IP")
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let os = peer.os {
                                    Text(os)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider()

                HStack {
                    TextField("Manual Tailscale IP (e.g. 100.64.0.12)", text: $form.manualTailscaleIP)
                        .textFieldStyle(.roundedBorder)
                    Button("Use Manual IP") {
                        applyManualTailscaleIP()
                    }
                    .disabled(form.manualTailscaleIP.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(8)
        }
    }

    private func stepHeaderCard(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
            Spacer()
            Button("Retry") {
                Task { await retryCurrentStep() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(coordinator.isBusy)
        }
        .padding(10)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.red.opacity(0.3), lineWidth: 1)
        )
    }

    private func authBadge(for state: ADBAuthState) -> some View {
        let color: Color = switch state {
        case .authorized: .green
        case .unauthorized: .orange
        case .offline: .red
        case .notFound: .gray
        }
        return Text(state.rawValue.uppercased())
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - Helpers

    private func stepTitle(_ step: SetupWizardStep) -> String {
        switch step {
        case .detectUSB: return "Detect USB Device"
        case .verifyAuthorization: return "Verify ADB Authorization"
        case .verifyTailscale: return "Verify Tailscale"
        case .wirelessPairing: return "Wireless Pairing"
        case .configureWirelessADB: return "Configure Wireless ADB"
        case .saveConfiguration: return "Save Configuration"
        case .verifyScrcpy: return "Verify scrcpy"
        case .verifyWirelessWithoutUSB: return "Verify Without USB"
        case .complete: return "Complete"
        }
    }

    private func generateNewPairingToken() {
        let code = String(format: "%06d", Int.random(in: 0...999_999))
        let secret = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        form.pairingToken = AnywherePairingToken(
            deviceID: UUID(),
            pairingCode: code,
            hmacSecret: secret,
            signallingURL: "https://relay.taildroid.app",
            hotspotSSID: nil,
            expiresAt: Date().addingTimeInterval(600)
        )
    }

    private func syncPortFieldsFromCoordinator() {
        let portString = String(coordinator.adbPort)
        form.tcpipPortText = portString
        form.wirelessADBPortText = portString
    }

    private func applyManualTailscaleIP() {
        let trimmed = form.manualTailscaleIP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let peer = TailscalePeer(
            id: "manual-\(trimmed)",
            hostName: trimmed,
            dnsName: "",
            tailscaleIPs: [trimmed],
            online: true,
            os: "android"
        )
        coordinator.selectedTailscalePeer = peer
        form.wirelessHost = trimmed
    }

    private func goBackOneStep() {
        let cases = SetupWizardStep.allCases
        guard activeStepIndex > 0 else { return }
        form.stepOverride = cases[activeStepIndex - 1]
    }

    private func runStepAction(_ step: SetupWizardStep) async {
        let ok: Bool
        switch step {
        case .detectUSB:
            ok = await coordinator.detectUSBDevice()
        case .verifyAuthorization:
            ok = await coordinator.verifyAuthorization()
        case .verifyTailscale:
            ok = await coordinator.verifyTailscale()
        case .wirelessPairing:
            ok = await runWirelessPairing()
        case .configureWirelessADB:
            let port = Int(form.wirelessADBPortText) ?? coordinator.adbPort
            ok = await coordinator.configureWirelessADB(port: port)
        case .saveConfiguration:
            ok = await coordinator.saveConfiguration(customName: coordinator.deviceName)
        case .verifyScrcpy:
            ok = await coordinator.verifyScrcpy()
        case .verifyWirelessWithoutUSB:
            ok = await coordinator.verifyWirelessWithoutUSB()
        case .complete:
            ok = await coordinator.completeSetup(connectInManager: true) != nil
        }
        if ok {
            form.stepOverride = nil
        }
    }

    @discardableResult
    private func runWirelessPairing() async -> Bool {
        let ok: Bool
        switch form.pairingMode {
        case .usbTCPIP:
            let port = Int(form.tcpipPortText) ?? 5555
            ok = await coordinator.pairViaTCPIP(port: port)
        case .wirelessCode:
            let host = form.wirelessHost.trimmingCharacters(in: .whitespacesAndNewlines)
            let pairingPort = Int(form.wirelessPairingPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let code = form.wirelessPairingCode.trimmingCharacters(in: .whitespacesAndNewlines)
            let connectPort = Int(form.wirelessADBPortText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 5555
            ok = await coordinator.pairViaWirelessCode(
                host: host,
                pairingPort: pairingPort,
                code: code,
                adbPort: connectPort
            )
        }
        if ok {
            form.stepOverride = nil
        }
        return ok
    }

    private func retryCurrentStep() async {
        await runStepAction(activeStep)
    }
}

@MainActor
private final class SetupWizardFormState: ObservableObject {
    @Published var stepOverride: SetupWizardStep?
    @Published var manualTailscaleIP: String = ""
    @Published var pairingMode: WirelessPairingMode = .usbTCPIP
    @Published var wirelessSubMode: WirelessPairingSubMode = .manualCode
    @Published var tcpipPortText: String = "5555"
    @Published var wirelessHost: String = ""
    @Published var wirelessPairingPortText: String = ""
    @Published var wirelessPairingCode: String = ""
    @Published var wirelessADBPortText: String = "5555"
    @Published var isAutoPolling: Bool = false
    @Published var provisioningMode: AnywhereProvisioningMode = .usbBootstrap
    @Published var pairingToken: AnywherePairingToken?
}

private enum WirelessPairingMode: String, CaseIterable, Identifiable {
    case usbTCPIP
    case wirelessCode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .usbTCPIP: return "USB TCP/IP (Recommended)"
        case .wirelessCode: return "Android 11+ Pairing Code"
        }
    }
}

private enum WirelessPairingSubMode: String, CaseIterable, Identifiable {
    case manualCode
    case qrCode

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manualCode: return "Manual Code"
        case .qrCode: return "Scan QR Code"
        }
    }
}
