import Foundation
@testable import TailDroidCore

/// Thread-safe mock implementation of `ProcessRunning` for deterministic testing.
final class MockProcessRunner: ProcessRunning, @unchecked Sendable {
    struct RunCall: Equatable, Sendable {
        let executable: String
        let arguments: [String]
        let timeout: TimeInterval
    }

    struct SpawnCall: Equatable, Sendable {
        let executable: String
        let arguments: [String]
    }

    private let lock = NSLock()
    private var _runCalls: [RunCall] = []
    private var _spawnCalls: [SpawnCall] = []
    private var _terminatedPIDs: [Int32] = []
    private var _runningPIDs: Set<Int32> = []
    private var _nextPID: Int32 = 1000
    private var _runHandler: (@Sendable (String, [String], TimeInterval) throws -> ProcessResult)?
    private var _spawnHandler: (@Sendable (String, [String]) throws -> Int32)?

    var runCalls: [RunCall] {
        lock.withLock { _runCalls }
    }

    var spawnCalls: [SpawnCall] {
        lock.withLock { _spawnCalls }
    }

    var terminatedPIDs: [Int32] {
        lock.withLock { _terminatedPIDs }
    }

    func setRunHandler(_ handler: (@Sendable (String, [String], TimeInterval) throws -> ProcessResult)?) {
        lock.withLock { _runHandler = handler }
    }

    func setSpawnHandler(_ handler: (@Sendable (String, [String]) throws -> Int32)?) {
        lock.withLock { _spawnHandler = handler }
    }

    func setProcessRunning(_ running: Bool, pid: Int32) {
        lock.withLock {
            if running {
                _runningPIDs.insert(pid)
            } else {
                _runningPIDs.remove(pid)
            }
        }
    }

    func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> ProcessResult {
        let handler = lock.withLock { () -> (@Sendable (String, [String], TimeInterval) throws -> ProcessResult)? in
            _runCalls.append(RunCall(executable: executable, arguments: arguments, timeout: timeout))
            return _runHandler
        }
        if let handler {
            return try handler(executable, arguments, timeout)
        }
        return ProcessResult(exitCode: 0, stdout: "", stderr: "")
    }

    func spawn(executable: String, arguments: [String]) throws -> Int32 {
        let (handler, allocatedPID) = lock.withLock { () -> ((@Sendable (String, [String]) throws -> Int32)?, Int32) in
            _spawnCalls.append(SpawnCall(executable: executable, arguments: arguments))
            let pid = _nextPID
            _nextPID += 1
            return (_spawnHandler, pid)
        }
        if let handler {
            let pid = try handler(executable, arguments)
            lock.withLock { _ = _runningPIDs.insert(pid) }
            return pid
        }
        lock.withLock { _ = _runningPIDs.insert(allocatedPID) }
        return allocatedPID
    }

    func isProcessRunning(pid: Int32) -> Bool {
        lock.withLock { _runningPIDs.contains(pid) }
    }

    func terminateProcess(pid: Int32) {
        lock.withLock {
            _terminatedPIDs.append(pid)
            _runningPIDs.remove(pid)
        }
    }
}

/// Thread-safe mock implementation of `ADBServicing` for deterministic testing.
final class MockADBService: ADBServicing, @unchecked Sendable {
    struct PairCall: Equatable, Sendable {
        let host: String
        let port: Int
        let code: String
    }

    struct EnableTCPIPCall: Equatable, Sendable {
        let serial: String
        let port: Int
    }

    struct ConnectCall: Equatable, Sendable {
        let host: String
        let port: Int
    }

    struct PropertyCall: Equatable, Sendable {
        let target: String
        let property: String
    }

    struct FileTransferCall: Equatable, Sendable {
        let target: String
        let localURL: URL
        let remotePath: String
    }

    struct KeyEventCall: Equatable, Sendable {
        let target: String
        let keyEvent: AndroidKeyEvent
    }

    struct AutoRotationCall: Equatable, Sendable {
        let target: String
        let enabled: Bool
    }

    struct InstallAPKCall: Equatable, Sendable {
        let target: String
        let apkURL: URL
    }

    struct LaunchAppCall: Equatable, Sendable {
        let target: String
        let packageName: String
    }

    private let lock = NSLock()
    private var _devices: [ADBDeviceInfo] = []
    private var _authStates: [String: ADBAuthState] = [:]
    private var _properties: [String: [String: String]] = [:]
    private var _bootIDs: [String: String] = [:]
    private var _clipboards: [String: String] = [:]

    private var _listDevicesError: Error?
    private var _pairError: Error?
    private var _enableTCPIPError: Error?
    private var _connectErrors: [String: Error] = [:]
    private var _defaultConnectError: Error?
    private var _connectDelayNanoseconds: UInt64 = 0
    private var _addWirelessDeviceOnConnect: Bool = true

    private var _listDevicesCalls: Int = 0
    private var _pairCalls: [PairCall] = []
    private var _enableTCPIPCalls: [EnableTCPIPCall] = []
    private var _connectCalls: [ConnectCall] = []
    private var _disconnectCalls: [String] = []
    private var _getStateCalls: [String] = []
    private var _getPropertyCalls: [PropertyCall] = []
    private var _getBootIDCalls: [String] = []
    private var _pushCalls: [FileTransferCall] = []
    private var _pullCalls: [FileTransferCall] = []
    private var _screenshotCalls: [(target: String, outputURL: URL)] = []
    private var _keyEventCalls: [KeyEventCall] = []
    private var _autoRotationCalls: [AutoRotationCall] = []
    private var _installAPKCalls: [InstallAPKCall] = []
    private var _restartADBServerCalls: Int = 0
    private var _installAPKError: Error?
    private var _restartADBServerError: Error?
    private var _batteryInfoByTarget: [String: DeviceBatteryInfo] = [:]
    private var _getBatteryInfoCalls: [String] = []
    private var _notificationsByTarget: [String: [AndroidNotification]] = [:]
    private var _installedPackagesByTarget: [String: [String]] = [:]
    private var _fetchNotificationsCalls: [String] = []
    private var _listInstalledPackagesCalls: [String] = []
    private var _launchAppCalls: [LaunchAppCall] = []

    var listDevicesCalls: Int { lock.withLock { _listDevicesCalls } }
    var pairCalls: [PairCall] { lock.withLock { _pairCalls } }
    var enableTCPIPCalls: [EnableTCPIPCall] { lock.withLock { _enableTCPIPCalls } }
    var connectCalls: [ConnectCall] { lock.withLock { _connectCalls } }
    var disconnectCalls: [String] { lock.withLock { _disconnectCalls } }
    var getStateCalls: [String] { lock.withLock { _getStateCalls } }
    var getPropertyCalls: [PropertyCall] { lock.withLock { _getPropertyCalls } }
    var getBootIDCalls: [String] { lock.withLock { _getBootIDCalls } }
    var pushCalls: [FileTransferCall] { lock.withLock { _pushCalls } }
    var pullCalls: [FileTransferCall] { lock.withLock { _pullCalls } }
    var keyEventCalls: [KeyEventCall] { lock.withLock { _keyEventCalls } }
    var autoRotationCalls: [AutoRotationCall] { lock.withLock { _autoRotationCalls } }
    var installAPKCalls: [InstallAPKCall] { lock.withLock { _installAPKCalls } }
    var restartADBServerCalls: Int { lock.withLock { _restartADBServerCalls } }
    var getBatteryInfoCalls: [String] { lock.withLock { _getBatteryInfoCalls } }
    var fetchNotificationsCalls: [String] { lock.withLock { _fetchNotificationsCalls } }
    var listInstalledPackagesCalls: [String] { lock.withLock { _listInstalledPackagesCalls } }
    var launchAppCalls: [LaunchAppCall] { lock.withLock { _launchAppCalls } }

    func setDevices(_ devices: [ADBDeviceInfo]) {
        lock.withLock { _devices = devices }
    }

    func setAuthState(_ state: ADBAuthState, for target: String) {
        lock.withLock { _authStates[target] = state }
    }

    func setProperty(_ value: String?, for target: String, property: String) {
        lock.withLock {
            var props = _properties[target] ?? [:]
            props[property] = value
            _properties[target] = props
        }
    }

    func setBootID(_ bootID: String?, for target: String) {
        lock.withLock { _bootIDs[target] = bootID }
    }

    func setListDevicesError(_ error: Error?) {
        lock.withLock { _listDevicesError = error }
    }

    func setPairError(_ error: Error?) {
        lock.withLock { _pairError = error }
    }

    func setEnableTCPIPError(_ error: Error?) {
        lock.withLock { _enableTCPIPError = error }
    }

    func setConnectError(_ error: Error?, for target: String? = nil) {
        lock.withLock {
            if let target {
                _connectErrors[target] = error
            } else {
                _defaultConnectError = error
            }
        }
    }

    func setConnectDelayNanoseconds(_ nanoseconds: UInt64) {
        lock.withLock { _connectDelayNanoseconds = nanoseconds }
    }

    func setAddWirelessDeviceOnConnect(_ enabled: Bool) {
        lock.withLock { _addWirelessDeviceOnConnect = enabled }
    }

    func setInstallAPKError(_ error: Error?) {
        lock.withLock { _installAPKError = error }
    }

    func setRestartADBServerError(_ error: Error?) {
        lock.withLock { _restartADBServerError = error }
    }

    func setBatteryInfo(_ info: DeviceBatteryInfo?, for target: String) {
        lock.withLock { _batteryInfoByTarget[target] = info }
    }

    func setNotifications(_ notifications: [AndroidNotification], for target: String) {
        lock.withLock { _notificationsByTarget[target] = notifications }
    }

    func setInstalledPackages(_ packages: [String], for target: String) {
        lock.withLock { _installedPackagesByTarget[target] = packages }
    }

    func listDevices() async throws -> [ADBDeviceInfo] {
        try lock.withLock {
            _listDevicesCalls += 1
            if let error = _listDevicesError {
                throw error
            }
            return _devices
        }
    }

    func checkAuthState(target: String) async throws -> ADBAuthState {
        try await getState(target: target)
    }

    func pair(host: String, port: Int, code: String) async throws {
        try lock.withLock {
            _pairCalls.append(PairCall(host: host, port: port, code: code))
            if let error = _pairError {
                throw error
            }
        }
    }

    func enableTCPIP(serial: String, port: Int) async throws {
        try lock.withLock {
            _enableTCPIPCalls.append(EnableTCPIPCall(serial: serial, port: port))
            if let error = _enableTCPIPError {
                throw error
            }
        }
    }

    func connect(host: String, port: Int) async throws {
        let target = "\(host):\(port)"
        let delay = lock.withLock { () -> UInt64 in
            _connectCalls.append(ConnectCall(host: host, port: port))
            return _connectDelayNanoseconds
        }
        if delay > 0 {
            try await Task.sleep(nanoseconds: delay)
        }
        try lock.withLock {
            if let specificError = _connectErrors[target] {
                throw specificError
            }
            if let defaultError = _defaultConnectError {
                throw defaultError
            }
            if _addWirelessDeviceOnConnect {
                if !_devices.contains(where: { $0.serial == target }) {
                    _devices.append(ADBDeviceInfo(serial: target, authState: _authStates[target] ?? .authorized))
                }
                if _authStates[target] == nil {
                    _authStates[target] = .authorized
                }
            }
        }
    }

    func disconnect(target: String) async throws {
        lock.withLock {
            _disconnectCalls.append(target)
            _devices.removeAll { $0.serial == target }
        }
    }

    func getState(target: String) async throws -> ADBAuthState {
        lock.withLock {
            _getStateCalls.append(target)
            if let explicit = _authStates[target] {
                return explicit
            }
            if let listed = _devices.first(where: { $0.serial == target }) {
                return listed.authState
            }
            return .notFound
        }
    }

    func getDeviceProperty(target: String, property: String) async throws -> String? {
        lock.withLock {
            _getPropertyCalls.append(PropertyCall(target: target, property: property))
            return _properties[target]?[property]
        }
    }

    func getBootID(target: String) async throws -> String? {
        lock.withLock {
            _getBootIDCalls.append(target)
            return _bootIDs[target]
        }
    }

    func pushFile(target: String, localURL: URL, remotePath: String) async throws {
        lock.withLock {
            _pushCalls.append(FileTransferCall(target: target, localURL: localURL, remotePath: remotePath))
        }
    }

    func pullFile(target: String, remotePath: String, localURL: URL) async throws {
        lock.withLock {
            _pullCalls.append(FileTransferCall(target: target, localURL: localURL, remotePath: remotePath))
        }
    }

    func captureScreenshot(target: String, outputURL: URL) async throws {
        lock.withLock {
            _screenshotCalls.append((target: target, outputURL: outputURL))
        }
    }

    func getClipboard(target: String) async throws -> String? {
        lock.withLock { _clipboards[target] }
    }

    func setClipboard(target: String, text: String) async throws {
        lock.withLock { _clipboards[target] = text }
    }

    func sendKeyEvent(target: String, keyEvent: AndroidKeyEvent) async throws {
        lock.withLock {
            _keyEventCalls.append(KeyEventCall(target: target, keyEvent: keyEvent))
        }
    }

    func setAutoRotation(target: String, enabled: Bool) async throws {
        lock.withLock {
            _autoRotationCalls.append(AutoRotationCall(target: target, enabled: enabled))
        }
    }

    func installAPK(target: String, apkURL: URL) async throws {
        try lock.withLock {
            _installAPKCalls.append(InstallAPKCall(target: target, apkURL: apkURL))
            if let error = _installAPKError {
                throw error
            }
        }
    }

    func restartADBServer() async throws {
        try lock.withLock {
            _restartADBServerCalls += 1
            if let error = _restartADBServerError {
                throw error
            }
            _devices.removeAll()
        }
    }

    func getBatteryInfo(target: String) async throws -> DeviceBatteryInfo? {
        lock.withLock {
            _getBatteryInfoCalls.append(target)
            return _batteryInfoByTarget[target]
        }
    }

    func fetchNotifications(target: String) async throws -> [AndroidNotification] {
        lock.withLock {
            _fetchNotificationsCalls.append(target)
            return _notificationsByTarget[target] ?? []
        }
    }

    func listInstalledPackages(target: String) async throws -> [String] {
        lock.withLock {
            _listInstalledPackagesCalls.append(target)
            return _installedPackagesByTarget[target] ?? []
        }
    }

    func launchApp(target: String, packageName: String) async throws {
        lock.withLock {
            _launchAppCalls.append(LaunchAppCall(target: target, packageName: packageName))
        }
    }
}

/// Thread-safe mock implementation of `TailscaleServicing` for deterministic testing.
final class MockTailscaleService: TailscaleServicing, @unchecked Sendable {
    private let lock = NSLock()
    private var _status = TailscaleStatus(backendState: "Running", selfPeer: nil, peers: [])
    private var _statusError: Error?
    private var _pingLatencyMs: Double = 12.5
    private var _pingPathType: TailscalePathType = .direct(endpoint: "203.0.113.10:41641")
    private var _pingError: Error?

    private var _getStatusCalls: Int = 0
    private var _resolvePeerCalls: [PairedDevice] = []
    private var _pingCalls: [String] = []
    private var _pingDetailedCalls: [String] = []

    var getStatusCalls: Int { lock.withLock { _getStatusCalls } }
    var resolvePeerCalls: [PairedDevice] { lock.withLock { _resolvePeerCalls } }
    var pingCalls: [String] { lock.withLock { _pingCalls } }
    var pingDetailedCalls: [String] { lock.withLock { _pingDetailedCalls } }

    func setStatus(_ status: TailscaleStatus) {
        lock.withLock { _status = status }
    }

    func setStatusError(_ error: Error?) {
        lock.withLock { _statusError = error }
    }

    func setPingLatency(_ ms: Double) {
        lock.withLock { _pingLatencyMs = ms }
    }

    func setPingPathType(_ pathType: TailscalePathType) {
        lock.withLock { _pingPathType = pathType }
    }

    func setPingError(_ error: Error?) {
        lock.withLock { _pingError = error }
    }

    func getStatus() async throws -> TailscaleStatus {
        try lock.withLock {
            _getStatusCalls += 1
            if let error = _statusError {
                throw error
            }
            return _status
        }
    }

    func resolvePeer(matching device: PairedDevice) async throws -> TailscalePeer? {
        let status = try lock.withLock { () -> TailscaleStatus in
            _resolvePeerCalls.append(device)
            if let error = _statusError {
                throw error
            }
            return _status
        }

        if let hostname = device.tailscaleHostname?.lowercased(), !hostname.isEmpty {
            if let byHost = status.peers.first(where: {
                $0.hostName.lowercased() == hostname || $0.dnsName.lowercased().hasPrefix("\(hostname).")
            }) {
                return byHost
            }
        }
        if let ip = device.tailscaleIP, !ip.isEmpty {
            if let byIP = status.peers.first(where: { $0.tailscaleIPs.contains(ip) }) {
                return byIP
            }
        }
        return nil
    }

    func ping(ip: String) async throws -> Double {
        try lock.withLock {
            _pingCalls.append(ip)
            if let error = _pingError {
                throw error
            }
            return _pingLatencyMs
        }
    }

    func pingDetailed(ip: String) async throws -> TailscalePingResult {
        try lock.withLock {
            _pingDetailedCalls.append(ip)
            if let error = _pingError {
                throw error
            }
            return TailscalePingResult(rttMs: _pingLatencyMs, pathType: _pingPathType)
        }
    }
}

/// Thread-safe mock implementation of `ScrcpyManaging` for deterministic testing.
final class MockScrcpyManager: ScrcpyManaging, @unchecked Sendable {
    struct LaunchCall: Equatable, Sendable {
        let target: String
        let preferences: DisplayPreferences
        let recordURL: URL?
    }

    private let lock = NSLock()
    private var _runningTargets: [String: Int32] = [:]
    private var _nextPID: Int32 = 4000
    private var _launchError: Error?
    private var _preventDuplicateLaunch: Bool = true
    private var _launchCalls: [LaunchCall] = []
    private var _stopCalls: [String] = []
    private var _stopAllCalls: Int = 0

    var launchCalls: [LaunchCall] { lock.withLock { _launchCalls } }
    var stopCalls: [String] { lock.withLock { _stopCalls } }
    var stopAllCalls: Int { lock.withLock { _stopAllCalls } }
    var activeTargets: [String: Int32] { lock.withLock { _runningTargets } }

    func setLaunchError(_ error: Error?) {
        lock.withLock { _launchError = error }
    }

    func setRunningPID(_ pid: Int32?, for target: String) {
        lock.withLock {
            if let pid {
                _runningTargets[target] = pid
            } else {
                _runningTargets.removeValue(forKey: target)
            }
        }
    }

    func launch(target: String, preferences: DisplayPreferences, recordURL: URL?) async throws -> Int32 {
        try lock.withLock {
            _launchCalls.append(LaunchCall(target: target, preferences: preferences, recordURL: recordURL))
            if let error = _launchError {
                throw error
            }
            if _preventDuplicateLaunch, let existingPID = _runningTargets[target] {
                throw TailDroidError.scrcpyAlreadyRunning(target: target, pid: existingPID)
            }
            let pid = _nextPID
            _nextPID += 1
            _runningTargets[target] = pid
            return pid
        }
    }

    func stop(for target: String) async {
        lock.withLock {
            _stopCalls.append(target)
            _runningTargets.removeValue(forKey: target)
        }
    }

    func isRunning(for target: String) -> Int32? {
        lock.withLock { _runningTargets[target] }
    }

    func stopAll() async {
        lock.withLock {
            _stopAllCalls += 1
            _runningTargets.removeAll()
        }
    }
}

/// Thread-safe mock implementation of `NetworkMonitoring` for deterministic testing.
final class MockNetworkMonitor: NetworkMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var _onPathChange: (@Sendable (Bool) -> Void)?
    private var _isNetworkAvailable: Bool
    private var _startCalls: Int = 0
    private var _stopCalls: Int = 0

    var startCalls: Int { lock.withLock { _startCalls } }
    var stopCalls: Int { lock.withLock { _stopCalls } }

    init(isNetworkAvailable: Bool = true) {
        self._isNetworkAvailable = isNetworkAvailable
    }

    var onPathChange: (@Sendable (Bool) -> Void)? {
        get { lock.withLock { _onPathChange } }
        set { lock.withLock { _onPathChange = newValue } }
    }

    var isNetworkAvailable: Bool {
        lock.withLock { _isNetworkAvailable }
    }

    func start() {
        lock.withLock { _startCalls += 1 }
    }

    func stop() {
        lock.withLock { _stopCalls += 1 }
    }

    func simulatePathChange(isAvailable: Bool) {
        let callback = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
            _isNetworkAvailable = isAvailable
            return _onPathChange
        }
        callback?(isAvailable)
    }
}
