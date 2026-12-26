import Foundation
import Testing
@testable import TailDroidCore

@Suite("Phase2FeatureTests")
final class Phase2FeatureTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidPhase2Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - TailscaleClient.parsePingResult

    @Test
    func tailscaleParsePingResultDirectP2PAndDERPRelay() throws {
        let directOutput = "pong from pixel-8 (100.64.10.20) via 203.0.113.45:41641 in 14.2ms"
        let directResult = try #require(TailscaleClient.parsePingResult(from: directOutput))
        #expect(abs(directResult.rttMs - 14.2) < 0.001)
        #expect(directResult.pathType == .direct(endpoint: "203.0.113.45:41641"))
        #expect(directResult.pathType.displayName == "Direct P2P")
        #expect(!directResult.pathType.isRelayed)

        let relayOutput = "pong from pixel-8 (100.64.10.20) via DERP(sfo) in 68.5ms"
        let relayResult = try #require(TailscaleClient.parsePingResult(from: relayOutput))
        #expect(abs(relayResult.rttMs - 68.5) < 0.001)
        #expect(relayResult.pathType == .derpRelay(region: "sfo"))
        #expect(relayResult.pathType.displayName == "Relay (sfo)")
        #expect(relayResult.pathType.isRelayed)
    }

    // MARK: - ADBClient.parseBatteryInfo

    @Test
    func adbClientParseBatteryInfoChargingAndOverheating() throws {
        let normalDumpsys = """
        Current Battery Service state:
          AC powered: false
          USB powered: true
          Wireless powered: false
          status: 2
          level: 82
          scale: 100
          temperature: 345
        """
        let normal = try #require(ADBClient.parseBatteryInfo(from: normalDumpsys))
        #expect(normal.level == 82)
        #expect(normal.isCharging)
        #expect(abs((normal.temperatureC ?? 0) - 34.5) < 0.001)
        #expect(!normal.isOverheating)

        let hotDumpsys = """
        Current Battery Service state:
          AC powered: false
          USB powered: false
          Wireless powered: false
          status: 3
          level: 41
          scale: 100
          temperature: 425
        """
        let hot = try #require(ADBClient.parseBatteryInfo(from: hotDumpsys))
        #expect(hot.level == 41)
        #expect(!hot.isCharging)
        #expect(abs((hot.temperatureC ?? 0) - 42.5) < 0.001)
        #expect(hot.isOverheating)
    }

    // MARK: - ConnectionManager Phase 2 Telemetry & Seamless Upgrade

    @Test @MainActor
    func connectionManagerDiagnosticsPopulateBatteryAndTailscalePath() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.50.60:5555"
        let device = PairedDevice(
            serial: "HW_TELEM",
            hardwareSerial: "HW_TELEM",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.50.60",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        adb.setProperty("HW_TELEM", for: target, property: "ro.serialno")
        adb.setBatteryInfo(DeviceBatteryInfo(level: 76, isCharging: true, temperatureC: 36.2), for: target)
        tailscale.setPingLatency(18.4)
        tailscale.setPingPathType(.derpRelay(region: "nyc"))

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))
        let snapshot = try #require(manager.diagnostics[device.id])
        #expect(snapshot.battery == DeviceBatteryInfo(level: 76, isCharging: true, temperatureC: 36.2))
        #expect(snapshot.tailscalePath == .derpRelay(region: "nyc"))
        #expect(snapshot.tailscaleLatencyMs == 18.4)
    }

    @Test @MainActor
    func connectionManagerSeamlessTransportUpgradeTailscaleToUSBWithScrcpyHandoff() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let usbSerial = "USB_UPGRADE_1"
        let tsTarget = "100.64.70.80:5555"
        let device = PairedDevice(
            serial: usbSerial,
            hardwareSerial: usbSerial,
            name: "Pixel 9",
            model: "Pixel 9",
            tailscaleHostname: "pixel-9",
            tailscaleIP: "100.64.70.80",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        adb.setProperty(usbSerial, for: tsTarget, property: "ro.serialno")
        adb.setProperty(usbSerial, for: usbSerial, property: "ro.serialno")

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor,
            healthCheckInterval: 60.0
        )

        // Start connected via Tailscale with scrcpy running on tsTarget.
        await manager.connect(deviceID: device.id, launchScrcpy: true)
        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: tsTarget))
        #expect(scrcpy.isRunning(for: tsTarget) != nil)

        // Simulate plugging in USB cable, then trigger monitoring (runs performHealthCheckCycle immediately).
        adb.setDevices([
            ADBDeviceInfo(serial: tsTarget, authState: .authorized),
            ADBDeviceInfo(serial: usbSerial, authState: .authorized)
        ])
        manager.startMonitoring()
        defer { manager.stopMonitoring() }

        // Allow the immediate health-check task on @MainActor to run.
        for _ in 0..<20 {
            if manager.states[device.id] == .connected(mode: .usb, target: usbSerial) {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(manager.states[device.id] == .connected(mode: .usb, target: usbSerial))
        #expect(scrcpy.stopCalls.contains(tsTarget))
        #expect(scrcpy.isRunning(for: usbSerial) != nil)
    }
}
