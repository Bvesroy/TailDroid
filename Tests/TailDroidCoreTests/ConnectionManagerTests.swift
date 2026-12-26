import Foundation
import Testing
@testable import TailDroidCore

@MainActor
final class ConnectionManagerTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidConnectionManagerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test
    func localWiFiConnectionPriorityOverTailscale() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let device = PairedDevice(
            serial: "HW12345",
            hardwareSerial: "HW12345",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.1.10",
            localWiFiIP: "192.168.1.55",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        let wifiTarget = "192.168.1.55:5555"
        adb.setProperty("HW12345", for: wifiTarget, property: "ro.serialno")
        adb.setProperty("Pixel 8", for: wifiTarget, property: "ro.product.model")
        tailscale.setStatus(
            TailscaleStatus(
                backendState: "Running",
                peers: [
                    TailscalePeer(
                        id: "p1",
                        hostName: "pixel-8",
                        dnsName: "pixel-8.ts.net.",
                        tailscaleIPs: ["100.64.1.10"],
                        online: true,
                        os: "android"
                    )
                ]
            )
        )

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .connected(mode: .localWiFi, target: wifiTarget))
        #expect(adb.connectCalls.count == 1)
        #expect(adb.connectCalls.first?.host == "192.168.1.55")
    }

    @Test
    func remoteTailscaleDynamicIPResolutionWhenPeerIPChanges() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let device = PairedDevice(
            serial: "HW12345",
            hardwareSerial: "HW12345",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.1.10", // Stale saved IP
            localWiFiIP: nil,
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        let newTailscaleIP = "100.99.88.77"
        let newTarget = "\(newTailscaleIP):5555"
        adb.setProperty("HW12345", for: newTarget, property: "ro.serialno")
        adb.setProperty("Pixel 8", for: newTarget, property: "ro.product.model")
        tailscale.setStatus(
            TailscaleStatus(
                backendState: "Running",
                peers: [
                    TailscalePeer(
                        id: "p1",
                        hostName: "pixel-8",
                        dnsName: "pixel-8.tailnet.ts.net.",
                        tailscaleIPs: [newTailscaleIP],
                        online: true,
                        os: "android"
                    )
                ]
            )
        )

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: newTarget))
        #expect(adb.connectCalls.first?.host == newTailscaleIP)
        #expect(manager.devices.first?.tailscaleIP == newTailscaleIP)
    }

    @Test
    func reusesExistingValidADBConnectionWithoutDuplicating() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.2.20:5555"
        let device = PairedDevice(
            serial: "HW999",
            hardwareSerial: "HW999",
            name: "Galaxy S24",
            model: "SM-S921B",
            tailscaleHostname: "galaxy-s24",
            tailscaleIP: "100.64.2.20",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        adb.setDevices([ADBDeviceInfo(serial: target, authState: .authorized)])
        adb.setAuthState(.authorized, for: target)
        adb.setProperty("HW999", for: target, property: "ro.serialno")

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))
        #expect(adb.connectCalls.isEmpty)
    }

    @Test
    func networkSwitchingTriggersRecovery() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: false)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.3.30:5555"
        let device = PairedDevice(
            serial: "HW333",
            hardwareSerial: "HW333",
            name: "Pixel Fold",
            model: "Pixel Fold",
            tailscaleHostname: "pixel-fold",
            tailscaleIP: "100.64.3.30",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        // Initial connect fails while network is down -> transitions to .reconnecting
        adb.setConnectError(TailDroidError.adbConnectionFailed(target: target, reason: "network unreachable"))

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor,
            backoffScheduler: BackoffScheduler(baseDelay: 60.0, maxDelay: 120.0, maxConsecutiveAttempts: 5)
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)
        if case .reconnecting = manager.states[device.id] {
            // Expected
        } else {
            Issue.record("Expected .reconnecting state after initial failure, got \(String(describing: manager.states[device.id]))")
        }

        // Network returns and ADB becomes reachable -> handleNetworkChange(isAvailable: true) recovers immediately.
        adb.setConnectError(nil)
        adb.setProperty("HW333", for: target, property: "ro.serialno")
        await manager.handleNetworkChange(isAvailable: true)

        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))
    }

    @Test
    func appRestartRestorationLoadsSavedDeviceAndReconnects() async throws {
        let fileURL = tempDir.appendingPathComponent("restart-devices.enc")
        let keyProvider = InMemoryKeyProvider()

        let target = "100.77.66.55:5555"
        let savedDevice = PairedDevice(
            serial: "HW_RESTART",
            hardwareSerial: "HW_RESTART",
            name: "OnePlus 12",
            model: "CPH2583",
            tailscaleHostname: "oneplus-12",
            tailscaleIP: "100.77.66.55",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true,
            lastConnectedAt: Date(),
            lastBootID: "boot-1"
        )
        let writerStore = EncryptedConfigStore(fileURL: fileURL, keyProvider: keyProvider)
        try writerStore.upsertDevice(savedDevice)

        // Simulate fresh app launch with a new EncryptedConfigStore & new ConnectionManager.
        let readerStore = EncryptedConfigStore(fileURL: fileURL, keyProvider: keyProvider)
        let adb = MockADBService()
        adb.setProperty("HW_RESTART", for: target, property: "ro.serialno")
        adb.setBootID("boot-1", for: target)

        let manager = ConnectionManager(
            adb: adb,
            tailscale: MockTailscaleService(),
            scrcpy: MockScrcpyManager(),
            store: readerStore,
            networkMonitor: MockNetworkMonitor(isNetworkAvailable: true)
        )

        #expect(manager.devices.count == 1)
        #expect(manager.devices.first?.id == savedDevice.id)
        #expect(manager.states[savedDevice.id] == .disconnected)

        await manager.handleNetworkChange(isAvailable: true)
        #expect(manager.states[savedDevice.id] == .connected(mode: .tailscale, target: target))
    }

    @Test
    func androidRebootDetectionViaConnectionRefusedAndBootIDChange() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.5.50:5555"
        let device = PairedDevice(
            serial: "HW_REBOOT",
            hardwareSerial: "HW_REBOOT",
            name: "Pixel 7",
            model: "Pixel 7",
            tailscaleHostname: "pixel-7",
            tailscaleIP: "100.64.5.50",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true,
            lastConnectedAt: Date(),
            lastBootID: "boot-old"
        )
        try store.upsertDevice(device)

        // Case 1: Connection refused after previous wireless session -> .rebootDetected(recoveryRequired: true)
        adb.setConnectError(
            TailDroidError.adbConnectionFailed(target: target, reason: "Connection refused"),
            for: target
        )

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .rebootDetected(recoveryRequired: true))
        let recoveryNote = manager.diagnostics[device.id]?.lastError ?? ""
        #expect(recoveryNote.contains("adb tcpip 5555"))
        #expect(recoveryNote.contains("USB"))

        // Case 2: Reconnected after reboot with a new boot_id updates lastBootID and records notice.
        adb.setConnectError(nil, for: target)
        adb.setProperty("HW_REBOOT", for: target, property: "ro.serialno")
        adb.setBootID("boot-new", for: target)
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))
        #expect(manager.devices.first?.lastBootID == "boot-new")
        #expect(manager.diagnostics[device.id]?.lastError?.contains("rebooted") == true)
    }

    @Test
    func noDuplicateScrcpyProcessesOrDuplicateConcurrentConnectCalls() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.8.80:5555"
        let device = PairedDevice(
            serial: "HW_CONCURRENT",
            hardwareSerial: "HW_CONCURRENT",
            name: "Pixel 9",
            model: "Pixel 9",
            tailscaleHostname: "pixel-9",
            tailscaleIP: "100.64.8.80",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        adb.setProperty("HW_CONCURRENT", for: target, property: "ro.serialno")
        adb.setConnectDelayNanoseconds(50_000_000) // 50ms to overlap concurrent connect calls

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )

        // Fire two concurrent connect() calls; the second must be ignored while first is in flight.
        async let first: Void = manager.connect(deviceID: device.id, launchScrcpy: true)
        async let second: Void = manager.connect(deviceID: device.id, launchScrcpy: true)
        _ = await (first, second)

        #expect(adb.connectCalls.count == 1)
        #expect(scrcpy.launchCalls.count == 1)
        #expect(scrcpy.activeTargets.count == 1)

        // Calling openScreen when scrcpy is already running throws scrcpyAlreadyRunning without spawning a second PID.
        do {
            try await manager.openScreen(deviceID: device.id)
            Issue.record("Expected scrcpyAlreadyRunning error")
        } catch let error as TailDroidError {
            if case .scrcpyAlreadyRunning = error {
                #expect(scrcpy.activeTargets.count == 1)
            } else {
                Issue.record("Unexpected TailDroidError: \(error)")
            }
        }
    }
}
