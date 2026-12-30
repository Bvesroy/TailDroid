import Foundation

/// Captured output from a completed subprocess execution.
public struct ProcessResult: Sendable, Equatable, Hashable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public var succeeded: Bool {
        exitCode == 0
    }

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Subprocess runner abstraction for synchronous-style async commands and long-lived child processes.
public protocol ProcessRunning: Sendable {
    func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> ProcessResult
    func spawn(executable: String, arguments: [String]) throws -> Int32
    func isProcessRunning(pid: Int32) -> Bool
    func terminateProcess(pid: Int32)
}

/// Interface to the `adb` CLI for device discovery, pairing, connection, and device utilities.
public protocol ADBServicing: Sendable {
    func listDevices() async throws -> [ADBDeviceInfo]
    func checkAuthState(target: String) async throws -> ADBAuthState
    func pair(host: String, port: Int, code: String) async throws
    func enableTCPIP(serial: String, port: Int) async throws
    func connect(host: String, port: Int) async throws
    func disconnect(target: String) async throws
    func getState(target: String) async throws -> ADBAuthState
    func getDeviceProperty(target: String, property: String) async throws -> String?
    func getBootID(target: String) async throws -> String?
    func pushFile(target: String, localURL: URL, remotePath: String) async throws
    func pullFile(target: String, remotePath: String, localURL: URL) async throws
    func captureScreenshot(target: String, outputURL: URL) async throws
    func getClipboard(target: String) async throws -> String?
    func setClipboard(target: String, text: String) async throws
    func sendKeyEvent(target: String, keyEvent: AndroidKeyEvent) async throws
    func setAutoRotation(target: String, enabled: Bool) async throws
    func installAPK(target: String, apkURL: URL) async throws
    func restartADBServer() async throws
    func getBatteryInfo(target: String) async throws -> DeviceBatteryInfo?
    func fetchNotifications(target: String) async throws -> [AndroidNotification]
    func listInstalledPackages(target: String) async throws -> [String]
    func launchApp(target: String, packageName: String) async throws
    func reversePort(target: String, remotePort: Int, localPort: Int) async throws
    func removeReversePort(target: String, remotePort: Int) async throws
    func startMicInjector(target: String, dexURL: URL, port: Int) async throws -> Int32
    func stopMicInjector(pid: Int32)
    func placeCall(target: String, phoneNumber: String) async throws
    func endCall(target: String) async throws
    func answerCall(target: String) async throws
    func sendDTMF(target: String, digit: String) async throws
    func fetchCallLog(target: String, limit: Int) async throws -> [CallLogEntry]
    func fetchContacts(target: String, limit: Int) async throws -> [AndroidContact]
    func fetchCallState(target: String) async throws -> IncomingCallState
    func uninstallPackage(target: String, packageName: String) async throws
    func forceStopPackage(target: String, packageName: String) async throws
    func fetchLogcat(target: String, lines: Int) async throws -> String
    func openRemoteFile(target: String, remotePath: String) async throws
    func listMdnsServices() async throws -> [ADBMdnsService]
    func grantWriteSecureSettings(target: String, packageName: String) async throws
    func grantAllCompanionPermissions(target: String, packageName: String) async throws
    func setWirelessDebuggingEnabled(target: String, enabled: Bool) async throws
    func hasWriteSecureSettings(target: String, packageName: String) async throws -> Bool
}

public extension ADBServicing {
    func getBatteryInfo(target: String) async throws -> DeviceBatteryInfo? {
        nil
    }

    func fetchNotifications(target: String) async throws -> [AndroidNotification] {
        []
    }

    func listInstalledPackages(target: String) async throws -> [String] {
        []
    }

    func launchApp(target: String, packageName: String) async throws {}

    func reversePort(target: String, remotePort: Int, localPort: Int) async throws {}

    func removeReversePort(target: String, remotePort: Int) async throws {}

    func startMicInjector(target: String, dexURL: URL, port: Int) async throws -> Int32 {
        0
    }

    func stopMicInjector(pid: Int32) {}

    func placeCall(target: String, phoneNumber: String) async throws {}

    func endCall(target: String) async throws {}

    func answerCall(target: String) async throws {}

    func sendDTMF(target: String, digit: String) async throws {}

    func fetchCallLog(target: String, limit: Int) async throws -> [CallLogEntry] { [] }

    func fetchContacts(target: String, limit: Int) async throws -> [AndroidContact] { [] }

    func fetchCallState(target: String) async throws -> IncomingCallState { .idle }

    func uninstallPackage(target: String, packageName: String) async throws {}

    func forceStopPackage(target: String, packageName: String) async throws {}

    func fetchLogcat(target: String, lines: Int) async throws -> String { "" }

    func openRemoteFile(target: String, remotePath: String) async throws {}

    func listMdnsServices() async throws -> [ADBMdnsService] { [] }

    func grantWriteSecureSettings(target: String, packageName: String) async throws {}

    func grantAllCompanionPermissions(target: String, packageName: String) async throws {}

    func setWirelessDebuggingEnabled(target: String, enabled: Bool) async throws {}

    func hasWriteSecureSettings(target: String, packageName: String) async throws -> Bool { false }
}

/// Interface to the local Tailscale daemon for peer discovery and reachability checks.
public protocol TailscaleServicing: Sendable {
    func getStatus() async throws -> TailscaleStatus
    func resolvePeer(matching device: PairedDevice) async throws -> TailscalePeer?
    func ping(ip: String) async throws -> Double
    func pingDetailed(ip: String) async throws -> TailscalePingResult
}

public extension TailscaleServicing {
    func pingDetailed(ip: String) async throws -> TailscalePingResult {
        let rtt = try await ping(ip: ip)
        return TailscalePingResult(rttMs: rtt, pathType: .unknown)
    }
}

/// Manages `scrcpy` mirror sessions keyed by ADB target.
public protocol ScrcpyManaging: Sendable {
    func launch(target: String, preferences: DisplayPreferences, recordURL: URL?) async throws -> Int32
    func stop(for target: String) async
    func isRunning(for target: String) -> Int32?
    func stopAll() async
}

/// Persistent storage for paired Android device configurations.
public protocol DeviceConfigStoring: Sendable {
    func loadDevices() throws -> [PairedDevice]
    func saveDevices(_ devices: [PairedDevice]) throws
    func upsertDevice(_ device: PairedDevice) throws
    func removeDevice(id: UUID) throws
}

/// Observes host network path availability changes.
public protocol NetworkMonitoring: AnyObject, Sendable {
    var onPathChange: (@Sendable (Bool) -> Void)? { get set }
    func start()
    func stop()
    var isNetworkAvailable: Bool { get }
}
