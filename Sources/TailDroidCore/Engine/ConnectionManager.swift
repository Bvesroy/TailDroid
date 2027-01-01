import Combine
import Foundation
import Network

/// Coordinates persistent, multi-device Android ADB/Tailscale/scrcpy connections,
/// periodic health checks, reboot detection, and backoff-governed reconnection.
@MainActor
public final class ConnectionManager: ObservableObject {
    @Published public private(set) var devices: [PairedDevice] = []
    @Published public private(set) var states: [UUID: DeviceConnectionState] = [:]
    @Published public private(set) var diagnostics: [UUID: DiagnosticSnapshot] = [:]
    @Published public private(set) var isTailscaleRunning: Bool = false
    @Published public private(set) var tailscalePeers: [TailscalePeer] = []

    public typealias EndpointProber = @Sendable ([(mode: ConnectionMode, ip: String, port: Int)]) async -> (
        reachable: [(mode: ConnectionMode, ip: String, port: Int)],
        unreachable: [(mode: ConnectionMode, ip: String, port: Int)]
    )

    private let adb: any ADBServicing
    private let tailscale: any TailscaleServicing
    private let scrcpy: any ScrcpyManaging
    private let store: any DeviceConfigStoring
    private let networkMonitor: any NetworkMonitoring
    private let backoffScheduler: BackoffScheduler
    private let healthCheckInterval: TimeInterval
    private let ipValidator: @Sendable (String) -> Bool
    private let beaconService: ADBBeaconService?
    private let companionBridge: CompanionBridgeService?
    private let endpointProber: EndpointProber?

    private var inFlightConnections: Set<UUID> = []
    private var activeTargets: [UUID: (mode: ConnectionMode, target: String)] = [:]
    private var connectedAt: [UUID: Date] = [:]
    private var consecutiveFailures: [UUID: Int] = [:]
    private var pausedForMaxAttempts: Set<UUID> = []
    private var hadWorkingWirelessSession: Set<UUID> = []
    private var lastErrors: [UUID: String] = [:]
    private var reconnectTasks: [UUID: Task<Void, Never>] = [:]
    private var healthCheckTask: Task<Void, Never>?
    private var isMonitoring = false

    public init(
        adb: any ADBServicing,
        tailscale: any TailscaleServicing,
        scrcpy: any ScrcpyManaging,
        store: any DeviceConfigStoring,
        networkMonitor: any NetworkMonitoring,
        backoffScheduler: BackoffScheduler = BackoffScheduler(),
        healthCheckInterval: TimeInterval = 15.0,
        ipValidator: (@Sendable (String) -> Bool)? = nil,
        beaconService: ADBBeaconService? = nil,
        companionBridge: CompanionBridgeService? = nil,
        endpointProber: EndpointProber? = nil
    ) {
        self.adb = adb
        self.tailscale = tailscale
        self.scrcpy = scrcpy
        self.store = store
        self.networkMonitor = networkMonitor
        self.backoffScheduler = backoffScheduler
        self.healthCheckInterval = max(1.0, healthCheckInterval)
        self.ipValidator = ipValidator ?? Self.isAllowedPrivateOrTailscaleIP
        self.beaconService = beaconService
        self.companionBridge = companionBridge
        self.endpointProber = endpointProber

        let loaded = (try? store.loadDevices()) ?? []
        self.devices = loaded
        for device in loaded {
            self.states[device.id] = .disconnected
        }
    }

    deinit {
        healthCheckTask?.cancel()
        for task in reconnectTasks.values {
            task.cancel()
        }
    }

    // MARK: - Monitoring Lifecycle

    /// Starts network path observation and periodic health checks.
    public func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        networkMonitor.onPathChange = { [weak self] isAvailable in
            Task { @MainActor [weak self] in
                await self?.handleNetworkChange(isAvailable: isAvailable)
            }
        }
        networkMonitor.start()

        let intervalNs = UInt64(healthCheckInterval * 1_000_000_000)
        healthCheckTask = Task { [weak self] in
            await self?.performHealthCheckCycle()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNs)
                guard !Task.isCancelled else { break }
                await self?.performHealthCheckCycle()
            }
        }
    }

    /// Stops network path observation, periodic health checks, and pending reconnect timers.
    public func stopMonitoring() {
        isMonitoring = false
        healthCheckTask?.cancel()
        healthCheckTask = nil

        for task in reconnectTasks.values {
            task.cancel()
        }
        reconnectTasks.removeAll()

        networkMonitor.onPathChange = nil
        networkMonitor.stop()
    }

    // MARK: - Device Registry

    /// Reloads paired devices from persistent storage, preserving states for existing IDs.
    public func reloadDevices() throws {
        let loaded = try store.loadDevices()
        devices = loaded
        let validIDs = Set(loaded.map(\.id))

        for device in loaded where states[device.id] == nil {
            states[device.id] = .disconnected
        }
        for existingID in states.keys where !validIDs.contains(existingID) {
            states.removeValue(forKey: existingID)
            diagnostics.removeValue(forKey: existingID)
            activeTargets.removeValue(forKey: existingID)
            connectedAt.removeValue(forKey: existingID)
            consecutiveFailures.removeValue(forKey: existingID)
            pausedForMaxAttempts.remove(existingID)
            hadWorkingWirelessSession.remove(existingID)
            lastErrors.removeValue(forKey: existingID)
            reconnectTasks[existingID]?.cancel()
            reconnectTasks.removeValue(forKey: existingID)
        }
    }

    /// Persists a newly paired or updated device and optionally initiates connection.
    public func registerPairedDevice(
        _ device: PairedDevice,
        connectImmediately: Bool = false,
        launchScrcpy: Bool = true
    ) async throws {
        try store.upsertDevice(device)
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        if states[device.id] == nil {
            states[device.id] = .disconnected
        }
        if connectImmediately {
            await connect(deviceID: device.id, launchScrcpy: launchScrcpy)
        }
    }

    // MARK: - Connection Management

    /// Connects to a paired Android device using priority:
    /// 1) Existing USB, 2) Local Wi-Fi, 3) Tailscale.
    public func connect(deviceID: UUID, launchScrcpy: Bool = true) async {
        guard let device = device(for: deviceID) else {
            states[deviceID] = .error(TailDroidError.deviceNotFound(id: deviceID).localizedDescription)
            return
        }

        guard !inFlightConnections.contains(deviceID) else { return }
        inFlightConnections.insert(deviceID)
        defer { inFlightConnections.remove(deviceID) }

        reconnectTasks[deviceID]?.cancel()
        reconnectTasks.removeValue(forKey: deviceID)
        pausedForMaxAttempts.remove(deviceID)

        states[deviceID] = .discovering

        let adbDevices = (try? await adb.listDevices()) ?? []
        let tsStatus = try? await tailscale.getStatus()
        if let tsStatus {
            isTailscaleRunning = tsStatus.isRunning
            tailscalePeers = tsStatus.peers
        }

        // 1. Priority: Existing USB connection
        if let usbMatch = await findMatchingUSBDevice(for: device, in: adbDevices) {
            if usbMatch.authState == .unauthorized {
                let message = TailDroidError.adbUnauthorized(serial: usbMatch.serial).localizedDescription
                lastErrors[deviceID] = message
                states[deviceID] = .error(message)
                updateDiagnostic(for: deviceID, mode: .usb, adbReachable: false, tailscaleLatencyMs: nil)
                return
            }

            if usbMatch.authState == .authorized {
                states[deviceID] = .connecting
                do {
                    try await finalizeConnection(
                        deviceID: deviceID,
                        mode: .usb,
                        target: usbMatch.serial,
                        launchScrcpy: launchScrcpy
                    )
                    return
                } catch {
                    lastErrors[deviceID] = error.localizedDescription
                }
            }
        }

        // 2. Priority: Local Wi-Fi & 3. Priority: Tailscale
        let beaconEndpoint = await beaconService?.latestEndpoint(for: device)
        let mdnsServices = (try? await adb.listMdnsServices()) ?? []

        let tailscaleAvailable = tsStatus?.isRunning != false
        let resolvedPeer: TailscalePeer? = tailscaleAvailable
            ? (try? await tailscale.resolvePeer(matching: device))
            : nil

        let includeARP = endpointProber == nil || (device.localWiFiIP?.isEmpty == false)
        var candidates = await gatherWirelessCandidates(
            for: device,
            adbDevices: adbDevices,
            mdnsServices: mdnsServices,
            beaconEndpoint: beaconEndpoint,
            resolvedPeer: resolvedPeer,
            tailscaleAvailable: tailscaleAvailable,
            includeARP: includeARP
        )

        let prober: EndpointProber = endpointProber ?? { endpoints in
            await ParallelEndpointProber.rankByReachability(endpoints)
        }

        var lastFailure: Error = TailDroidError.adbConnectionFailed(
            target: device.serial,
            reason: "Unable to reach device."
        )
        var sawConnectionRefused = false

        if !candidates.isEmpty {
            let ranked = await prober(candidates)
            let orderedCandidates = ranked.reachable.isEmpty ? candidates : ranked.reachable
            let result = await attemptCandidates(
                orderedCandidates,
                deviceID: deviceID,
                adbDevices: adbDevices,
                resolvedPeer: resolvedPeer,
                launchScrcpy: launchScrcpy
            )
            if result.connected {
                return
            }
            if let error = result.lastFailure {
                lastFailure = error
            }
            sawConnectionRefused = result.sawConnectionRefused
        }

        // Companion Bridge wake/fallback: if all ADB candidates fail (or none existed) and
        // Companion Bridge has an active session, request Wireless ADB activation once.
        if let companionBridge,
           await companionBridge.activeSession(for: device) != nil {
            _ = await companionBridge.sendEnableWirelessADB(to: device)
            try? await Task.sleep(nanoseconds: 1_000_000_000)

            let refreshedADBDevices = (try? await adb.listDevices()) ?? adbDevices
            let refreshedMdns = (try? await adb.listMdnsServices()) ?? []
            let refreshedBeacon = await beaconService?.latestEndpoint(for: device)

            let wakeCandidates = await gatherWirelessCandidates(
                for: device,
                adbDevices: refreshedADBDevices,
                mdnsServices: refreshedMdns,
                beaconEndpoint: refreshedBeacon,
                resolvedPeer: resolvedPeer,
                tailscaleAvailable: tailscaleAvailable,
                includeARP: false
            )

            if !wakeCandidates.isEmpty {
                candidates = wakeCandidates
                let rankedWake = await prober(wakeCandidates)
                let orderedWake = rankedWake.reachable.isEmpty ? wakeCandidates : rankedWake.reachable
                let wakeResult = await attemptCandidates(
                    orderedWake,
                    deviceID: deviceID,
                    adbDevices: refreshedADBDevices,
                    resolvedPeer: resolvedPeer,
                    launchScrcpy: launchScrcpy
                )
                if wakeResult.connected {
                    return
                }
                if let error = wakeResult.lastFailure {
                    lastFailure = error
                }
                sawConnectionRefused = sawConnectionRefused || wakeResult.sawConnectionRefused
            }
        }

        if candidates.isEmpty {
            let reason = tsStatus?.isRunning == false
                ? TailDroidError.tailscaleNotRunning(state: tsStatus?.backendState ?? "Stopped").localizedDescription
                : "No USB, Local Wi-Fi, or Tailscale target is available for \(device.name)."
            lastFailure = TailDroidError.adbConnectionFailed(target: device.serial, reason: reason)
        }

        await handleConnectionFailure(
            deviceID: deviceID,
            error: lastFailure,
            connectionRefused: sawConnectionRefused
        )
    }

    private func gatherWirelessCandidates(
        for device: PairedDevice,
        adbDevices: [ADBDeviceInfo],
        mdnsServices: [ADBMdnsService],
        beaconEndpoint: (localIP: String?, tailscaleIP: String?, adbPort: Int)?,
        resolvedPeer: TailscalePeer?,
        tailscaleAvailable: Bool,
        includeARP: Bool
    ) async -> [(mode: ConnectionMode, ip: String, port: Int)] {
        var candidates: [(mode: ConnectionMode, ip: String, port: Int)] = []

        if let localIP = device.localWiFiIP, !localIP.isEmpty {
            candidates.append((.localWiFi, localIP, device.adbPort))
        }
        if let beaconEndpoint,
           let beaconLocalIP = beaconEndpoint.localIP,
           !beaconLocalIP.isEmpty,
           !candidates.contains(where: { $0.ip == beaconLocalIP && $0.port == beaconEndpoint.adbPort }) {
            candidates.append((.localWiFi, beaconLocalIP, beaconEndpoint.adbPort))
        }
        // Always check active authorized wireless LAN ADB entries too in case the device
        // changed Wi-Fi subnets and `device.localWiFiIP` still holds a stale IP.
        for adbEntry in adbDevices where adbEntry.isWireless && adbEntry.authState == .authorized {
            let parts = adbEntry.serial.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2,
                  let port = Int(parts[1]),
                  NetworkSecurityValidator.isPrivateLANIPv4(parts[0])
            else { continue }
            let modelMatches = adbEntry.model == device.model || adbEntry.model == device.name
            let alreadyQueued = candidates.contains { $0.ip == parts[0] && $0.port == port }
            if modelMatches && !alreadyQueued {
                candidates.append((.localWiFi, parts[0], port))
            }
        }
        for svc in mdnsServices where svc.isTLSConnect && NetworkSecurityValidator.isPrivateLANIPv4(svc.host) {
            if !candidates.contains(where: { $0.ip == svc.host && $0.port == svc.port }) {
                candidates.append((.localWiFi, svc.host, svc.port))
            }
        }
        if includeARP {
            let arpNeighbors = await ParallelEndpointProber.discoverLANARPNeighbors()
            for arpIP in arpNeighbors.prefix(12) {
                if !candidates.contains(where: { $0.ip == arpIP && $0.port == device.adbPort }) {
                    candidates.append((.localWiFi, arpIP, device.adbPort))
                }
            }
        }

        if tailscaleAvailable {
            let tailscaleIP = resolvedPeer?.tailscaleIPs.first(where: { ipValidator($0) }) ?? device.tailscaleIP
            if let tailscaleIP, !tailscaleIP.isEmpty {
                candidates.append((.tailscale, tailscaleIP, device.adbPort))
            }
            if let beaconEndpoint,
               let tsIP = beaconEndpoint.tailscaleIP,
               !tsIP.isEmpty,
               !candidates.contains(where: { $0.ip == tsIP && $0.port == beaconEndpoint.adbPort }) {
                candidates.append((.tailscale, tsIP, beaconEndpoint.adbPort))
            }
        }

        return candidates
    }

    private func attemptCandidates(
        _ candidates: [(mode: ConnectionMode, ip: String, port: Int)],
        deviceID: UUID,
        adbDevices: [ADBDeviceInfo],
        resolvedPeer: TailscalePeer?,
        launchScrcpy: Bool
    ) async -> (connected: Bool, lastFailure: Error?, sawConnectionRefused: Bool) {
        var lastFailure: Error?
        var sawConnectionRefused = false

        for candidate in candidates {
            guard ipValidator(candidate.ip) else {
                lastFailure = TailDroidError.invalidInput(
                    field: "IP address",
                    reason: "Refusing non-private/non-Tailscale IP '\(candidate.ip)'."
                )
                continue
            }

            let target = "\(candidate.ip):\(candidate.port)"
            states[deviceID] = .connecting

            do {
                let existingMatch = adbDevices.first { $0.serial == target }
                if existingMatch?.authState == .unauthorized {
                    throw TailDroidError.adbUnauthorized(serial: target)
                }
                if existingMatch?.authState == .offline {
                    try? await adb.disconnect(target: target)
                }
                if existingMatch?.authState != .authorized {
                    try await adb.connect(host: candidate.ip, port: candidate.port)
                }

                try await finalizeConnection(
                    deviceID: deviceID,
                    mode: candidate.mode,
                    target: target,
                    resolvedPeer: candidate.mode == .tailscale ? resolvedPeer : nil,
                    resolvedIP: candidate.ip,
                    launchScrcpy: launchScrcpy
                )
                return (true, nil, sawConnectionRefused)
            } catch {
                lastFailure = error
                if Self.isConnectionRefusedError(error) {
                    sawConnectionRefused = true
                }
            }
        }

        return (false, lastFailure, sawConnectionRefused)
    }

    /// Disconnects scrcpy and wireless ADB for `deviceID`, transitioning to `.disconnected`.
    public func disconnect(deviceID: UUID) async {
        reconnectTasks[deviceID]?.cancel()
        reconnectTasks.removeValue(forKey: deviceID)
        pausedForMaxAttempts.remove(deviceID)
        consecutiveFailures[deviceID] = 0

        if let active = activeTargets.removeValue(forKey: deviceID) {
            await scrcpy.stop(for: active.target)
            if active.mode != .usb {
                try? await adb.disconnect(target: active.target)
            }
        }

        connectedAt.removeValue(forKey: deviceID)
        states[deviceID] = .disconnected
        updateDiagnostic(for: deviceID, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)
    }

    /// Launches `scrcpy` for an already-connected device, optionally recording to `recordURL`.
    public func openScreen(deviceID: UUID, recordURL: URL? = nil) async throws {
        guard let device = device(for: deviceID) else {
            throw TailDroidError.deviceNotFound(id: deviceID)
        }
        guard let active = activeTargets[deviceID] else {
            throw TailDroidError.adbDeviceNotFound(target: device.serial)
        }

        applyMacAudioRouting(for: device.preferences)
        _ = try await scrcpy.launch(
            target: active.target,
            preferences: device.preferences,
            recordURL: recordURL
        )
        updateDiagnostic(for: deviceID, mode: active.mode, adbReachable: true, tailscaleLatencyMs: nil)
    }

    /// Toggles `autoConnect` for `deviceID` and persists the change.
    public func toggleAutoConnect(deviceID: UUID) async {
        guard var device = device(for: deviceID) else { return }
        device.autoConnect.toggle()
        persistDevice(device)

        if !device.autoConnect {
            reconnectTasks[deviceID]?.cancel()
            reconnectTasks.removeValue(forKey: deviceID)
            if case .reconnecting = states[deviceID] {
                states[deviceID] = .disconnected
            }
        } else if states[deviceID] == .disconnected {
            await connect(deviceID: deviceID, launchScrcpy: false)
        }
    }

    /// Updates `DisplayPreferences` for `deviceID` and persists them.
    public func updatePreferences(deviceID: UUID, preferences: DisplayPreferences) async {
        guard var device = device(for: deviceID) else { return }
        let changed = device.preferences != preferences
        device.preferences = preferences
        persistDevice(device)

        if changed, let target = try? activeTarget(for: deviceID), scrcpy.isRunning(for: target) != nil {
            await scrcpy.stop(for: target)
            applyMacAudioRouting(for: preferences)
            if let pid = try? await scrcpy.launch(target: target, preferences: preferences, recordURL: nil) {
                if let diag = diagnostics[deviceID] {
                    diagnostics[deviceID] = DiagnosticSnapshot(
                        deviceID: diag.deviceID,
                        mode: diag.mode,
                        tailscaleOnline: diag.tailscaleOnline,
                        tailscaleLatencyMs: diag.tailscaleLatencyMs,
                        adbReachable: diag.adbReachable,
                        scrcpyRunning: true,
                        scrcpyPID: pid,
                        lastHealthCheck: diag.lastHealthCheck,
                        lastError: diag.lastError,
                        reconnectAttempts: diag.reconnectAttempts,
                        uptimeSeconds: diag.uptimeSeconds,
                        tailscalePath: diag.tailscalePath,
                        battery: diag.battery
                    )
                }
            }
        }
    }

    private func applyMacAudioRouting(for preferences: DisplayPreferences) {
        if let outputUID = preferences.preferredMacOutputUID, !outputUID.isEmpty {
            try? MacAudioRouter.setDefaultOutputDevice(uid: outputUID)
        }
        if let inputUID = preferences.preferredMacInputUID, !inputUID.isEmpty {
            try? MacAudioRouter.setDefaultInputDevice(uid: inputUID)
        }
    }

    /// Disconnects and permanently removes `deviceID` from persistent storage.
    public func revokePairing(deviceID: UUID) async throws {
        await disconnect(deviceID: deviceID)
        try store.removeDevice(id: deviceID)
        devices.removeAll { $0.id == deviceID }
        states.removeValue(forKey: deviceID)
        diagnostics.removeValue(forKey: deviceID)
        consecutiveFailures.removeValue(forKey: deviceID)
        pausedForMaxAttempts.remove(deviceID)
        hadWorkingWirelessSession.remove(deviceID)
        lastErrors.removeValue(forKey: deviceID)
    }

    // MARK: - Device Utilities

    public func pushFile(deviceID: UUID, localURL: URL, remotePath: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.pushFile(target: target, localURL: localURL, remotePath: remotePath)
    }

    public func pullFile(deviceID: UUID, remotePath: String, localURL: URL) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.pullFile(target: target, remotePath: remotePath, localURL: localURL)
    }

    public func openRemoteFile(deviceID: UUID, remotePath: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.openRemoteFile(target: target, remotePath: remotePath)
    }

    public func captureScreenshot(deviceID: UUID, outputURL: URL) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.captureScreenshot(target: target, outputURL: outputURL)
    }

    public func syncClipboardToDevice(deviceID: UUID, text: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.setClipboard(target: target, text: text)
    }

    public func pullClipboardFromDevice(deviceID: UUID) async throws -> String? {
        let target = try activeTarget(for: deviceID)
        return try await adb.getClipboard(target: target)
    }

    public func sendKeyEvent(deviceID: UUID, keyEvent: AndroidKeyEvent) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.sendKeyEvent(target: target, keyEvent: keyEvent)
    }

    public func setAutoRotation(deviceID: UUID, enabled: Bool) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.setAutoRotation(target: target, enabled: enabled)
    }

    public func installAPK(deviceID: UUID, apkURL: URL) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.installAPK(target: target, apkURL: apkURL)
    }

    /// Grants `WRITE_SECURE_SETTINGS` to the TailDroid Companion app and enables Wireless Debugging.
    public func grantCompanionAutoReconnect(
        deviceID: UUID,
        packageName: String = "com.taildroid.companion"
    ) async -> Bool {
        guard let target = activeTargets[deviceID]?.target else {
            return false
        }
        do {
            try await adb.grantWriteSecureSettings(target: target, packageName: packageName)
            try await adb.setWirelessDebuggingEnabled(target: target, enabled: true)
            return true
        } catch {
            return false
        }
    }

    public func restartADBServer() async throws {
        try await adb.restartADBServer()

        await scrcpy.stopAll()
        for task in reconnectTasks.values {
            task.cancel()
        }
        reconnectTasks.removeAll()
        activeTargets.removeAll()
        connectedAt.removeAll()
        consecutiveFailures.removeAll()
        pausedForMaxAttempts.removeAll()

        for device in devices {
            states[device.id] = .disconnected
            updateDiagnostic(for: device.id, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)
        }

        for device in devices where device.autoConnect {
            await connect(deviceID: device.id, launchScrcpy: false)
        }
    }

    public func fetchNotifications(deviceID: UUID) async throws -> [AndroidNotification] {
        let target = try activeTarget(for: deviceID)
        return try await adb.fetchNotifications(target: target)
    }

    public func listInstalledPackages(deviceID: UUID) async throws -> [String] {
        let target = try activeTarget(for: deviceID)
        return try await adb.listInstalledPackages(target: target)
    }

    public func launchApp(deviceID: UUID, packageName: String, launchScrcpy: Bool = true) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.launchApp(target: target, packageName: packageName)
        if launchScrcpy {
            do {
                try await openScreen(deviceID: deviceID)
            } catch TailDroidError.scrcpyAlreadyRunning {
                // Existing scrcpy window is already open for this target.
            }
        }
    }

    public func updatePinnedApps(deviceID: UUID, pinnedApps: [PinnedApp]) async {
        guard var device = device(for: deviceID) else { return }
        device.pinnedApps = pinnedApps
        persistDevice(device)
    }

    public func reversePort(deviceID: UUID, remotePort: Int, localPort: Int) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.reversePort(target: target, remotePort: remotePort, localPort: localPort)
    }

    public func removeReversePort(deviceID: UUID, remotePort: Int) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.removeReversePort(target: target, remotePort: remotePort)
    }

    public func startMicInjector(deviceID: UUID, dexURL: URL, port: Int) async throws -> Int32 {
        let target = try activeTarget(for: deviceID)
        return try await adb.startMicInjector(target: target, dexURL: dexURL, port: port)
    }

    public func stopMicInjector(pid: Int32) {
        adb.stopMicInjector(pid: pid)
    }

    public func placeCall(deviceID: UUID, phoneNumber: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.placeCall(target: target, phoneNumber: phoneNumber)
    }

    public func endCall(deviceID: UUID) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.endCall(target: target)
    }

    public func answerCall(deviceID: UUID) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.answerCall(target: target)
    }

    public func sendDTMF(deviceID: UUID, digit: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.sendDTMF(target: target, digit: digit)
    }

    public func fetchCallLog(deviceID: UUID, limit: Int = 20) async throws -> [CallLogEntry] {
        let target = try activeTarget(for: deviceID)
        return try await adb.fetchCallLog(target: target, limit: limit)
    }

    public func fetchContacts(deviceID: UUID, limit: Int = 50) async throws -> [AndroidContact] {
        let target = try activeTarget(for: deviceID)
        return try await adb.fetchContacts(target: target, limit: limit)
    }

    public func fetchCallState(deviceID: UUID) async throws -> IncomingCallState {
        let target = try activeTarget(for: deviceID)
        return try await adb.fetchCallState(target: target)
    }

    public func uninstallPackage(deviceID: UUID, packageName: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.uninstallPackage(target: target, packageName: packageName)
    }

    public func forceStopPackage(deviceID: UUID, packageName: String) async throws {
        let target = try activeTarget(for: deviceID)
        try await adb.forceStopPackage(target: target, packageName: packageName)
    }

    public func fetchLogcat(deviceID: UUID, lines: Int = 80) async throws -> String {
        let target = try activeTarget(for: deviceID)
        return try await adb.fetchLogcat(target: target, lines: lines)
    }

    public func launchVirtualApp(deviceID: UUID, packageName: String) async throws -> Int32 {
        let target = try activeTarget(for: deviceID)
        let prefs = device(for: deviceID)?.preferences ?? .default
        if let manager = scrcpy as? ScrcpyManager {
            return try manager.launchVirtualApp(target: target, packageName: packageName, preferences: prefs)
        }
        try await adb.launchApp(target: target, packageName: packageName)
        return 0
    }

    // MARK: - Network Change Handling

    /// Resets backoff counters when network connectivity returns and triggers intelligent
    /// reconnection for eligible `autoConnect` devices.
    public func handleNetworkChange(isAvailable: Bool) async {
        if !isAvailable {
            for task in reconnectTasks.values {
                task.cancel()
            }
            reconnectTasks.removeAll()
            return
        }

        consecutiveFailures.removeAll()
        pausedForMaxAttempts.removeAll()

        for device in devices where device.autoConnect {
            let currentState = states[device.id] ?? .disconnected
            switch currentState {
            case .connected, .rebootDetected, .debuggingDisabled:
                continue
            default:
                await connect(deviceID: device.id, launchScrcpy: false)
            }
        }
    }

    // MARK: - Health Checks & Reconnection Internals

    private func performHealthCheckCycle() async {
        if let status = try? await tailscale.getStatus() {
            isTailscaleRunning = status.isRunning
            tailscalePeers = status.peers
        } else {
            isTailscaleRunning = false
        }

        let adbDevices = (try? await adb.listDevices()) ?? []

        for device in devices {
            await refreshHealth(for: device.id, adbDevices: adbDevices)
        }
    }

    /// Refreshes connection health, battery/thermal telemetry, Tailscale path info,
    /// and performs seamless transport upgrades (USB > Local Wi-Fi > Tailscale).
    public func refreshHealth(for deviceID: UUID) async {
        await refreshHealth(for: deviceID, adbDevices: nil)
    }

    private func refreshHealth(for deviceID: UUID, adbDevices prefetchedADBDevices: [ADBDeviceInfo]?) async {
        guard let device = device(for: deviceID) else { return }
        let adbDevices: [ADBDeviceInfo]
        if let prefetchedADBDevices {
            adbDevices = prefetchedADBDevices
        } else {
            adbDevices = (try? await adb.listDevices()) ?? []
        }

        let currentState = states[deviceID] ?? .disconnected

        if case let .connected(mode, target) = currentState {
            if mode == .tailscale || mode == .localWiFi,
               let upgrade = await findHigherPriorityTransport(
                   for: device,
                   currentMode: mode,
                   adbDevices: adbDevices
               ) {
                let wasScrcpyRunning = scrcpy.isRunning(for: target) != nil
                if wasScrcpyRunning {
                    await scrcpy.stop(for: target)
                }
                if mode != .usb && upgrade.target != target {
                    try? await adb.disconnect(target: target)
                }

                activeTargets[deviceID] = (upgrade.mode, upgrade.target)
                states[deviceID] = .connected(mode: upgrade.mode, target: upgrade.target)

                if wasScrcpyRunning {
                    do {
                        _ = try await scrcpy.launch(
                            target: upgrade.target,
                            preferences: device.preferences,
                            recordURL: nil
                        )
                    } catch TailDroidError.scrcpyAlreadyRunning {
                        // Already running on upgraded target.
                    } catch {
                        lastErrors[deviceID] = error.localizedDescription
                    }
                }

                let battery = try? await adb.getBatteryInfo(target: upgrade.target)
                updateDiagnostic(
                    for: deviceID,
                    mode: upgrade.mode,
                    adbReachable: true,
                    tailscaleLatencyMs: nil,
                    tailscalePath: nil,
                    battery: battery
                )
                return
            }

            let isReachable = await verifyActiveConnection(
                deviceID: deviceID,
                mode: mode,
                target: target,
                adbDevices: adbDevices
            )

            var latencyMs: Double?
            var tailscalePath: TailscalePathType?
            var battery: DeviceBatteryInfo?

            if isReachable {
                battery = try? await adb.getBatteryInfo(target: target)
                if mode == .tailscale, let ip = Self.extractIP(fromTarget: target) ?? device.tailscaleIP {
                    if let pingResult = try? await tailscale.pingDetailed(ip: ip) {
                        latencyMs = pingResult.rttMs
                        tailscalePath = pingResult.pathType
                    } else {
                        let matchingPeer = tailscalePeers.first { $0.tailscaleIPs.contains(ip) }
                        tailscalePath = Self.derivePathType(from: matchingPeer)
                    }

                    // Auto-tune high-latency cellular/WAN Tailscale devices still on heavy default
                    // settings (1600p H.265 6-8 Mbps) to smooth 1080p60 H.264 3 Mbps.
                    if let rtt = latencyMs,
                       rtt >= 70,
                       device.preferences.maxSize == 1600,
                       device.preferences.videoCodec == .h265,
                       device.preferences.videoBitRateMbps >= 6 {
                        var smoothDevice = device
                        smoothDevice.preferences.apply(profile: .tailscaleSaver)
                        persistDevice(smoothDevice)
                    }
                }
            }

            updateDiagnostic(
                for: deviceID,
                mode: isReachable ? mode : .disconnected,
                adbReachable: isReachable,
                tailscaleLatencyMs: latencyMs,
                tailscalePath: tailscalePath,
                battery: battery
            )

            if !isReachable {
                await scrcpy.stop(for: target)
                activeTargets.removeValue(forKey: deviceID)
                connectedAt.removeValue(forKey: deviceID)

                if device.autoConnect {
                    await scheduleReconnect(for: deviceID)
                } else {
                    states[deviceID] = .disconnected
                }
            }
        } else if device.autoConnect,
                  !inFlightConnections.contains(deviceID) {
            let hasAuthorizedUSB = await findMatchingUSBDevice(for: device, in: adbDevices)?.authState == .authorized
            let hasAuthorizedWireless = hasMatchingAuthorizedWirelessDevice(for: device, in: adbDevices)
            // If a USB cable or authorized wireless ADB session is already present, recover immediately
            // even from pausedForMaxAttempts / rebootDetected / debuggingDisabled.
            if hasAuthorizedUSB || hasAuthorizedWireless {
                pausedForMaxAttempts.remove(deviceID)
                await connect(deviceID: deviceID, launchScrcpy: false)
            } else if !pausedForMaxAttempts.contains(deviceID),
                      currentState == .disconnected,
                      reconnectTasks[deviceID] == nil {
                await scheduleReconnect(for: deviceID)
            }
        }
    }

    private func hasMatchingAuthorizedWirelessDevice(
        for device: PairedDevice,
        in adbDevices: [ADBDeviceInfo]
    ) -> Bool {
        adbDevices.contains { entry in
            guard entry.isWireless, entry.authState == .authorized else { return false }
            let host = Self.extractIP(fromTarget: entry.serial)
            let matchesKnownIP = (host != nil) && (host == device.localWiFiIP || host == device.tailscaleIP)
            let matchesModel = entry.model == device.model || entry.model == device.name
            return matchesKnownIP || matchesModel
        }
    }

    private func findHigherPriorityTransport(
        for device: PairedDevice,
        currentMode: ConnectionMode,
        adbDevices: [ADBDeviceInfo]
    ) async -> (mode: ConnectionMode, target: String)? {
        if currentMode != .usb,
           let usbMatch = await findMatchingUSBDevice(for: device, in: adbDevices),
           usbMatch.authState == .authorized {
            return (.usb, usbMatch.serial)
        }

        if currentMode == .tailscale,
           let localIP = device.localWiFiIP,
           !localIP.isEmpty,
           ipValidator(localIP) {
            let localTarget = "\(localIP):\(device.adbPort)"
            let listed = adbDevices.first { $0.serial == localTarget }
            if listed?.authState == .authorized {
                return (.localWiFi, localTarget)
            }
            if listed == nil {
                do {
                    try await adb.connect(host: localIP, port: device.adbPort)
                    if try await adb.getState(target: localTarget) == .authorized {
                        return (.localWiFi, localTarget)
                    }
                } catch {
                    // Local Wi-Fi not reachable yet; stay on Tailscale.
                }
            }
        }

        return nil
    }

    private func verifyActiveConnection(
        deviceID: UUID,
        mode: ConnectionMode,
        target: String,
        adbDevices: [ADBDeviceInfo]
    ) async -> Bool {
        if let listed = adbDevices.first(where: { $0.serial == target }), listed.authState != .authorized {
            return false
        }

        guard let authState = try? await adb.getState(target: target), authState == .authorized else {
            return false
        }

        if var device = device(for: deviceID),
           let newBootID = try? await adb.getBootID(target: target),
           !newBootID.isEmpty {
            if let oldBootID = device.lastBootID, oldBootID != newBootID {
                device.lastBootID = newBootID
                persistDevice(device)
                lastErrors[deviceID] = "Device reboot detected (boot ID changed)."
            } else if device.lastBootID == nil {
                device.lastBootID = newBootID
                persistDevice(device)
            }
        }

        return true
    }

    private func finalizeConnection(
        deviceID: UUID,
        mode: ConnectionMode,
        target: String,
        resolvedPeer: TailscalePeer? = nil,
        resolvedIP: String? = nil,
        launchScrcpy: Bool
    ) async throws {
        guard var device = device(for: deviceID) else {
            throw TailDroidError.deviceNotFound(id: deviceID)
        }

        let authState = try await adb.getState(target: target)
        guard authState == .authorized else {
            if authState == .unauthorized {
                throw TailDroidError.adbUnauthorized(serial: target)
            }
            throw TailDroidError.adbDeviceOffline(serial: target)
        }

        // Validate device identity before marking connected.
        let reportedSerial = try? await adb.getDeviceProperty(target: target, property: "ro.serialno")
        let reportedModel = try? await adb.getDeviceProperty(target: target, property: "ro.product.model")

        if let expectedSerial = device.hardwareSerial ?? (!device.serial.contains(":") ? device.serial : nil),
           let reportedSerial, !reportedSerial.isEmpty,
           reportedSerial != expectedSerial {
            if mode != .usb {
                try? await adb.disconnect(target: target)
            }
            throw TailDroidError.adbConnectionFailed(
                target: target,
                reason: "Device identity mismatch: expected serial '\(expectedSerial)', got '\(reportedSerial)'."
            )
        }

        if let reportedModel, !reportedModel.isEmpty,
           !device.model.isEmpty,
           reportedModel != device.model,
           reportedSerial == nil {
            if mode != .usb {
                try? await adb.disconnect(target: target)
            }
            throw TailDroidError.adbConnectionFailed(
                target: target,
                reason: "Device model mismatch: expected '\(device.model)', got '\(reportedModel)'."
            )
        }

        // Check boot ID for reboot detection.
        let newBootID = try? await adb.getBootID(target: target)
        if let oldBootID = device.lastBootID, let newBootID, !newBootID.isEmpty, oldBootID != newBootID {
            lastErrors[deviceID] = "Device rebooted since last session (boot ID updated)."
        } else {
            lastErrors.removeValue(forKey: deviceID)
        }

        if let reportedSerial, !reportedSerial.isEmpty, device.hardwareSerial == nil {
            device.hardwareSerial = reportedSerial
        }
        if let newBootID, !newBootID.isEmpty {
            device.lastBootID = newBootID
        }
        if mode == .tailscale {
            if let resolvedIP {
                device.tailscaleIP = resolvedIP
            }
            if let host = resolvedPeer?.hostName, !host.isEmpty {
                device.tailscaleHostname = host
            }
        } else if mode == .localWiFi, let resolvedIP {
            device.localWiFiIP = resolvedIP
        }
        device.lastConnectedAt = Date()
        persistDevice(device)

        if mode != .usb {
            hadWorkingWirelessSession.insert(deviceID)
        }

        consecutiveFailures[deviceID] = 0
        pausedForMaxAttempts.remove(deviceID)
        activeTargets[deviceID] = (mode, target)
        connectedAt[deviceID] = Date()
        states[deviceID] = .connected(mode: mode, target: target)

        if launchScrcpy {
            applyMacAudioRouting(for: device.preferences)
            do {
                _ = try await scrcpy.launch(
                    target: target,
                    preferences: device.preferences,
                    recordURL: nil
                )
            } catch TailDroidError.scrcpyAlreadyRunning {
                // Existing scrcpy window is already active for this target.
            } catch {
                lastErrors[deviceID] = error.localizedDescription
            }
        }

        let battery = try? await adb.getBatteryInfo(target: target)
        var latencyMs: Double?
        var tailscalePath: TailscalePathType?
        if mode == .tailscale, let tsIP = resolvedIP ?? Self.extractIP(fromTarget: target) ?? device.tailscaleIP {
            if let pingResult = try? await tailscale.pingDetailed(ip: tsIP) {
                latencyMs = pingResult.rttMs
                tailscalePath = pingResult.pathType
            } else {
                tailscalePath = Self.derivePathType(from: resolvedPeer)
            }
        }

        updateDiagnostic(
            for: deviceID,
            mode: mode,
            adbReachable: true,
            tailscaleLatencyMs: latencyMs,
            tailscalePath: tailscalePath,
            battery: battery
        )
    }

    private func handleConnectionFailure(
        deviceID: UUID,
        error: Error,
        connectionRefused: Bool
    ) async {
        let device = device(for: deviceID)
        let bridgeOnline: Bool
        if let companionBridge, let device {
            bridgeOnline = await companionBridge.activeSession(for: device) != nil
        } else {
            bridgeOnline = false
        }
        let bridgeNote = bridgeOnline ? " Companion Bridge is online (non-ADB continuity ready)." : ""
        lastErrors[deviceID] = error.localizedDescription + bridgeNote

        let hadWirelessHistory = hadWorkingWirelessSession.contains(deviceID)
            || device?.lastConnectedAt != nil
            || device?.lastBootID != nil

        if connectionRefused, hadWirelessHistory {
            let instructions = Self.rebootRecoveryInstructions + bridgeNote
            lastErrors[deviceID] = instructions
            states[deviceID] = .rebootDetected(recoveryRequired: true)
            updateDiagnostic(for: deviceID, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)
            return
        }

        if let tdError = error as? TailDroidError, case let .wirelessDebuggingDisabled(instructions) = tdError {
            states[deviceID] = .debuggingDisabled(instructions: instructions + bridgeNote)
            updateDiagnostic(for: deviceID, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)
            return
        }

        if device?.autoConnect == true {
            await scheduleReconnect(for: deviceID)
        } else {
            states[deviceID] = .error(error.localizedDescription + bridgeNote)
            updateDiagnostic(for: deviceID, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)
        }
    }

    private func scheduleReconnect(for deviceID: UUID) async {
        let attempt = (consecutiveFailures[deviceID] ?? 0) + 1
        consecutiveFailures[deviceID] = attempt

        guard let nextDate = backoffScheduler.nextRetryDate(forAttempt: attempt) else {
            pausedForMaxAttempts.insert(deviceID)
            let message = "Paused automatic reconnection after \(backoffScheduler.maxConsecutiveAttempts) attempts. Trigger manually or wait for network change."
            lastErrors[deviceID] = message
            states[deviceID] = .error(message)
            updateDiagnostic(for: deviceID, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)
            return
        }

        states[deviceID] = .reconnecting(attempt: attempt, nextRetryAt: nextDate)
        updateDiagnostic(for: deviceID, mode: .disconnected, adbReachable: false, tailscaleLatencyMs: nil)

        let delaySeconds = max(0.0, nextDate.timeIntervalSinceNow)
        reconnectTasks[deviceID]?.cancel()
        reconnectTasks[deviceID] = Task { [weak self] in
            if delaySeconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            }
            guard !Task.isCancelled else { return }
            await self?.connect(deviceID: deviceID, launchScrcpy: false)
        }
    }

    // MARK: - Helpers

    private func device(for id: UUID) -> PairedDevice? {
        devices.first { $0.id == id }
    }

    private func persistDevice(_ device: PairedDevice) {
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        }
        try? store.upsertDevice(device)
    }

    private func activeTarget(for deviceID: UUID) throws -> String {
        guard let device = device(for: deviceID) else {
            throw TailDroidError.deviceNotFound(id: deviceID)
        }
        guard let active = activeTargets[deviceID] else {
            throw TailDroidError.adbDeviceNotFound(target: device.serial)
        }
        return active.target
    }

    private func findMatchingUSBDevice(
        for device: PairedDevice,
        in adbDevices: [ADBDeviceInfo]
    ) async -> ADBDeviceInfo? {
        let usbDevices = adbDevices.filter { !$0.isWireless }
        if let direct = usbDevices.first(where: {
            $0.serial == device.serial || ($0.serial == device.hardwareSerial)
        }) {
            return direct
        }

        for candidate in usbDevices where candidate.authState == .authorized {
            if let expected = device.hardwareSerial ?? (!device.serial.contains(":") ? device.serial : nil),
               let reported = try? await adb.getDeviceProperty(target: candidate.serial, property: "ro.serialno"),
               reported == expected {
                return candidate
            }
        }
        return nil
    }

    private func updateDiagnostic(
        for deviceID: UUID,
        mode: ConnectionMode,
        adbReachable: Bool,
        tailscaleLatencyMs: Double?,
        tailscalePath: TailscalePathType? = nil,
        battery: DeviceBatteryInfo? = nil
    ) {
        let activeTarget = activeTargets[deviceID]?.target
        let scrcpyPID = activeTarget.flatMap { scrcpy.isRunning(for: $0) }
        let uptime = connectedAt[deviceID].map { Date().timeIntervalSince($0) }

        diagnostics[deviceID] = DiagnosticSnapshot(
            deviceID: deviceID,
            mode: mode,
            tailscaleOnline: isTailscaleRunning,
            tailscaleLatencyMs: tailscaleLatencyMs,
            adbReachable: adbReachable,
            scrcpyRunning: scrcpyPID != nil,
            scrcpyPID: scrcpyPID,
            lastHealthCheck: Date(),
            lastError: lastErrors[deviceID],
            reconnectAttempts: consecutiveFailures[deviceID] ?? 0,
            uptimeSeconds: uptime,
            tailscalePath: tailscalePath,
            battery: battery
        )
    }

    private static func derivePathType(from peer: TailscalePeer?) -> TailscalePathType? {
        guard let peer else { return nil }
        if let curAddr = peer.curAddr, !curAddr.isEmpty {
            return .direct(endpoint: curAddr)
        }
        if let relay = peer.relay, !relay.isEmpty {
            return .derpRelay(region: relay)
        }
        return nil
    }

    private static let rebootRecoveryInstructions = """
        Wireless ADB connection was refused after a previous session. \
        Ordinary Android wireless ADB does not survive device reboots without USB or root access. \
        Connect your phone via USB to re-enable wireless debugging (`adb tcpip 5555`), \
        or re-enable Wireless Debugging in Developer Options and re-pair.
        """

    private static func isConnectionRefusedError(_ error: Error) -> Bool {
        let text = error.localizedDescription.lowercased()
        return text.contains("connection refused")
            || text.contains("econnrefused")
            || text.contains("actively refused")
    }

    private static func extractIP(fromTarget target: String) -> String? {
        if target.hasPrefix("["), let endBracket = target.firstIndex(of: "]") {
            return String(target[target.index(after: target.startIndex)..<endBracket])
        }
        let parts = target.split(separator: ":")
        return parts.first.map(String.init)
    }

    /// Validates that an IP address is within Tailscale CGNAT/ULA or private LAN ranges
    /// and rejects public internet IP addresses.
    nonisolated public static func isAllowedPrivateOrTailscaleIP(_ ip: String) -> Bool {
        if let ipv4 = IPv4Address(ip) {
            let octets = [UInt8](ipv4.rawValue)
            guard octets.count == 4 else { return false }
            let a = octets[0]
            let b = octets[1]

            // Tailscale CGNAT 100.64.0.0/10
            if a == 100 && (b >= 64 && b <= 127) { return true }
            // RFC 1918 private LANs
            if a == 10 { return true }
            if a == 172 && (b >= 16 && b <= 31) { return true }
            if a == 192 && b == 168 { return true }
            // Loopback / link-local
            if a == 127 { return true }
            if a == 169 && b == 254 { return true }
            return false
        }

        if let ipv6 = IPv6Address(ip) {
            let bytes = [UInt8](ipv6.rawValue)
            guard bytes.count == 16 else { return false }
            // Unique Local Address fc00::/7 (includes Tailscale fd7a:115c:a1e0::/48)
            if (bytes[0] & 0xfe) == 0xfc { return true }
            // Link-local fe80::/10
            if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return true }
            // Loopback ::1
            if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes.last == 1 { return true }
            return false
        }

        return false
    }
}
