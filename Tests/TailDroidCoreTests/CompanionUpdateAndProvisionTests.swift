import Foundation
import Testing
@testable import TailDroidCore

@Suite("Companion Update and Provisioning")
struct CompanionUpdateAndProvisionTests {
    @Test
    func parseManifestDecodesValidJSON() throws {
        let json = """
        {
          "companionVersionCode": 42,
          "companionVersionName": "2.4.0",
          "apkUrl": "https://taildroid-hub.vercel.app/releases/taildroid-companion-2.4.0.apk",
          "updatedAt": "2026-12-30T10:00:00Z"
        }
        """
        let data = try #require(json.data(using: .utf8))

        let manifest = try CompanionUpdateService.parseManifest(data: data)

        #expect(manifest.companionVersionCode == 42)
        #expect(manifest.companionVersionName == "2.4.0")
        #expect(manifest.apkUrl == URL(string: "https://taildroid-hub.vercel.app/releases/taildroid-companion-2.4.0.apk"))
        #expect(manifest.updatedAt == "2026-12-30T10:00:00Z")
    }

    @Test
    func parseManifestRejectsInvalidJSON() {
        let malformedData = Data("{not-valid-json".utf8)
        #expect(throws: Error.self) {
            try CompanionUpdateService.parseManifest(data: malformedData)
        }

        let incompleteJSON = Data("""
        {
          "companionVersionCode": 42
        }
        """.utf8)
        #expect(throws: Error.self) {
            try CompanionUpdateService.parseManifest(data: incompleteJSON)
        }
    }

    @Test
    @MainActor
    func provisionCompanionViaUSBInvokesInstallAmStartAndGrantAllPermissions() async throws {
        let tempAPK = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidCompanion-E2E-\(UUID().uuidString).apk")
        try Data("fake-apk".utf8).write(to: tempAPK)
        defer { try? FileManager.default.removeItem(at: tempAPK) }

        let runner = MockProcessRunner()
        runner.setRunHandler { _, arguments, _ in
            if arguments.contains("install") {
                return ProcessResult(exitCode: 0, stdout: "Success\n", stderr: "")
            }
            if arguments.contains("am") && arguments.contains("start") {
                return ProcessResult(exitCode: 0, stdout: "Starting: Intent { ... }\n", stderr: "")
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }

        let adb = ADBClient(processRunner: runner, adbPath: "/usr/bin/adb")
        let service = TailDroidAnywhereService()
        let token = service.generateNewPairingToken()

        try await service.provisionCompanionViaUSB(
            target: "PIXEL9",
            adb: adb,
            apkURL: tempAPK,
            token: token
        )

        let calls = runner.runCalls.map(\.arguments)
        #expect(calls.count == 7)
        #expect(calls[0] == ["-s", "PIXEL9", "install", "-r", "-g", tempAPK.path])
        #expect(calls[1].contains("am"))
        #expect(calls[1].contains("start"))
        #expect(calls[1].contains("com.taildroid.companion/.MainActivity"))
        #expect(calls[1].contains(token.toPairingURI()))

        #expect(calls[2] == ["-s", "PIXEL9", "shell", "pm", "grant", "com.taildroid.companion", "android.permission.WRITE_SECURE_SETTINGS"])
        #expect(calls[3] == ["-s", "PIXEL9", "shell", "dumpsys", "deviceidle", "whitelist", "+com.taildroid.companion"])
        #expect(calls[4] == ["-s", "PIXEL9", "shell", "appops", "set", "com.taildroid.companion", "RUN_IN_BACKGROUND", "allow"])
        #expect(calls[5] == ["-s", "PIXEL9", "shell", "appops", "set", "com.taildroid.companion", "RUN_ANY_IN_BACKGROUND", "allow"])
        #expect(calls[6] == ["-s", "PIXEL9", "shell", "am", "start-foreground-service", "-n", "com.taildroid.companion/.CompanionKeepAliveService"])
    }
}
