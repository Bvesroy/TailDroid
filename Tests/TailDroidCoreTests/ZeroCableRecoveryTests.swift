import Foundation
import Testing
@testable import TailDroidCore

/// Wrapper around `MockADBService` that provides configurable `listMdnsServices()` responses
/// without modifying shared test helpers.
private final class MdnsCapableMockADBService: ADBServicing, @unchecked Sendable {
    let base: MockADBService
    private let lock = NSLock()
    private var _mdnsServices: [ADBMdnsService] = []
    private var _listMdnsServicesCalls: Int = 0

    init(base: MockADBService = MockADBService()) {
        self.base = base
    }

    var listMdnsServicesCalls: Int {
        lock.withLock { _listMdnsServicesCalls }
    }

    func setMdnsServices(_ services: [ADBMdnsService]) {
        lock.withLock { _mdnsServices = services }
    }

    func listMdnsServices() async throws -> [ADBMdnsService] {
        lock.withLock {
            _listMdnsServicesCalls += 1
            return _mdnsServices
        }
    }

    // MARK: - Forwarded ADBServicing Requirements

    func listDevices() async throws -> [ADBDeviceInfo] {
        try await base.listDevices()
    }

    func checkAuthState(target: String) async throws -> ADBAuthState {
        try await base.checkAuthState(target: target)
    }

    func pair(host: String, port: Int, code: String) async throws {
        try await base.pair(host: host, port: port, code: code)
    }

    func enableTCPIP(serial: String, port: Int) async throws {
        try await base.enableTCPIP(serial: serial, port: port)
    }

    func connect(host: String, port: Int) async throws {
        try await base.connect(host: host, port: port)
    }

    func disconnect(target: String) async throws {
        try await base.disconnect(target: target)
    }

    func getState(target: String) async throws -> ADBAuthState {
        try await base.getState(target: target)
    }

    func getDeviceProperty(target: String, property: String) async throws -> String? {
        try await base.getDeviceProperty(target: target, property: property)
    }

    func getBootID(target: String) async throws -> String? {
        try await base.getBootID(target: target)
    }

    func pushFile(target: String, localURL: URL, remotePath: String) async throws {
        try await base.pushFile(target: target, localURL: localURL, remotePath: remotePath)
    }

    func pullFile(target: String, remotePath: String, localURL: URL) async throws {
        try await base.pullFile(target: target, remotePath: remotePath, localURL: localURL)
    }

    func captureScreenshot(target: String, outputURL: URL) async throws {
        try await base.captureScreenshot(target: target, outputURL: outputURL)
    }

    func getClipboard(target: String) async throws -> String? {
        try await base.getClipboard(target: target)
    }

    func setClipboard(target: String, text: String) async throws {
        try await base.setClipboard(target: target, text: text)
    }

    func sendKeyEvent(target: String, keyEvent: AndroidKeyEvent) async throws {
        try await base.sendKeyEvent(target: target, keyEvent: keyEvent)
    }

    func setAutoRotation(target: String, enabled: Bool) async throws {
        try await base.setAutoRotation(target: target, enabled: enabled)
    }

    func installAPK(target: String, apkURL: URL) async throws {
        try await base.installAPK(target: target, apkURL: apkURL)
    }

    func restartADBServer() async throws {
        try await base.restartADBServer()
    }
}

@Suite("Zero-Cable Reboot & Wi-Fi Recovery")
struct ZeroCableRecoveryTests {

    // MARK: - 1. ADBClient.parseMdnsServicesOutput

    @Test("parseMdnsServicesOutput parses connect and pairing services with tabs and spaces")
    func parseMdnsServicesValidLines() {
        let output = """
        List of discovered mdns services
        adb-HW12345-abc\t_adb-tls-connect._tcp\t10.184.230.45:39417
        studio-a1b2c3   _adb-tls-pairing._tcp   192.168.1.42:37123
        """

        let services = ADBClient.parseMdnsServicesOutput(output)

        #expect(services.count == 2)
        #expect(services[0] == ADBMdnsService(
            serviceName: "adb-HW12345-abc",
            serviceType: "_adb-tls-connect._tcp",
            host: "10.184.230.45",
            port: 39417
        ))
        #expect(services[0].isTLSConnect)
        #expect(!services[0].isTLSPairing)

        #expect(services[1] == ADBMdnsService(
            serviceName: "studio-a1b2c3",
            serviceType: "_adb-tls-pairing._tcp",
            host: "192.168.1.42",
            port: 37123
        ))
        #expect(services[1].isTLSPairing)
        #expect(!services[1].isTLSConnect)
    }

    @Test("parseMdnsServicesOutput filters invalid ports and malformed lines")
    func parseMdnsServicesFiltersInvalidAndMalformed() {
        let output = """
        List of discovered mdns services
        mdns daemon unavailable

        onlytwo tokens
        bad-port-zero\t_adb-tls-connect._tcp\t10.0.0.2:0
        bad-port-high\t_adb-tls-connect._tcp\t10.0.0.3:99999
        missing-colon\t_adb-tls-connect._tcp\t10.0.0.4
        empty-host\t_adb-tls-connect._tcp\t:5555
        non-numeric-port\t_adb-tls-pairing._tcp\t10.0.0.5:abc
        valid-entry\t_adb-tls-connect._tcp\t10.184.230.45:39417
        """

        let services = ADBClient.parseMdnsServicesOutput(output)

        #expect(services == [
            ADBMdnsService(
                serviceName: "valid-entry",
                serviceType: "_adb-tls-connect._tcp",
                host: "10.184.230.45",
                port: 39417
            )
        ])
    }

    // MARK: - 2. ADBWirelessQRPayload

    @Test("ADBWirelessQRPayload.qrString formats WIFI:T:ADB;S:<serviceName>;P:<password>;;")
    func wirelessQRPayloadFormatting() {
        let payload = ADBWirelessQRPayload(serviceName: "studio-1234ab", password: "AbCd1234")
        #expect(payload.qrString == "WIFI:T:ADB;S:studio-1234ab;P:AbCd1234;;")
    }

    @Test("ADBWirelessQRPayload.random generates unique service names and 8-char alphanumeric passwords")
    func wirelessQRPayloadRandomGeneration() {
        let first = ADBWirelessQRPayload.random(prefix: "taildroid")
        let second = ADBWirelessQRPayload.random(prefix: "taildroid")

        #expect(!first.serviceName.isEmpty)
        #expect(first.serviceName.hasPrefix("taildroid-"))
        #expect(!second.serviceName.isEmpty)
        #expect(first.serviceName != second.serviceName)

        let alphanumeric = CharacterSet.alphanumerics
        for payload in [first, second] {
            #expect(payload.password.count == 8)
            #expect(payload.password.unicodeScalars.allSatisfy { alphanumeric.contains($0) })
            #expect(payload.qrString == "WIFI:T:ADB;S:\(payload.serviceName);P:\(payload.password);;")
        }
    }

    // MARK: - 3. ADBBeaconService

    @Test("ADBBeaconService matches by model or deviceName case-insensitively")
    func beaconMatchesModelOrDeviceNameCaseInsensitive() async {
        let beacon = ADBBeaconService()
        let now = Date()

        await beacon.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "Work Pixel",
            model: "Pixel 8 Pro",
            localIP: "192.168.10.25",
            tailscaleIP: "100.64.0.12",
            adbPort: 41234,
            timestamp: now
        ))

        let matchedByModel = PairedDevice(
            serial: "HW-MODEL-MATCH",
            hardwareSerial: "HW-MODEL-MATCH",
            name: "Different Name",
            model: "pixel 8 pro",
            adbPort: 5555,
            isPaired: true
        )
        let modelResult = await beacon.latestEndpoint(for: matchedByModel, maxAge: 300)
        #expect(modelResult?.localIP == "192.168.10.25")
        #expect(modelResult?.tailscaleIP == "100.64.0.12")
        #expect(modelResult?.adbPort == 41234)

        let matchedByName = PairedDevice(
            serial: "HW-NAME-MATCH",
            hardwareSerial: "HW-NAME-MATCH",
            name: "WORK PIXEL",
            model: "Unknown Model",
            adbPort: 5555,
            isPaired: true
        )
        let nameResult = await beacon.latestEndpoint(for: matchedByName, maxAge: 300)
        #expect(nameResult?.localIP == "192.168.10.25")
        #expect(nameResult?.adbPort == 41234)
    }

    @Test("ADBBeaconService rejects expired announcements beyond maxAge")
    func beaconRejectsExpiredAnnouncements() async {
        let beacon = ADBBeaconService()
        let expiredTimestamp = Date().addingTimeInterval(-600)

        await beacon.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "Pixel 8",
            model: "Pixel 8",
            localIP: "192.168.1.77",
            adbPort: 40001,
            timestamp: expiredTimestamp
        ))

        let device = PairedDevice(
            serial: "HW-EXPIRED",
            hardwareSerial: "HW-EXPIRED",
            name: "Pixel 8",
            model: "Pixel 8",
            adbPort: 5555,
            isPaired: true
        )

        let endpoint = await beacon.latestEndpoint(for: device, maxAge: 300)
        #expect(endpoint == nil)
    }

    @Test("ADBBeaconService rejects public IPs and invalid ports")
    func beaconRejectsPublicIPsAndInvalidPorts() async {
        let beacon = ADBBeaconService()
        let now = Date()

        let device = PairedDevice(
            serial: "HW-INVALID",
            hardwareSerial: "HW-INVALID",
            name: "Pixel 9",
            model: "Pixel 9",
            adbPort: 5555,
            isPaired: true
        )

        // Public localIP
        await beacon.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "Pixel 9",
            model: "Pixel 9",
            localIP: "8.8.8.8",
            adbPort: 39000,
            timestamp: now
        ))
        #expect(await beacon.latestEndpoint(for: device, maxAge: 300) == nil)

        // Public tailscaleIP
        await beacon.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "Pixel 9",
            model: "Pixel 9",
            localIP: nil,
            tailscaleIP: "1.1.1.1",
            adbPort: 39000,
            timestamp: now
        ))
        #expect(await beacon.latestEndpoint(for: device, maxAge: 300) == nil)

        // Port 0
        await beacon.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "Pixel 9",
            model: "Pixel 9",
            localIP: "192.168.1.88",
            adbPort: 0,
            timestamp: now
        ))
        #expect(await beacon.latestEndpoint(for: device, maxAge: 300) == nil)

        // Port 70000
        await beacon.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "Pixel 9",
            model: "Pixel 9",
            localIP: "192.168.1.88",
            adbPort: 70000,
            timestamp: now
        ))
        #expect(await beacon.latestEndpoint(for: device, maxAge: 300) == nil)
    }

    // MARK: - 4. ConnectionManager Zero-Cable Recovery

    @Test("ConnectionManager recovers via adb mdns services when localWiFiIP is stale and Tailscale is offline")
    @MainActor
    func connectionManagerRecoversViaMdnsWhenLocalWiFiStaleAndTailscaleOffline() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidZeroCableMdns-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let baseADB = MockADBService()
        let adb = MdnsCapableMockADBService(base: baseADB)
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let staleIP = "10.147.15.231"
        let staleTarget = "\(staleIP):5555"
        let recoveredIP = "10.184.230.45"
        let recoveredPort = 39417
        let recoveredTarget = "\(recoveredIP):\(recoveredPort)"

        let device = PairedDevice(
            serial: "HW12345",
            hardwareSerial: "HW12345",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.1.10",
            localWiFiIP: staleIP,
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        // Stale Wi-Fi IP fails; Tailscale is offline; mDNS advertises new endpoint
        baseADB.setConnectError(
            TailDroidError.adbConnectionFailed(target: staleTarget, reason: "Connection refused"),
            for: staleTarget
        )
        baseADB.setProperty("HW12345", for: recoveredTarget, property: "ro.serialno")
        baseADB.setProperty("Pixel 8", for: recoveredTarget, property: "ro.product.model")

        tailscale.setStatus(TailscaleStatus(backendState: "Stopped", peers: []))
        adb.setMdnsServices([
            ADBMdnsService(
                serviceName: "adb-HW12345-xyz",
                serviceType: "_adb-tls-connect._tcp",
                host: recoveredIP,
                port: recoveredPort
            )
        ])

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(adb.listMdnsServicesCalls >= 1)
        #expect(manager.states[device.id] == .connected(mode: .localWiFi, target: recoveredTarget))
        #expect(baseADB.connectCalls.contains(MockADBService.ConnectCall(host: recoveredIP, port: recoveredPort)))
        #expect(manager.devices.first?.localWiFiIP == recoveredIP)
    }

    @Test("ConnectionManager connects to fresh ADBBeaconService announcement endpoint")
    @MainActor
    func connectionManagerConnectsViaFreshBeaconAnnouncement() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidZeroCableBeacon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let baseADB = MockADBService()
        let adb = MdnsCapableMockADBService(base: baseADB)
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )
        let beaconService = ADBBeaconService()

        let beaconIP = "192.168.50.91"
        let beaconPort = 42199
        let beaconTarget = "\(beaconIP):\(beaconPort)"

        let device = PairedDevice(
            serial: "HW-BEACON-1",
            hardwareSerial: "HW-BEACON-1",
            name: "OnePlus 12",
            model: "CPH2583",
            tailscaleHostname: "oneplus-12",
            tailscaleIP: nil,
            localWiFiIP: nil,
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)

        await beaconService.ingestForTesting(ADBBeaconAnnouncement(
            deviceName: "OnePlus 12",
            model: "CPH2583",
            localIP: beaconIP,
            tailscaleIP: nil,
            adbPort: beaconPort,
            timestamp: Date()
        ))

        baseADB.setProperty("HW-BEACON-1", for: beaconTarget, property: "ro.serialno")
        baseADB.setProperty("CPH2583", for: beaconTarget, property: "ro.product.model")
        tailscale.setStatus(TailscaleStatus(backendState: "Stopped", peers: []))

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor,
            beaconService: beaconService
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)

        #expect(manager.states[device.id] == .connected(mode: .localWiFi, target: beaconTarget))
        #expect(baseADB.connectCalls == [MockADBService.ConnectCall(host: beaconIP, port: beaconPort)])
        #expect(manager.devices.first?.localWiFiIP == beaconIP)
    }
}
