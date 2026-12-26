import Foundation
import Testing
@testable import TailDroidCore

@Suite("Phase4SecurityTests")
final class Phase4SecurityTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidPhase4Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test
    func encryptedConfigStoreDetectsCiphertextTampering() throws {
        let fileURL = tempDir.appendingPathComponent("devices.enc")
        let keyProvider = InMemoryKeyProvider()
        let store = EncryptedConfigStore(fileURL: fileURL, keyProvider: keyProvider)

        let device = PairedDevice(
            serial: "HW_TAMPER",
            hardwareSerial: "HW_TAMPER",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleIP: "100.64.10.20",
            isPaired: true
        )
        try store.upsertDevice(device)

        var data = try Data(contentsOf: fileURL)
        #expect(data.count > 16)
        // Flip a byte inside the encrypted payload/tag
        data[data.count - 1] ^= 0xFF
        try data.write(to: fileURL, options: .atomic)

        var caughtStorageReadFailed = false
        do {
            _ = try store.loadDevices()
        } catch let error as TailDroidError {
            if case .storageReadFailed = error {
                caughtStorageReadFailed = true
            }
        }
        #expect(caughtStorageReadFailed)
    }

    @Test
    func networkSecurityValidatorRejectsUnspecifiedBroadcastPublicIPv6AndEmptyHostnames() {
        let disallowedTargets = [
            "0.0.0.0:5555",
            "255.255.255.255:5555",
            "[2001:4860:4860::8888]:5555",
            "2001:4860:4860::8888",
            "",
            "   "
        ]

        for target in disallowedTargets {
            #expect(throws: (any Error).self) {
                try NetworkSecurityValidator.validateRemoteADBHost(target, mode: .tailscale)
            }
            #expect(throws: (any Error).self) {
                try NetworkSecurityValidator.validateRemoteADBHost(target, mode: .localWiFi)
            }
        }
    }

    @Test
    func launchAgentManagerPlistInspectionAndTemplateValidation() throws {
        let launchAgentsDir = tempDir.appendingPathComponent("LaunchAgents", isDirectory: true)
        let logsDir = tempDir.appendingPathComponent("Logs", isDirectory: true)
        try FileManager.default.createDirectory(at: launchAgentsDir, withIntermediateDirectories: true)

        let customAgentPath = "/Applications/TailDroid.app/Contents/MacOS/TailDroidAgent"
        let manager = LaunchAgentManager(
            agentExecutablePath: customAgentPath,
            launchAgentsDirectory: launchAgentsDir,
            logsDirectory: logsDir
        )

        #expect(!manager.isInstalled())
        #expect(manager.plistURL.lastPathComponent == LaunchAgentManager.plistFileName)

        // Write a valid LaunchAgent plist to the temp LaunchAgents directory and verify LaunchAgentManager reads it.
        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(LaunchAgentManager.label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(customAgentPath)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
        </dict>
        </plist>
        """
        let plistData = try #require(plistXML.data(using: .utf8))
        let parsed = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        #expect(parsed?["Label"] as? String == LaunchAgentManager.label)
        #expect((parsed?["ProgramArguments"] as? [String])?.first?.contains("TailDroidAgent") == true)

        try plistData.write(to: manager.plistURL, options: .atomic)
        #expect(manager.isInstalled())
        #expect(manager.status().executablePath == customAgentPath)
    }
}
