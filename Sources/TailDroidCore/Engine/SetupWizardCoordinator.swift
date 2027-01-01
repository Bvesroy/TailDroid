import Combine
import Foundation

/// Drives the 9-step guided onboarding flow from USB detection through
/// wireless Tailscale ADB pairing, scrcpy verification, and cable-free validation.
@MainActor
public final class SetupWizardCoordinator: ObservableObject {
    @Published public private(set) var currentStep: SetupWizardStep = .detectUSB
    @Published public private(set) var isBusy: Bool = false
    @Published public private(set) var statusMessage: String = "Connect your Android device via USB and enable USB Debugging."
    @Published public private(set) var errorMessage: String?

    public func setFeedback(status: String? = nil, error: String? = nil) {
        if let status {
            statusMessage = status
        }
        errorMessage = error
    }

    @Published public private(set) var detectedUSBDevice: ADBDeviceInfo?
    @Published public private(set) var hardwareSerial: String?
    @Published public private(set) var deviceModel: String?
    @Published public var deviceName: String = ""

    @Published public private(set) var tailscalePeers: [TailscalePeer] = []
    @Published public var selectedTailscalePeer: TailscalePeer?
    @Published public var adbPort: Int = 5555
    @Published public var preferences: DisplayPreferences = .default
    @Published public var installCompanionFallback: Bool = false
    @Published public private(set) var wirelessTarget: String?
    @Published public private(set) var savedDevice: PairedDevice?
    @Published public private(set) var isUSBPresent: Bool = false
    @Published public private(set) var isPollingUSB: Bool = false
    @Published public private(set) var wirelessQRPayload: ADBWirelessQRPayload?
    @Published public private(set) var isListeningForQRPair: Bool = false
    @Published public private(set) var discoveredMdnsConnectEndpoints: [ADBMdnsService] = []

    private let adb: any ADBServicing
    private let tailscale: any TailscaleServicing
    private let scrcpy: any ScrcpyManaging
    private let store: any DeviceConfigStoring
    private weak var connectionManager: ConnectionManager?
    private let ipValidator: @Sendable (String) -> Bool

    private var pollingTask: Task<Void, Never>?
    private var qrPairingTask: Task<Void, Never>?

    public init(
        adb: any ADBServicing,
        tailscale: any TailscaleServicing,
        scrcpy: any ScrcpyManaging,
        store: any DeviceConfigStoring,
        connectionManager: ConnectionManager? = nil,
        ipValidator: (@Sendable (String) -> Bool)? = nil
    ) {
        self.adb = adb
        self.tailscale = tailscale
        self.scrcpy = scrcpy
        self.store = store
        self.connectionManager = connectionManager
        self.ipValidator = ipValidator ?? ConnectionManager.isAllowedPrivateOrTailscaleIP
    }

    deinit {
        pollingTask?.cancel()
        qrPairingTask?.cancel()
    }

    /// Resets the wizard back to step 1 (`detectUSB`).
    public func reset() {
        stopPolling()
        stopWirelessQRPairingSession()
        currentStep = .detectUSB
        isBusy = false
        statusMessage = "Connect your Android device via USB and enable USB Debugging."
        errorMessage = nil
        detectedUSBDevice = nil
        hardwareSerial = nil
        deviceModel = nil
        deviceName = ""
        tailscalePeers = []
        selectedTailscalePeer = nil
        adbPort = 5555
        preferences = .default
        installCompanionFallback = false
        wirelessTarget = nil
        savedDevice = nil
        isUSBPresent = false
        isPollingUSB = false
        wirelessQRPayload = nil
        isListeningForQRPair = false
        discoveredMdnsConnectEndpoints = []
    }

    /// Stops any active USB polling loop.
    public func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
        isPollingUSB = false
    }

    // MARK: - Step 1: detectUSB

    /// Polls `adb.listDevices()` until a USB device (`!isWireless`) is detected.
    public func startUSBPolling(interval: TimeInterval = 1.5) {
        if pollingTask != nil, isPollingUSB {
            return
        }
        stopPolling()
        isPollingUSB = true
        let intervalNs = UInt64(max(0.3, interval) * 1_000_000_000)
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if await self.detectUSBDevice(silent: true) {
                    break
                }
                try? await Task.sleep(nanoseconds: intervalNs)
            }
            if let self {
                self.isPollingUSB = false
            }
        }
    }

    @discardableResult
    public func detectUSBDevice(silent: Bool = false) async -> Bool {
        if !silent {
            isBusy = true
            errorMessage = nil
        }
        defer {
            if !silent {
                isBusy = false
            }
        }

        do {
            let devices = try await adb.listDevices()
            if let usb = devices.first(where: { !$0.isWireless }) {
                detectedUSBDevice = usb
                isUSBPresent = true
                errorMessage = nil
                stopPolling()
                statusMessage = "USB device detected (\(usb.serial))."
                currentStep = .verifyAuthorization
                return true
            }
            isUSBPresent = false
            statusMessage = "Waiting for USB Android device..."
            return false
        } catch is CancellationError {
            return false
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    /// Allows jumping directly to Wireless Debugging / Tailscale pairing without a USB cable.
    public func skipToWirelessPairing() {
        stopPolling()
        errorMessage = nil
        statusMessage = "Pair your Android device via Wireless Debugging QR code, pairing code, or mDNS."
        currentStep = .wirelessPairing
    }

    // MARK: - Step 2: verifyAuthorization

    @discardableResult
    public func verifyAuthorization() async -> Bool {
        guard let usb = detectedUSBDevice else {
            errorMessage = "No USB device detected yet."
            currentStep = .detectUSB
            return false
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            let devices = try await adb.listDevices()
            let current = devices.first(where: { $0.serial == usb.serial }) ?? usb
            detectedUSBDevice = current

            switch current.authState {
            case .authorized:
                let serialNo = try? await adb.getDeviceProperty(target: current.serial, property: "ro.serialno")
                let model = try? await adb.getDeviceProperty(target: current.serial, property: "ro.product.model")
                hardwareSerial = (serialNo?.isEmpty == false) ? serialNo : current.serial
                deviceModel = (model?.isEmpty == false) ? model : (current.model ?? "Android Device")
                if deviceName.isEmpty {
                    deviceName = deviceModel ?? current.serial
                }
                statusMessage = "USB debugging authorized for \(deviceName)."
                currentStep = .verifyTailscale
                return true

            case .unauthorized:
                statusMessage = "Device is unauthorized. Tap 'Allow' on the USB debugging prompt on your phone."
                errorMessage = TailDroidError.adbUnauthorized(serial: current.serial).localizedDescription
                return false

            case .offline:
                errorMessage = TailDroidError.adbDeviceOffline(serial: current.serial).localizedDescription
                return false

            case .notFound:
                isUSBPresent = false
                errorMessage = TailDroidError.adbDeviceNotFound(target: current.serial).localizedDescription
                currentStep = .detectUSB
                return false
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 3: verifyTailscale

    @discardableResult
    public func verifyTailscale() async -> Bool {
        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            let status = try await tailscale.getStatus()
            guard status.isRunning else {
                errorMessage = TailDroidError.tailscaleNotRunning(state: status.backendState).localizedDescription
                statusMessage = "Start Tailscale on this Mac and on your Android device."
                return false
            }

            let androidPeers = status.peers.filter { $0.os?.lowercased() == "android" }
            tailscalePeers = androidPeers.isEmpty ? status.peers : androidPeers

            if selectedTailscalePeer == nil {
                selectedTailscalePeer = tailscalePeers.first(where: \.online) ?? tailscalePeers.first
            }

            if tailscalePeers.isEmpty {
                errorMessage = "No Tailscale peers found. Ensure your Android device is signed in to the same Tailnet."
                return false
            }

            statusMessage = "Tailscale is running (\(tailscalePeers.count) peer(s) available)."
            currentStep = .wirelessPairing
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 4: wirelessPairing

    /// Enables TCP/IP ADB mode over the currently attached USB device (`adb tcpip <port>`).
    @discardableResult
    public func pairViaTCPIP(port: Int = 5555) async -> Bool {
        guard let usb = detectedUSBDevice else {
            errorMessage = "USB device is required for `adb tcpip`."
            return false
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            try await adb.enableTCPIP(serial: usb.serial, port: port)
            if installCompanionFallback {
                _ = await installAndGrantCompanionIfRequested(target: usb.serial)
            }
            adbPort = port
            statusMessage = "Enabled ADB over TCP/IP on port \(port)."
            currentStep = .configureWirelessADB
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Queries mDNS for `_adb-tls-connect._tcp` services on private LAN IPs.
    public func refreshMdnsEndpoints() async {
        do {
            let services = try await adb.listMdnsServices()
            discoveredMdnsConnectEndpoints = services.filter {
                $0.isTLSConnect && NetworkSecurityValidator.isPrivateLANIPv4($0.host)
            }
        } catch {
            discoveredMdnsConnectEndpoints = []
        }
    }

    /// Starts a 60-second QR code Wireless Debugging pairing session, polling mDNS for `_adb-tls-pairing._tcp`.
    public func startWirelessQRPairingSession() {
        stopWirelessQRPairingSession()
        let payload = ADBWirelessQRPayload.random()
        wirelessQRPayload = payload
        isListeningForQRPair = true
        errorMessage = nil
        statusMessage = "Scan the QR code in Android Wireless Debugging to pair."

        qrPairingTask = Task { [weak self] in
            guard let self else { return }
            let maxAttempts = 60
            for _ in 0..<maxAttempts {
                if Task.isCancelled { break }
                do {
                    let services = try await self.adb.listMdnsServices()
                    let pairingServices = services.filter { $0.isTLSPairing }
                    let matchedService = pairingServices.first(where: { $0.serviceName == payload.serviceName })
                        ?? (pairingServices.count == 1 ? pairingServices.first : nil)

                    if let svc = matchedService {
                        try await self.adb.pair(host: svc.host, port: svc.port, code: payload.password)
                        let postPairServices = (try? await self.adb.listMdnsServices()) ?? []
                        self.discoveredMdnsConnectEndpoints = postPairServices.filter {
                            $0.isTLSConnect && NetworkSecurityValidator.isPrivateLANIPv4($0.host)
                        }
                        if let connectSvc = postPairServices.first(where: { $0.isTLSConnect && $0.host == svc.host }) {
                            self.adbPort = connectSvc.port
                            self.wirelessTarget = "\(connectSvc.host):\(connectSvc.port)"
                        }
                        self.isListeningForQRPair = false
                        self.qrPairingTask = nil
                        self.statusMessage = "Wireless QR pairing succeeded."
                        self.currentStep = .configureWirelessADB
                        return
                    }
                } catch {
                    if !Task.isCancelled {
                        self.errorMessage = error.localizedDescription
                        self.isListeningForQRPair = false
                        self.qrPairingTask = nil
                    }
                    return
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }

            if !Task.isCancelled {
                self.isListeningForQRPair = false
                self.qrPairingTask = nil
                self.statusMessage = "QR pairing timed out. Regenerate the QR code or use Manual Code."
            }
        }
    }

    /// Cancels any active Wireless Debugging QR pairing polling task.
    public func stopWirelessQRPairingSession() {
        qrPairingTask?.cancel()
        qrPairingTask = nil
        isListeningForQRPair = false
    }

    /// Installs (if needed) and grants permissions to `com.taildroid.companion` only when
    /// `installCompanionFallback` is enabled. Never throws or blocks standard pairing;
    /// returns a non-fatal status note if installation was skipped or failed.
    private func installAndGrantCompanionIfRequested(target: String) async -> String? {
        guard installCompanionFallback else { return nil }

        let companionPackage = TailDroidAnywhereService.companionPackage
        let installedPackages = (try? await adb.listInstalledPackages(target: target)) ?? []

        if !installedPackages.contains(companionPackage) {
            let candidateURL = TailDroidAnywhereService.defaultCompanionAPKSearchPaths()
                .first { FileManager.default.fileExists(atPath: $0.path) }

            guard let apkURL = candidateURL else {
                return "Optional Companion APK not found — skipped"
            }

            do {
                try await adb.installAPK(target: target, apkURL: apkURL)
            } catch {
                return "Optional Companion install skipped (\(error.localizedDescription))"
            }
        }

        try? await adb.grantWriteSecureSettings(target: target, packageName: companionPackage)
        try? await adb.setWirelessDebuggingEnabled(target: target, enabled: true)
        return nil
    }

    /// Pairs using Android 11+ Wireless Debugging (`adb pair <host>:<pairingPort> <code>`).
    @discardableResult
    public func pairViaWirelessCode(
        host: String,
        pairingPort: Int,
        code: String,
        adbPort: Int = 5555
    ) async -> Bool {
        guard ipValidator(host) else {
            errorMessage = TailDroidError.invalidInput(
                field: "host",
                reason: "Refusing non-private/non-Tailscale IP '\(host)'."
            ).localizedDescription
            return false
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            try await adb.pair(host: host, port: pairingPort, code: code)
            self.adbPort = adbPort
            statusMessage = "Wireless pairing succeeded."
            currentStep = .configureWirelessADB
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 5: configureWirelessADB

    @discardableResult
    public func configureWirelessADB(port: Int? = nil) async -> Bool {
        guard let peer = selectedTailscalePeer else {
            errorMessage = "Select your Android device's Tailscale peer first."
            return false
        }
        guard let ip = peer.tailscaleIPs.first(where: { ipValidator($0) }) else {
            errorMessage = TailDroidError.invalidInput(
                field: "Tailscale IP",
                reason: "Peer '\(peer.hostName)' has no valid private/Tailscale IP."
            ).localizedDescription
            return false
        }

        let effectivePort = port ?? adbPort
        let target = "\(ip):\(effectivePort)"

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            try await adb.connect(host: ip, port: effectivePort)
            let authState = try await adb.getState(target: target)
            guard authState == .authorized else {
                throw TailDroidError.adbUnauthorized(serial: target)
            }

            if let expectedSerial = hardwareSerial,
               let reportedSerial = try? await adb.getDeviceProperty(target: target, property: "ro.serialno"),
               !reportedSerial.isEmpty,
               reportedSerial != expectedSerial {
                try? await adb.disconnect(target: target)
                throw TailDroidError.adbConnectionFailed(
                    target: target,
                    reason: "Connected peer serial '\(reportedSerial)' does not match USB serial '\(expectedSerial)'."
                )
            }

            adbPort = effectivePort
            wirelessTarget = target
            statusMessage = "Connected wirelessly via Tailscale (\(target))."
            currentStep = .saveConfiguration
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 6: saveConfiguration

    @discardableResult
    public func saveConfiguration(customName: String? = nil) async -> Bool {
        guard let peer = selectedTailscalePeer else {
            errorMessage = "No Tailscale peer selected."
            return false
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        let resolvedName = (customName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? customName!.trimmingCharacters(in: .whitespacesAndNewlines)
            : (deviceName.isEmpty ? (deviceModel ?? peer.hostName) : deviceName)

        let target = wirelessTarget
        let bootID = target != nil ? (try? await adb.getBootID(target: target!)) : nil
        let ip = peer.tailscaleIPs.first(where: { ipValidator($0) })

        let device = PairedDevice(
            serial: detectedUSBDevice?.serial ?? target ?? peer.hostName,
            hardwareSerial: hardwareSerial,
            name: resolvedName,
            model: deviceModel ?? "Android Device",
            tailscaleHostname: peer.hostName,
            tailscaleIP: ip,
            adbPort: adbPort,
            isPaired: true,
            autoConnect: true,
            pairedAt: Date(),
            lastConnectedAt: Date(),
            lastBootID: bootID,
            preferences: preferences
        )

        do {
            try store.upsertDevice(device)
            savedDevice = device
            statusMessage = "Saved configuration for \(device.name)."
            currentStep = .verifyScrcpy
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 7: verifyScrcpy

    @discardableResult
    public func verifyScrcpy() async -> Bool {
        guard let target = wirelessTarget else {
            errorMessage = "Wireless ADB target is not configured."
            return false
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            _ = try await scrcpy.launch(target: target, preferences: preferences, recordURL: nil)
            if scrcpy.isRunning(for: target) == nil {
                throw TailDroidError.scrcpyLaunchFailed(reason: "scrcpy exited immediately after launch.")
            }
            await scrcpy.stop(for: target)
            statusMessage = "scrcpy stream verified over Tailscale. Now unplug the USB cable."
            currentStep = .verifyWirelessWithoutUSB
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 8: verifyWirelessWithoutUSB

    @discardableResult
    public func verifyWirelessWithoutUSB() async -> Bool {
        guard let target = wirelessTarget else {
            errorMessage = "Wireless ADB target is not configured."
            return false
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        do {
            let devices = try await adb.listDevices()
            let usbStillPresent = devices.contains { !$0.isWireless }
            isUSBPresent = usbStillPresent

            if usbStillPresent {
                statusMessage = "USB cable is still connected. Unplug it, then tap Verify again."
                return false
            }

            let state = try await adb.getState(target: target)
            guard state == .authorized else {
                throw TailDroidError.adbDeviceNotFound(target: target)
            }

            statusMessage = "Wireless Tailscale ADB verified with USB disconnected."
            currentStep = .complete
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Step 9: complete

    @discardableResult
    public func completeSetup(connectInManager: Bool = true, connectInBackground: Bool = false) async -> PairedDevice? {
        guard var device = savedDevice else {
            errorMessage = "No saved device configuration to complete."
            return nil
        }

        isBusy = true
        defer { isBusy = false }
        errorMessage = nil

        device.isPaired = true
        do {
            var companionNote: String?
            if installCompanionFallback,
               let target = (isUSBPresent ? detectedUSBDevice?.serial : nil) ?? wirelessTarget ?? detectedUSBDevice?.serial {
                companionNote = await installAndGrantCompanionIfRequested(target: target)
            }
            if let connectionManager {
                try await connectionManager.registerPairedDevice(
                    device,
                    connectImmediately: connectInManager && !connectInBackground,
                    launchScrcpy: false
                )
                if connectInManager && connectInBackground {
                    let targetDeviceID = device.id
                    Task { @MainActor in
                        await connectionManager.connect(deviceID: targetDeviceID, launchScrcpy: false)
                    }
                }
            } else {
                try store.upsertDevice(device)
            }
            savedDevice = device
            currentStep = .complete
            if let companionNote {
                statusMessage = "\(device.name) is paired and ready. (\(companionNote))"
            } else {
                statusMessage = "\(device.name) is paired and ready."
            }
            return device
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}
