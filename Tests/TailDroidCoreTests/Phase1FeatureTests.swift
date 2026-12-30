import Foundation
import Testing
@testable import TailDroidCore

@Suite("Phase1FeatureTests")
final class Phase1FeatureTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidPhase1Tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - ScrcpyManager StreamMode Arguments

    @Test
    func scrcpyBuildArgumentsForMirrorMode() {
        var prefs = DisplayPreferences.default
        prefs.streamMode = .mirror
        prefs.maxSize = 1600
        prefs.maxFPS = 60
        prefs.videoBitRateMbps = 8
        prefs.videoCodec = .h265
        prefs.lowLatencyMode = true
        prefs.alwaysOnTop = true
        prefs.audioEnabled = true

        let args = ScrcpyManager.buildArguments(target: "100.64.1.1:5555", preferences: prefs)
        #expect(args.contains("--serial"))
        #expect(args.contains("100.64.1.1:5555"))
        #expect(args.contains("--render-driver=metal"))
        #expect(args.contains("--always-on-top"))
        #expect(args.contains("--video-codec=h265"))
        #expect(args.contains("--max-size"))
        #expect(args.contains("1600"))
        #expect(args.contains("--max-fps"))
        #expect(args.contains("60"))
        #expect(args.contains("--video-bit-rate"))
        #expect(args.contains("8M"))
        #expect(args.contains("--video-buffer=0"))
        #expect(args.contains("--video-codec-options=i-frame-interval=1"))
        #expect(!args.contains("--no-video"))
        #expect(!args.contains("--video-source=camera"))
    }

    @Test
    func scrcpyBuildArgumentsForAudioOnlyMode() {
        var prefs = DisplayPreferences.default
        prefs.streamMode = .audioOnly
        prefs.audioEnabled = false // Should still not pass --no-audio in audioOnly mode
        prefs.lowLatencyMode = true

        let args = ScrcpyManager.buildArguments(target: "100.64.1.1:5555", preferences: prefs)
        #expect(args.contains("--serial"))
        #expect(args.contains("100.64.1.1:5555"))
        #expect(args.contains("--no-video"))
        #expect(!args.contains("--no-audio"))
        #expect(!args.contains("--max-size"))
        #expect(!args.contains("--max-fps"))
        #expect(!args.contains("--video-bit-rate"))
        #expect(!args.contains(where: { $0.hasPrefix("--video-codec=") }))
        #expect(!args.contains(where: { $0.hasPrefix("--video-buffer") }))
        #expect(!args.contains(where: { $0.hasPrefix("--video-codec-options") }))
    }

    @Test
    func scrcpyBuildArgumentsForCameraMode() {
        var prefs = DisplayPreferences.default
        prefs.streamMode = .camera
        prefs.maxFPS = 30
        prefs.videoBitRateMbps = 6
        prefs.videoCodec = .h264

        let args = ScrcpyManager.buildArguments(target: "100.64.1.1:5555", preferences: prefs)
        #expect(args.contains("--serial"))
        #expect(args.contains("100.64.1.1:5555"))
        #expect(args.contains("--video-source=camera"))
        #expect(args.contains("--render-driver=metal"))
        #expect(args.contains("--video-codec=h264"))
        #expect(args.contains("--max-fps"))
        #expect(args.contains("30"))
        #expect(args.contains("--video-bit-rate"))
        #expect(args.contains("6M"))
        #expect(!args.contains("--no-video"))
    }

    // MARK: - ADBClient Phase 1 Actions

    @Test
    func adbClientSendKeyEventAndAutoRotation() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/usr/local/bin/adb")
        let target = "100.64.10.1:5555"

        try await adb.sendKeyEvent(target: target, keyEvent: .power)
        try await adb.sendKeyEvent(target: target, keyEvent: .home)
        try await adb.setAutoRotation(target: target, enabled: true)
        try await adb.setAutoRotation(target: target, enabled: false)

        let calls = runner.runCalls
        #expect(calls.count == 4)
        #expect(calls[0].arguments == ["-s", target, "shell", "input", "keyevent", "26"])
        #expect(calls[1].arguments == ["-s", target, "shell", "input", "keyevent", "3"])
        #expect(calls[2].arguments == ["-s", target, "shell", "settings", "put", "system", "accelerometer_rotation", "1"])
        #expect(calls[3].arguments == ["-s", target, "shell", "settings", "put", "system", "accelerometer_rotation", "0"])
    }

    @Test
    func adbClientInstallAPKValidationAndExecution() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/usr/local/bin/adb")
        let target = "100.64.10.1:5555"

        // Rejects non-.apk file
        let txtURL = tempDir.appendingPathComponent("not-an-app.txt")
        try Data("hello".utf8).write(to: txtURL)
        await #expect(throws: (any Error).self) {
            try await adb.installAPK(target: target, apkURL: txtURL)
        }

        // Rejects missing .apk file
        let missingAPK = tempDir.appendingPathComponent("missing.apk")
        await #expect(throws: (any Error).self) {
            try await adb.installAPK(target: target, apkURL: missingAPK)
        }

        // Succeeds on valid .apk when adb reports Success
        let validAPK = tempDir.appendingPathComponent("sample.apk")
        try Data("apk-bytes".utf8).write(to: validAPK)
        runner.setRunHandler { _, _, _ in
            ProcessResult(exitCode: 0, stdout: "Performing Streamed Install\nSuccess\n", stderr: "")
        }
        try await adb.installAPK(target: target, apkURL: validAPK)
        #expect(runner.runCalls.last?.arguments == ["-s", target, "install", "-r", "-g", validAPK.path])
        #expect(runner.runCalls.last?.timeout == 120)

        // Throws adbCommandFailed on install failure output
        runner.setRunHandler { _, _, _ in
            ProcessResult(exitCode: 1, stdout: "Failure [INSTALL_FAILED_INVALID_APK]", stderr: "")
        }
        await #expect(throws: (any Error).self) {
            try await adb.installAPK(target: target, apkURL: validAPK)
        }
    }

    @Test
    func adbClientRestartADBServer() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/usr/local/bin/adb")

        try await adb.restartADBServer()

        let calls = runner.runCalls
        #expect(calls.count == 2)
        #expect(calls[0].arguments == ["kill-server"])
        #expect(calls[1].arguments == ["start-server"])
    }

    // MARK: - ConnectionManager Phase 1 Actions

    @Test @MainActor
    func connectionManagerHardwareActionsAPKInstallAndRestartADBServer() async throws {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let networkMonitor = MockNetworkMonitor(isNetworkAvailable: true)
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )

        let target = "100.64.20.30:5555"
        let device = PairedDevice(
            serial: "HW_P1",
            hardwareSerial: "HW_P1",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.20.30",
            adbPort: 5555,
            isPaired: true,
            autoConnect: true
        )
        try store.upsertDevice(device)
        adb.setProperty("HW_P1", for: target, property: "ro.serialno")

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: networkMonitor
        )
        await manager.connect(deviceID: device.id, launchScrcpy: false)
        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))

        try await manager.sendKeyEvent(deviceID: device.id, keyEvent: .volumeUp)
        try await manager.setAutoRotation(deviceID: device.id, enabled: true)

        let apkURL = tempDir.appendingPathComponent("app.apk")
        try Data("apk".utf8).write(to: apkURL)
        try await manager.installAPK(deviceID: device.id, apkURL: apkURL)

        #expect(adb.keyEventCalls.count == 1)
        #expect(adb.keyEventCalls.first?.target == target)
        #expect(adb.keyEventCalls.first?.keyEvent == .volumeUp)
        #expect(adb.autoRotationCalls.count == 1)
        #expect(adb.autoRotationCalls.first?.enabled == true)
        #expect(adb.installAPKCalls.count == 1)
        #expect(adb.installAPKCalls.first?.apkURL == apkURL)

        // Restart ADB server resets and reconnects autoConnect devices
        try await manager.restartADBServer()
        #expect(adb.restartADBServerCalls == 1)
        #expect(manager.states[device.id] == .connected(mode: .tailscale, target: target))
    }
}
