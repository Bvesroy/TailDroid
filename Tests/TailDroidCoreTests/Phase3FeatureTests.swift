import Foundation
import Testing
@testable import TailDroidCore

@Suite("Phase3FeatureTests")
final class Phase3FeatureTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidPhase3Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - ADBClient Phase 3 Parsing & Commands

    @Test
    func adbClientParseNotificationsExtractsValidRecordsAndFiltersEmptyNoise() {
        let dumpsys = """
        Notification List:
          NotificationRecord(0x12345678: pkg=com.whatsapp user=UserHandle{0} id=101 tag=null key=0|com.whatsapp|101|null|10123: Notification(channel=default))
            extras={
              android.title=String (Alice)
              android.text=String (Hey, are you free?)
            }
          NotificationRecord(0xabcdef01: pkg=android user=UserHandle{0} id=0 tag=null key=0|android|0|null|1000: Notification(channel=system))
            extras={
              android.title=String ()
              android.text=String ()
            }
          NotificationRecord(0x99887766: pkg=com.google.android.gm user=UserHandle{0} id=202 tag=null key=0|com.google.android.gm|202|null|10150: Notification(channel=mail))
            extras={
              android.title=String (Flight Confirmation)
              android.text=String (Your flight departs at 18:30)
            }
        """

        let parsed = ADBClient.parseNotifications(from: dumpsys)
        #expect(parsed.count == 2)

        #expect(parsed[0].id == "0|com.whatsapp|101|null|10123")
        #expect(parsed[0].packageName == "com.whatsapp")
        #expect(parsed[0].title == "Alice")
        #expect(parsed[0].text == "Hey, are you free?")

        #expect(parsed[1].id == "0|com.google.android.gm|202|null|10150")
        #expect(parsed[1].packageName == "com.google.android.gm")
        #expect(parsed[1].title == "Flight Confirmation")
        #expect(parsed[1].text == "Your flight departs at 18:30")
    }

    @Test
    func adbClientListInstalledPackagesAndLaunchApp() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/usr/local/bin/adb")
        let target = "100.64.10.20:5555"

        runner.setRunHandler { _, args, _ in
            if args.contains("pm") {
                return ProcessResult(
                    exitCode: 0,
                    stdout: "package:com.whatsapp\npackage:com.android.chrome\npackage:org.mozilla.firefox\n",
                    stderr: ""
                )
            }
            return ProcessResult(exitCode: 0, stdout: "Events injected: 1\n", stderr: "")
        }

        let packages = try await adb.listInstalledPackages(target: target)
        #expect(packages == ["com.android.chrome", "com.whatsapp", "org.mozilla.firefox"])
        #expect(runner.runCalls.first?.arguments == ["-s", target, "shell", "pm", "list", "packages", "-3"])

        try await adb.launchApp(target: target, packageName: "com.whatsapp")
        #expect(
            runner.runCalls.last?.arguments ==
                ["-s", target, "shell", "monkey", "-p", "com.whatsapp", "-c", "android.intent.category.LAUNCHER", "1"]
        )

        // Invalid/unsafe package name must be rejected.
        await #expect(throws: (any Error).self) {
            try await adb.launchApp(target: target, packageName: "com.bad;rm -rf /")
        }
    }

    // MARK: - Backward-Compatible Codable

    @Test
    func pairedDeviceAndPreferencesBackwardCompatibleCodable() throws {
        let legacyDeviceJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "serial": "USB123",
          "name": "Legacy Pixel",
          "model": "Pixel 7",
          "adbPort": 5555,
          "isPaired": true,
          "autoConnect": true
        }
        """
        let data = Data(legacyDeviceJSON.utf8)
        let decoded = try JSONDecoder().decode(PairedDevice.self, from: data)
        #expect(decoded.pinnedApps.isEmpty)
        #expect(!decoded.preferences.notificationMirroring)
        #expect(decoded.preferences.streamMode == .mirror)
    }

    // MARK: - ConnectionManager Phase 3 Continuity Actions

    @Test @MainActor
    func connectionManagerLaunchAppUpdatePinnedAppsAndFetchNotifications() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.30.40:5555"
        let device = PairedDevice(
            serial: "HW_P3",
            hardwareSerial: "HW_P3",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.30.40",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)
        adb.setProperty("HW_P3", for: target, property: "ro.serialno")
        adb.setNotifications(
            [
                AndroidNotification(
                    id: "n1",
                    packageName: "com.whatsapp",
                    title: "Bob",
                    text: "Ping!"
                )
            ],
            for: target
        )
        adb.setInstalledPackages(["com.whatsapp", "com.slack"], for: target)

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)
        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))

        let notifications = try await manager.fetchNotifications(deviceID: device.id)
        #expect(notifications.count == 1)
        #expect(notifications.first?.title == "Bob")

        let packages = try await manager.listInstalledPackages(deviceID: device.id)
        #expect(packages == ["com.whatsapp", "com.slack"])

        try await manager.launchApp(deviceID: device.id, packageName: "com.whatsapp", launchScrcpy: true)
        #expect(adb.launchAppCalls.count == 1)
        #expect(adb.launchAppCalls.first?.packageName == "com.whatsapp")
        #expect(scrcpy.isRunning(for: target) != nil)

        let pinned = [PinnedApp(name: "WhatsApp", packageName: "com.whatsapp")]
        await manager.updatePinnedApps(deviceID: device.id, pinnedApps: pinned)
        #expect(manager.devices.first?.pinnedApps == pinned)
        #expect(try store.loadDevices().first?.pinnedApps == pinned)
    }
}
