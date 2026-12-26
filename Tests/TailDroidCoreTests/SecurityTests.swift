import CryptoKit
import Foundation
import Testing
@testable import TailDroidCore

final class SecurityTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidSecurityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - EncryptedConfigStore

    @Test
    func encryptedConfigStoreRoundTripAndPersistenceAcrossRestart() throws {
        let fileURL = tempDir.appendingPathComponent("devices.enc", isDirectory: false)
        let keyProvider = InMemoryKeyProvider()

        let device = PairedDevice(
            id: UUID(),
            serial: "R5CR123456A",
            hardwareSerial: "R5CR123456A",
            name: "Pixel 8 Pro",
            model: "Pixel 8 Pro",
            tailscaleHostname: "pixel-8-pro",
            tailscaleIP: "100.101.102.103",
            localWiFiIP: "192.168.1.42",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true,
            lastBootID: "boot-id-1",
            preferences: DisplayPreferences(maxSize: 1600, maxFPS: 90, videoBitRateMbps: 12)
        )

        let store1 = EncryptedConfigStore(fileURL: fileURL, keyProvider: keyProvider)
        #expect(try store1.loadDevices().isEmpty)

        try store1.upsertDevice(device)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        // Verify the on-disk payload is encrypted and does not leak plaintext strings.
        let rawCiphertext = try Data(contentsOf: fileURL)
        #expect(!rawCiphertext.isEmpty)
        let rawString = String(data: rawCiphertext, encoding: .utf8) ?? ""
        #expect(!rawString.contains("100.101.102.103"))
        #expect(!rawString.contains("Pixel 8 Pro"))

        // Re-instantiate store with the same file & keyProvider to simulate app restart.
        let store2 = EncryptedConfigStore(fileURL: fileURL, keyProvider: keyProvider)
        let loaded = try store2.loadDevices()
        #expect(loaded.count == 1)
        #expect(loaded.first?.id == device.id)
        #expect(loaded.first?.hardwareSerial == "R5CR123456A")
        #expect(loaded.first?.tailscaleIP == "100.101.102.103")
        #expect(loaded.first?.localWiFiIP == "192.168.1.42")
        #expect(loaded.first?.lastBootID == "boot-id-1")
        #expect(loaded.first?.preferences == device.preferences)

        // Wrong key cannot decrypt.
        let wrongKeyStore = EncryptedConfigStore(
            fileURL: fileURL,
            keyProvider: InMemoryKeyProvider(initialKey: SymmetricKey(size: .bits256))
        )
        #expect(throws: (any Error).self) {
            try wrongKeyStore.loadDevices()
        }

        // Removal persists and removing missing ID throws deviceNotFound.
        try store2.removeDevice(id: device.id)
        let store3 = EncryptedConfigStore(fileURL: fileURL, keyProvider: keyProvider)
        #expect(try store3.loadDevices().isEmpty)
        #expect(throws: TailDroidError.deviceNotFound(id: device.id)) {
            try store3.removeDevice(id: device.id)
        }
    }

    // MARK: - NetworkSecurityValidator

    @Test
    func networkSecurityValidatorAcceptsTailscaleRanges() throws {
        // 100.64.0.0/10 boundaries and typical addresses
        #expect(NetworkSecurityValidator.isTailscaleIPv4("100.64.0.1"))
        #expect(NetworkSecurityValidator.isTailscaleIPv4("100.100.100.100"))
        #expect(NetworkSecurityValidator.isTailscaleIPv4("100.127.255.254"))
        #expect(!NetworkSecurityValidator.isTailscaleIPv4("100.63.255.255"))
        #expect(!NetworkSecurityValidator.isTailscaleIPv4("100.128.0.1"))

        // Tailscale IPv6 fd7a:115c:a1e0::/48
        #expect(NetworkSecurityValidator.isTailscaleIPv6("fd7a:115c:a1e0::1"))
        #expect(NetworkSecurityValidator.isTailscaleIPv6("fd7a:115c:a1e0:ab12::34"))
        #expect(!NetworkSecurityValidator.isTailscaleIPv6("fd7a:115c:a1e1::1"))

        try NetworkSecurityValidator.validateRemoteADBHost("100.64.0.1:5555", mode: .tailscale)
        try NetworkSecurityValidator.validateRemoteADBHost("100.127.1.2", mode: .tailscale)
        try NetworkSecurityValidator.validateRemoteADBHost("[fd7a:115c:a1e0::1]:5555", mode: .tailscale)
        try NetworkSecurityValidator.validateRemoteADBHost("fd7a:115c:a1e0::1", mode: .tailscale)
    }

    @Test
    func networkSecurityValidatorAcceptsPrivateLANForLocalWiFi() throws {
        try NetworkSecurityValidator.validateRemoteADBHost("10.0.0.15:5555", mode: .localWiFi)
        try NetworkSecurityValidator.validateRemoteADBHost("172.16.0.1:5555", mode: .localWiFi)
        try NetworkSecurityValidator.validateRemoteADBHost("172.31.255.254:5555", mode: .localWiFi)
        try NetworkSecurityValidator.validateRemoteADBHost("192.168.1.50:5555", mode: .localWiFi)
        try NetworkSecurityValidator.validateRemoteADBHost("169.254.10.20:5555", mode: .localWiFi)

        // Out-of-range 172.15 / 172.32 are public IPs
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("172.15.0.1:5555", mode: .localWiFi)
        }
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("172.32.0.1:5555", mode: .localWiFi)
        }
    }

    @Test
    func networkSecurityValidatorRejectsPublicIPsSoPort5555IsNeverExposed() throws {
        let publicIPs = ["8.8.8.8", "1.1.1.1", "203.0.113.5", "93.184.216.34", "2001:4860:4860::8888"]

        for ip in publicIPs {
            #expect(!NetworkSecurityValidator.isTailscaleIPv4(ip))
            #expect(!NetworkSecurityValidator.isTailscaleIPv6(ip))
            #expect(!NetworkSecurityValidator.isPrivateLANIPv4(ip))

            let target = ip.contains(":") ? "[\(ip)]:5555" : "\(ip):5555"
            #expect(throws: (any Error).self) {
                try NetworkSecurityValidator.validateRemoteADBHost(target, mode: .tailscale)
            }
            #expect(throws: (any Error).self) {
                try NetworkSecurityValidator.validateRemoteADBHost(target, mode: .localWiFi)
            }
        }

        // Private LAN IP is not accepted as .tailscale, and Tailscale CGNAT IP is not accepted as .localWiFi.
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("192.168.1.50:5555", mode: .tailscale)
        }
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("100.64.0.1:5555", mode: .localWiFi)
        }

        // USB mode accepts hardware serials but rejects IPs / host:port.
        try NetworkSecurityValidator.validateRemoteADBHost("R5CR123456A", mode: .usb)
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("192.168.1.50", mode: .usb)
        }
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("100.64.0.1:5555", mode: .usb)
        }
        #expect(throws: (any Error).self) {
            try NetworkSecurityValidator.validateRemoteADBHost("anything", mode: .disconnected)
        }
    }

    // MARK: - DeviceIdentityValidator

    @Test
    func deviceIdentityValidatorRejectsMismatchAndRevokesPairing() async throws {
        let adb = MockADBService()
        let fileURL = tempDir.appendingPathComponent("identity-devices.enc", isDirectory: false)
        let store = EncryptedConfigStore(fileURL: fileURL, keyProvider: InMemoryKeyProvider())

        let expectedDevice = PairedDevice(
            serial: "R5CR123456A",
            hardwareSerial: "R5CR123456A",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.10.20",
            localWiFiIP: "192.168.1.77",
            adbPort: 5555,
            isPaired: true
        )
        try store.upsertDevice(expectedDevice)

        let target = "100.64.10.20:5555"
        let validator = DeviceIdentityValidator(adb: adb)

        // Exact serial match succeeds.
        adb.setProperty("R5CR123456A", for: target, property: "ro.serialno")
        adb.setProperty("Pixel 8", for: target, property: "ro.product.model")
        #expect(try await validator.validateIdentity(target: target, expectedDevice: expectedDevice))

        // Mismatched serial is rejected even if model matches.
        adb.setProperty("DIFFERENT_SERIAL", for: target, property: "ro.serialno")
        #expect(try await !validator.validateIdentity(target: target, expectedDevice: expectedDevice))

        // Fallback to ro.boot.serialno when ro.serialno is empty.
        adb.setProperty("", for: target, property: "ro.serialno")
        adb.setProperty("R5CR123456A", for: target, property: "ro.boot.serialno")
        #expect(try await validator.validateIdentity(target: target, expectedDevice: expectedDevice))

        // Revoking pairing disconnects both Tailscale and Wi-Fi ADB targets and deletes from store.
        try await validator.revokePairing(deviceID: expectedDevice.id, adb: adb, store: store)
        #expect(adb.disconnectCalls.contains("100.64.10.20:5555"))
        #expect(adb.disconnectCalls.contains("192.168.1.77:5555"))
        #expect(try store.loadDevices().isEmpty)
    }
}
