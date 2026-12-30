import CoreGraphics
import Foundation
import Testing
@testable import TailDroidCore

@Suite("TailDroidAnywhereTests")
struct TailDroidAnywhereTests {
    // MARK: - Pairing Token URI Round-Trip & Expiry

    @Test
    func pairingTokenURIRoundTripPreservesAllFields() {
        let deviceID = UUID()
        let expiresAt = Date(timeIntervalSince1970: 1_800_000_000.25)
        let token = AnywherePairingToken(
            deviceID: deviceID,
            pairingCode: "482910",
            hmacSecret: "deadbeef0123456789abcdef",
            signallingURL: "wss://signal.taildroid.example/ws",
            hotspotSSID: "MacBook-Hotspot",
            expiresAt: expiresAt
        )

        let uri = token.toPairingURI()
        #expect(uri.hasPrefix("taildroid://pair?"))

        let decoded = AnywherePairingToken.fromPairingURI(uri)
        #expect(decoded != nil)
        #expect(decoded?.deviceID == deviceID)
        #expect(decoded?.pairingCode == "482910")
        #expect(decoded?.hmacSecret == "deadbeef0123456789abcdef")
        #expect(decoded?.signallingURL == "wss://signal.taildroid.example/ws")
        #expect(decoded?.hotspotSSID == "MacBook-Hotspot")
        #expect(abs((decoded?.expiresAt.timeIntervalSince1970 ?? 0) - expiresAt.timeIntervalSince1970) < 0.001)
    }

    @Test
    func pairingTokenURIRoundTripWithoutHotspotSSID() {
        let token = AnywherePairingToken(
            deviceID: UUID(),
            pairingCode: "123456",
            hmacSecret: "secret-abc",
            signallingURL: "wss://relay.example.com",
            hotspotSSID: nil,
            expiresAt: Date(timeIntervalSince1970: 1_800_000_500)
        )

        let decoded = AnywherePairingToken.fromPairingURI(token.toPairingURI())
        #expect(decoded?.hotspotSSID == nil)
        #expect(decoded?.deviceID == token.deviceID)
        #expect(decoded?.pairingCode == "123456")
    }

    @Test
    func pairingTokenFromInvalidURIReturnsNil() {
        #expect(AnywherePairingToken.fromPairingURI("https://example.com/pair") == nil)
        #expect(AnywherePairingToken.fromPairingURI("taildroid://other?code=123") == nil)
        #expect(AnywherePairingToken.fromPairingURI("taildroid://pair?deviceId=not-a-uuid&code=123") == nil)
        #expect(AnywherePairingToken.fromPairingURI("taildroid://pair") == nil)
    }

    @Test
    func pairingTokenExpiryChecks() {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let token = AnywherePairingToken(
            deviceID: UUID(),
            pairingCode: "999000",
            hmacSecret: "secret",
            signallingURL: "wss://signal.example.com",
            expiresAt: baseDate.addingTimeInterval(60)
        )

        #expect(token.isExpired(at: baseDate) == false)
        #expect(token.isExpired(at: baseDate.addingTimeInterval(59.9)) == false)
        #expect(token.isExpired(at: baseDate.addingTimeInterval(60)) == true)
        #expect(token.isExpired(at: baseDate.addingTimeInterval(120)) == true)

        let alreadyExpired = AnywherePairingToken(
            deviceID: UUID(),
            pairingCode: "000111",
            hmacSecret: "secret",
            signallingURL: "wss://signal.example.com",
            expiresAt: Date().addingTimeInterval(-10)
        )
        #expect(alreadyExpired.isExpired == true)
    }

    // MARK: - QR Code Generation

    @Test
    func generateQRCodeCGImageProducesValidImage() {
        let image = TailDroidAnywhereService.generateQRCodeCGImage(
            from: "taildroid://pair?deviceId=\(UUID().uuidString)&code=123456",
            scale: 6
        )
        #expect(image != nil)
        #expect((image?.width ?? 0) > 0)
        #expect((image?.height ?? 0) > 0)
    }

    @Test
    func generateQRCodeCGImageRejectsEmptyStringOrNonPositiveScale() {
        #expect(TailDroidAnywhereService.generateQRCodeCGImage(from: "", scale: 6) == nil)
        #expect(TailDroidAnywhereService.generateQRCodeCGImage(from: "taildroid://pair", scale: 0) == nil)
        #expect(TailDroidAnywhereService.generateQRCodeCGImage(from: "taildroid://pair", scale: -2) == nil)
    }

    // MARK: - Config Persistence

    @Test
    @MainActor
    func anywhereServerConfigPersistsUnderExpectedUserDefaultsKey() throws {
        let suiteName = "TailDroidAnywhereTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let service = TailDroidAnywhereService(userDefaults: defaults)
        service.config = AnywhereServerConfig(
            enabled: true,
            signallingURL: "wss://signal.taildroid.io",
            turnServerURL: "turn:turn.taildroid.io:3478",
            turnUsername: "taildroid-user",
            turnCredential: "taildroid-pass",
            autoProvisionCompanion: false
        )

        #expect(AnywhereServerConfig.userDefaultsKey == "TailDroid.AnywhereConfig")
        let storedData = defaults.data(forKey: "TailDroid.AnywhereConfig")
        #expect(storedData != nil)

        let reloadedService = TailDroidAnywhereService(userDefaults: defaults)
        #expect(reloadedService.config == service.config)
    }

    // MARK: - USB Provisioning

    @Test
    @MainActor
    func provisionCompanionViaUSBThrowsClearErrorWhenAPKMissing() async {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/usr/bin/adb")
        let service = TailDroidAnywhereService()
        let token = service.generateNewPairingToken()

        do {
            try await service.provisionCompanionViaUSB(
                target: "SERIAL123",
                adb: adb,
                apkURL: nil,
                token: token
            )
            Issue.record("Expected missing APK error when apkURL is nil")
        } catch let error as TailDroidError {
            guard case let .invalidInput(field, reason) = error else {
                Issue.record("Unexpected TailDroidError: \(error)")
                return
            }
            #expect(field == "apkURL")
            #expect(reason.lowercased().contains("apk"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }

        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("nonexistent-\(UUID().uuidString).apk")
        do {
            try await service.provisionCompanionViaUSB(
                target: "SERIAL123",
                adb: adb,
                apkURL: missingURL,
                token: token
            )
            Issue.record("Expected missing APK error when apkURL does not exist on disk")
        } catch let error as TailDroidError {
            guard case let .invalidInput(field, _) = error else {
                Issue.record("Unexpected TailDroidError: \(error)")
                return
            }
            #expect(field == "apkURL")
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }

        #expect(runner.runCalls.isEmpty)
    }

    @Test
    @MainActor
    func provisionCompanionViaUSBInstallsAPKAndLaunchesMainActivity() async throws {
        let tempAPK = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidCompanion-\(UUID().uuidString).apk")
        try Data("fake-apk".utf8).write(to: tempAPK)
        defer { try? FileManager.default.removeItem(at: tempAPK) }

        let runner = MockProcessRunner()
        runner.setRunHandler { _, arguments, _ in
            if arguments.contains("install") {
                return ProcessResult(exitCode: 0, stdout: "Success\n", stderr: "")
            }
            return ProcessResult(exitCode: 0, stdout: "Starting: Intent { ... }\n", stderr: "")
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

        #expect(runner.runCalls.count == 7)
        #expect(runner.runCalls[0].arguments == ["-s", "PIXEL9", "install", "-r", "-g", tempAPK.path])
        #expect(runner.runCalls[1].arguments.contains("com.taildroid.companion/.MainActivity"))
        #expect(runner.runCalls[1].arguments.contains(token.toPairingURI()))
        #expect(runner.runCalls[2].arguments.contains("android.permission.WRITE_SECURE_SETTINGS"))
    }
}
