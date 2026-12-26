import Darwin
import Foundation
import TailDroidCore

// MARK: - File Logger

private final class AgentLogger: @unchecked Sendable {
    enum Level: String {
        case info = "INFO"
        case warn = "WARN"
        case error = "ERROR"
    }

    private let lock = NSLock()
    private let logURL: URL
    private let maxFileSizeBytes: UInt64 = 5 * 1024 * 1024
    private let formatter: ISO8601DateFormatter
    private var fileHandle: FileHandle?

    init(logURL: URL? = nil) {
        let fm = FileManager.default
        let resolvedURL = logURL ?? fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/TailDroid", isDirectory: true)
            .appendingPathComponent("agent.log", isDirectory: false)
        self.logURL = resolvedURL

        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        self.formatter = fmt

        try? fm.createDirectory(
            at: resolvedURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if !fm.fileExists(atPath: resolvedURL.path) {
            fm.createFile(atPath: resolvedURL.path, contents: nil, attributes: [.posixPermissions: 0o644])
        }
        self.fileHandle = try? FileHandle(forWritingTo: resolvedURL)
        _ = try? self.fileHandle?.seekToEnd()
    }

    deinit {
        try? fileHandle?.close()
    }

    func log(_ level: Level, _ message: String) {
        let timestamp = formatter.string(from: Date())
        let line = "[\(timestamp)] [\(level.rawValue)] \(message)\n"

        lock.lock()
        defer { lock.unlock() }

        rotateIfNeededUnlocked()
        if let data = line.data(using: .utf8) {
            if fileHandle == nil {
                FileManager.default.createFile(
                    atPath: logURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: 0o644]
                )
                fileHandle = try? FileHandle(forWritingTo: logURL)
                _ = try? fileHandle?.seekToEnd()
            }
            try? fileHandle?.write(contentsOf: data)
        }
    }

    private func rotateIfNeededUnlocked() {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
              let size = attrs[.size] as? UInt64,
              size >= maxFileSizeBytes else {
            return
        }

        try? fileHandle?.close()
        fileHandle = nil

        let rotatedURL = logURL.deletingLastPathComponent().appendingPathComponent("agent.log.1")
        try? FileManager.default.removeItem(at: rotatedURL)
        try? FileManager.default.moveItem(at: logURL, to: rotatedURL)
        FileManager.default.createFile(
            atPath: logURL.path,
            contents: nil,
            attributes: [.posixPermissions: 0o644]
        )
        fileHandle = try? FileHandle(forWritingTo: logURL)
    }
}

// MARK: - Single-Instance Lock

private final class InstanceLock {
    private var fd: Int32 = -1
    private let lockURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("TailDroid", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.lockURL = dir.appendingPathComponent("agent.lock", isDirectory: false)
    }

    func acquire() -> Bool {
        let opened = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard opened >= 0 else { return false }
        if flock(opened, LOCK_EX | LOCK_NB) != 0 {
            close(opened)
            return false
        }
        fd = opened
        let pidString = "\(getpid())\n"
        _ = ftruncate(fd, 0)
        _ = pidString.withCString { ptr in
            write(fd, ptr, strlen(ptr))
        }
        return true
    }

    func release() {
        if fd >= 0 {
            flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }
    }

    deinit {
        release()
    }
}

// MARK: - Wakeup Signal

private final class WakeupSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var pendingSignal = false

    func signal() {
        lock.lock()
        if let cont = continuation {
            continuation = nil
            lock.unlock()
            cont.resume()
        } else {
            pendingSignal = true
            lock.unlock()
        }
    }

    func wait(seconds: TimeInterval) async {
        let sleeper = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000))
            self.signal()
        }

        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                lock.lock()
                if pendingSignal || Task.isCancelled {
                    pendingSignal = false
                    lock.unlock()
                    cont.resume()
                } else {
                    continuation = cont
                    lock.unlock()
                }
            }
        } onCancel: {
            sleeper.cancel()
            self.signal()
        }

        sleeper.cancel()
    }
}

// MARK: - Background Agent Service

private actor AgentService {
    private struct BackoffState {
        var failures: Int = 0
        var nextRetryAt: Date = .distantPast
        var lastWarmCheckAt: Date = .distantPast
        var isPaused: Bool = false
    }

    private let logger: AgentLogger
    private let configStore: EncryptedConfigStore
    private let adbClient: ADBClient
    private let tailscaleClient: TailscaleClient
    private let networkMonitor: NetworkMonitor
    private let priorityResolver = ConnectionPriorityResolver()
    private let identityValidator = DeviceIdentityValidator()
    private let wakeup = WakeupSignal()
    private let maxConsecutiveAttempts = 10

    private var backoffByDevice: [UUID: BackoffState] = [:]
    private var lastNetworkAvailable: Bool?
    private var lastMissingToolsLogAt: Date = .distantPast

    init(logger: AgentLogger) {
        self.logger = logger
        self.configStore = EncryptedConfigStore()
        let runner = ProcessRunner()
        self.adbClient = ADBClient(processRunner: runner)
        self.tailscaleClient = TailscaleClient(processRunner: runner)
        self.networkMonitor = NetworkMonitor()
    }

    func run() async {
        logger.log(.info, "TailDroidAgent starting (pid=\(getpid()))")

        networkMonitor.onPathChange = { [weak self] isAvailable in
            guard let self else { return }
            Task {
                await self.handleNetworkChange(isAvailable: isAvailable)
            }
        }
        networkMonitor.start()

        // Allow NWPathMonitor a brief moment to emit initial path status.
        try? await Task.sleep(nanoseconds: 500_000_000)

        while !Task.isCancelled {
            await reconcileOnce()
            if Task.isCancelled { break }
            await wakeup.wait(seconds: 30)
        }

        networkMonitor.stop()
        logger.log(.info, "TailDroidAgent stopped cleanly")
    }

    func requestWakeup() {
        wakeup.signal()
    }

    private func handleNetworkChange(isAvailable: Bool) {
        if lastNetworkAvailable != isAvailable {
            logger.log(.info, "Network availability changed: \(isAvailable ? "online" : "offline")")
            lastNetworkAvailable = isAvailable
        }
        if isAvailable {
            // Reset backoff and any max-attempt pause on network recovery so devices reconnect promptly.
            for id in backoffByDevice.keys {
                backoffByDevice[id]?.failures = 0
                backoffByDevice[id]?.nextRetryAt = .distantPast
                backoffByDevice[id]?.isPaused = false
            }
            wakeup.signal()
        }
    }

    private func reconcileOnce() async {
        guard networkMonitor.isNetworkAvailable else {
            return
        }

        let devices: [PairedDevice]
        do {
            devices = try configStore.loadDevices().filter { $0.isPaired && $0.autoConnect }
        } catch {
            logger.log(.error, "Failed to load paired devices: \(error.localizedDescription)")
            return
        }

        guard !devices.isEmpty else {
            return
        }

        let adbDevices: [ADBDeviceInfo]
        do {
            adbDevices = try await adbClient.listDevices()
        } catch {
            if Date().timeIntervalSince(lastMissingToolsLogAt) > 300 {
                logger.log(.warn, "ADB unavailable during reconciliation: \(error.localizedDescription)")
                lastMissingToolsLogAt = Date()
            }
            return
        }

        let tailscaleStatus = try? await tailscaleClient.getStatus()

        for device in devices {
            if Task.isCancelled { break }
            await reconcileDevice(device, adbDevices: adbDevices, tailscaleStatus: tailscaleStatus)
        }
    }

    private func reconcileDevice(
        _ device: PairedDevice,
        adbDevices: [ADBDeviceInfo],
        tailscaleStatus: TailscaleStatus?
    ) async {
        let resolvedPeer = resolveTailscalePeer(for: device, status: tailscaleStatus)
        let candidates = priorityResolver.resolveCandidates(
            for: device,
            adbDevices: adbDevices,
            tailscalePeer: resolvedPeer,
            isLocalWiFiReachable: true
        )

        // Check if any wireless candidate is already connected and authorized.
        let wirelessCandidates = candidates.filter { $0.mode == .localWiFi || $0.mode == .tailscale }
        for candidate in wirelessCandidates {
            if let existing = adbDevices.first(where: { $0.serial == candidate.target && $0.authState == .authorized }) {
                var state = backoffByDevice[device.id] ?? BackoffState()
                state.failures = 0
                state.nextRetryAt = .distantPast

                // Keep wireless ADB connection warm at a gentle 60s interval.
                if Date().timeIntervalSince(state.lastWarmCheckAt) >= 60 {
                    state.lastWarmCheckAt = Date()
                    _ = try? await adbClient.getState(target: existing.serial)
                }
                backoffByDevice[device.id] = state
                return
            }
        }

        var state = backoffByDevice[device.id] ?? BackoffState()
        guard !state.isPaused else {
            return
        }
        let now = Date()
        guard now >= state.nextRetryAt else {
            return
        }

        guard !wirelessCandidates.isEmpty else {
            return
        }

        var connected = false
        for candidate in wirelessCandidates {
            do {
                try NetworkSecurityValidator.validateRemoteADBHost(candidate.host, mode: candidate.mode)
                let port = candidate.port ?? device.adbPort
                try await adbClient.connect(host: candidate.host, port: port)

                let identityValid = try await identityValidator.validateIdentity(
                    target: candidate.target,
                    expectedDevice: device,
                    adb: adbClient
                )
                guard identityValid else {
                    try? await adbClient.disconnect(target: candidate.target)
                    logger.log(.error, "Identity mismatch for '\(device.name)' at \(candidate.target); disconnected.")
                    continue
                }

                logger.log(.info, "Connected wireless ADB for '\(device.name)' via \(candidate.mode.displayName) (\(candidate.target))")
                state.failures = 0
                state.nextRetryAt = .distantPast
                state.lastWarmCheckAt = Date()
                state.isPaused = false
                backoffByDevice[device.id] = state
                connected = true
                break
            } catch {
                try? await adbClient.disconnect(target: candidate.target)
                logger.log(.warn, "Connect attempt failed for '\(device.name)' (\(candidate.target)): \(error.localizedDescription)")
            }
        }

        if !connected {
            state.failures += 1
            if state.failures >= maxConsecutiveAttempts {
                state.isPaused = true
                state.nextRetryAt = .distantFuture
                backoffByDevice[device.id] = state
                logger.log(.warn, "Pausing auto-reconnect for '\(device.name)' after \(state.failures) consecutive failures until network change.")
            } else {
                let exponent = min(state.failures - 1, 5)
                let delaySeconds = min(300.0, 10.0 * pow(2.0, Double(exponent)))
                state.nextRetryAt = Date().addingTimeInterval(delaySeconds)
                backoffByDevice[device.id] = state
                logger.log(.info, "Backing off '\(device.name)' for \(Int(delaySeconds))s (attempt \(state.failures)/\(maxConsecutiveAttempts))")
            }
        }
    }

    private func resolveTailscalePeer(for device: PairedDevice, status: TailscaleStatus?) -> TailscalePeer? {
        guard let status, status.isRunning else { return nil }
        return status.peers.first { peer in
            if let hostname = device.tailscaleHostname, !hostname.isEmpty {
                if peer.hostName.caseInsensitiveCompare(hostname) == .orderedSame
                    || peer.dnsName.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                        .caseInsensitiveCompare(hostname.trimmingCharacters(in: CharacterSet(charactersIn: "."))) == .orderedSame {
                    return true
                }
            }
            if let ip = device.tailscaleIP, peer.tailscaleIPs.contains(ip) {
                return true
            }
            return false
        }
    }
}

// MARK: - Entry Point

private let logger = AgentLogger()
private let instanceLock = InstanceLock()

guard instanceLock.acquire() else {
    logger.log(.warn, "Another TailDroidAgent instance is already running; exiting.")
    exit(0)
}

signal(SIGTERM, SIG_IGN)
signal(SIGINT, SIG_IGN)

private let service = AgentService(logger: logger)

private let mainTask = Task {
    await service.run()
    instanceLock.release()
    exit(0)
}

private let termSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termSource.setEventHandler {
    logger.log(.info, "Received SIGTERM; shutting down.")
    mainTask.cancel()
}
termSource.resume()

private let intSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
intSource.setEventHandler {
    logger.log(.info, "Received SIGINT; shutting down.")
    mainTask.cancel()
}
intSource.resume()

dispatchMain()
