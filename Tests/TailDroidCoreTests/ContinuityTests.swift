import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import TailDroidCore

@Suite("ContinuityTests")
struct ContinuityTests {
    // MARK: - 1. App Bubbles

    @Test
    @MainActor
    func appBubbleBuildArgumentsIncludesDisplayAppTitleAndWindowGeometry() {
        let config = VirtualDisplayConfiguration(
            width: 1080,
            height: 1920,
            dpi: 420,
            fps: 60,
            alwaysOnTop: true,
            borderless: false,
            windowX: 120,
            windowY: 80,
            windowWidth: 420,
            windowHeight: 760
        )

        let args = AppBubbleManager.buildBubbleArguments(
            target: "10.147.15.231:5555",
            packageName: "com.whatsapp",
            displayName: "WhatsApp",
            config: config
        )

        #expect(args.contains("--new-display=1080x1920/420"))
        #expect(args.contains("--start-app=com.whatsapp"))
        #expect(args.contains("--window-title=WhatsApp"))
        #expect(args.contains("--always-on-top"))
        #expect(args.contains("--window-x=120"))
        #expect(args.contains("--window-y=80"))
        #expect(args.contains("--window-width=420"))
        #expect(args.contains("--window-height=760"))
        #expect(args.contains("--no-audio"))
    }

    @Test
    func bubbleCornerSnapOriginMathComputesMarginsAndCenter() {
        let screen = CGRect(x: 100, y: 50, width: 1440, height: 900)
        let windowSize = (width: 420, height: 760)

        #expect(AppBubbleManager.origin(for: .free, windowSize: windowSize, screenFrame: screen) == nil)

        let topLeft = AppBubbleManager.origin(for: .topLeft, windowSize: windowSize, screenFrame: screen)
        #expect(topLeft?.x == 116)
        #expect(topLeft?.y == 66)

        let topRight = AppBubbleManager.origin(for: .topRight, windowSize: windowSize, screenFrame: screen)
        #expect(topRight?.x == 1104)
        #expect(topRight?.y == 66)

        let bottomLeft = AppBubbleManager.origin(for: .bottomLeft, windowSize: windowSize, screenFrame: screen)
        #expect(bottomLeft?.x == 116)
        #expect(bottomLeft?.y == 174)

        let bottomRight = AppBubbleManager.origin(for: .bottomRight, windowSize: windowSize, screenFrame: screen)
        #expect(bottomRight?.x == 1104)
        #expect(bottomRight?.y == 174)

        let center = AppBubbleManager.origin(for: .center, windowSize: windowSize, screenFrame: screen)
        #expect(center?.x == 610)
        #expect(center?.y == 120)
    }

    @Test
    func virtualDisplayConfigurationDecodesLegacyJSONWithoutCornerSnapOrAudioEnabled() throws {
        let legacyJSON = """
        {
            "width": 1080,
            "height": 1920,
            "dpi": 420,
            "fps": 60,
            "alwaysOnTop": true,
            "borderless": false,
            "windowWidth": 420,
            "windowHeight": 760
        }
        """

        let decoded = try JSONDecoder().decode(VirtualDisplayConfiguration.self, from: Data(legacyJSON.utf8))
        #expect(decoded.width == 1080)
        #expect(decoded.height == 1920)
        #expect(decoded.cornerSnap == .free)
        #expect(decoded.audioEnabled == false)

        let modernJSON = """
        {
            "width": 1080,
            "height": 1920,
            "dpi": 420,
            "fps": 60,
            "alwaysOnTop": true,
            "borderless": false,
            "cornerSnap": "topRight",
            "audioEnabled": true
        }
        """

        let modernDecoded = try JSONDecoder().decode(VirtualDisplayConfiguration.self, from: Data(modernJSON.utf8))
        #expect(modernDecoded.cornerSnap == .topRight)
        #expect(modernDecoded.audioEnabled == true)
    }

    @Test
    @MainActor
    func appBubbleBuildArgumentsPassesAudioFlagsWhenAudioEnabled() {
        let configWithAudio = VirtualDisplayConfiguration(
            preset: .compact,
            audioEnabled: true
        )
        let argsFromConfig = AppBubbleManager.buildBubbleArguments(
            target: "10.147.15.231:5555",
            packageName: "com.spotify.music",
            displayName: "Spotify",
            config: configWithAudio
        )
        #expect(argsFromConfig.contains("--audio-source=playback"))
        #expect(argsFromConfig.contains("--audio-codec=opus"))
        #expect(argsFromConfig.contains("--audio-buffer=100"))
        #expect(!argsFromConfig.contains("--no-audio"))

        let configWithoutAudio = VirtualDisplayConfiguration(preset: .compact, audioEnabled: false)
        let argsFromParam = AppBubbleManager.buildBubbleArguments(
            target: "10.147.15.231:5555",
            packageName: "com.spotify.music",
            displayName: "Spotify",
            config: configWithoutAudio,
            audioEnabled: true
        )
        #expect(argsFromParam.contains("--audio-source=playback"))
        #expect(argsFromParam.contains("--audio-codec=opus"))
        #expect(argsFromParam.contains("--audio-buffer=100"))
        #expect(!argsFromParam.contains("--no-audio"))
    }

    @Test
    @MainActor
    func appBubbleLaunchDeduplicatesAllowsConcurrentClosesSelectivelyAndDetectsUnsupported() async {
        let runner = MockProcessRunner()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("taildroid-bubble-tests-\(UUID().uuidString)", isDirectory: true)
        let prefsURL = tempDir.appendingPathComponent("app_bubbles.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let manager = AppBubbleManager(
            processRunner: runner,
            scrcpyPath: "/opt/homebrew/bin/scrcpy",
            preferencesURL: prefsURL,
            startupCheckDelayNanoseconds: 0
        )

        let deviceID = UUID()
        let target = "10.147.15.231:5555"

        let first = await manager.launchBubble(
            deviceID: deviceID,
            target: target,
            packageName: "com.whatsapp",
            displayName: "WhatsApp"
        )
        #expect(first.state == .running)
        #expect(runner.spawnCalls.count == 1)

        // Duplicate launch for active .running (deviceID, packageName) reuses existing session.
        let duplicate = await manager.launchBubble(
            deviceID: deviceID,
            target: target,
            packageName: "com.whatsapp",
            displayName: "WhatsApp"
        )
        #expect(duplicate.id == first.id)
        #expect(runner.spawnCalls.count == 1)

        // Different package launches concurrently as an independent bubble.
        let second = await manager.launchBubble(
            deviceID: deviceID,
            target: target,
            packageName: "org.telegram.messenger",
            displayName: "Telegram"
        )
        #expect(second.id != first.id)
        #expect(second.state == .running)
        #expect(runner.spawnCalls.count == 2)

        // Closing one bubble leaves the other active.
        manager.closeBubble(sessionID: first.id)
        let firstAfterClose = manager.sessions.first { $0.id == first.id }
        let secondAfterClose = manager.sessions.first { $0.id == second.id }
        #expect(firstAfterClose?.state == .stopped)
        #expect(secondAfterClose?.state == .running)
        #expect(first.pid.map { runner.terminatedPIDs.contains($0) } == true)
        #expect(second.pid.map { runner.isProcessRunning(pid: $0) } == true)

        // Immediate exit after spawn marks session .unsupported.
        let immediateExitManager = AppBubbleManager(
            processRunner: ImmediateExitProcessRunner(),
            scrcpyPath: "/opt/homebrew/bin/scrcpy",
            preferencesURL: prefsURL,
            startupCheckDelayNanoseconds: 0
        )
        let unsupportedSession = await immediateExitManager.launchBubble(
            deviceID: deviceID,
            target: target,
            packageName: "com.example.restricted",
            displayName: "Restricted App"
        )
        #expect(unsupportedSession.state == .unsupported)
        #expect(unsupportedSession.errorMessage == AppBubbleManager.unsupportedFallbackMessage)
    }

    // MARK: - 2. Macros

    @Test
    @MainActor
    func macroCoordinateNormalizationAndScalingHandlesPortraitAndLandscape() {
        let recorder = MacroRecorder()
        let windowFrame = CGRect(x: 100, y: 200, width: 400, height: 800)

        // Portrait: (x=200, y=400) -> rawX=(200-100)/400=0.25, rawY=(400-200)/800=0.25
        let portraitNorm = recorder.convertWindowPointToNormalized(
            point: CGPoint(x: 200, y: 400),
            windowFrame: windowFrame,
            isLandscape: false
        )
        #expect(abs(portraitNorm.x - 0.25) < 0.0001)
        #expect(abs(portraitNorm.y - 0.25) < 0.0001)

        let portraitPixels = portraitNorm.toPixelCoordinates(width: 1080, height: 2400)
        #expect(portraitPixels.x == 270)
        #expect(portraitPixels.y == 600)

        // Landscape rotation (90 deg clockwise): x = clampedY, y = 1.0 - clampedX
        // Point at (x=200, y=600) -> clampedX=0.25, clampedY=0.50 -> (0.50, 0.75)
        let landscapeNorm = recorder.convertWindowPointToNormalized(
            point: CGPoint(x: 200, y: 600),
            windowFrame: windowFrame,
            isLandscape: true
        )
        #expect(abs(landscapeNorm.x - 0.50) < 0.0001)
        #expect(abs(landscapeNorm.y - 0.75) < 0.0001)

        let landscapePixels = landscapeNorm.toPixelCoordinates(width: 2400, height: 1080)
        #expect(landscapePixels.x == 1200)
        #expect(landscapePixels.y == 810)

        // Clamping out-of-bounds points and edge pixel bounds
        let clampedNorm = recorder.convertWindowPointToNormalized(
            point: CGPoint(x: 9999, y: -50),
            windowFrame: windowFrame,
            isLandscape: false
        )
        #expect(clampedNorm == NormalizedPoint(x: 1, y: 0))
        let maxPixels = clampedNorm.toPixelCoordinates(width: 1080, height: 2400)
        #expect(maxPixels.x == 1079)
        #expect(maxPixels.y == 0)
    }

    @Test
    @MainActor
    func macroRunnerBlocksSensitivePatterns() {
        #expect(MacroRunner.containsSensitivePattern("Enter OTP code 123456"))
        #expect(MacroRunner.containsSensitivePattern("my password is secret"))
        #expect(MacroRunner.containsSensitivePattern("2FA verification"))
        #expect(MacroRunner.containsSensitivePattern("auto-approve payment"))
        #expect(MacroRunner.containsSensitivePattern("credit card CVV"))
        #expect(MacroRunner.containsSensitivePattern("Google Pay"))

        #expect(!MacroRunner.containsSensitivePattern("Open settings"))
        #expect(!MacroRunner.containsSensitivePattern("Hello world"))
        #expect(!MacroRunner.containsSensitivePattern("   "))
    }

    @Test
    func macroRepositoryExportImportRoundTripAndValidation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("taildroid-macro-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fixedDate = Date(timeIntervalSince1970: 1_735_200_000)
        let macro = MacroDefinition(
            name: "Open Chat",
            targetPackage: "com.whatsapp",
            steps: [
                MacroStep(kind: .launchApp, packageName: "com.whatsapp"),
                MacroStep(kind: .tap, startPoint: NormalizedPoint(x: 0.5, y: 0.5)),
                MacroStep(kind: .inputText, text: "hello"),
                MacroStep(kind: .keyEvent, keyEvent: .home)
            ],
            createdAt: fixedDate,
            updatedAt: fixedDate
        )

        let exportURL = tempDir.appendingPathComponent("open_chat.json")
        try MacroRepository.exportMacro(macro, to: exportURL)
        let imported = try MacroRepository.importMacro(from: exportURL)
        #expect(imported == macro)

        // Malformed JSON rejection
        let malformedURL = tempDir.appendingPathComponent("malformed.json")
        try Data("{not valid json".utf8).write(to: malformedURL)
        #expect(throws: TailDroidError.self) {
            _ = try MacroRepository.importMacro(from: malformedURL)
        }

        // Empty name rejection
        let emptyNameMacro = MacroDefinition(name: "   ", steps: [])
        let emptyNameData = try JSONEncoder().encode(emptyNameMacro)
        let emptyNameURL = tempDir.appendingPathComponent("empty_name.json")
        try emptyNameData.write(to: emptyNameURL)
        #expect(throws: TailDroidError.self) {
            _ = try MacroRepository.importMacro(from: emptyNameURL)
        }
    }

    @Test
    @MainActor
    func macroRunnerExecutesTypedStepsAndStopCancelsCleanly() async throws {
        let processRunner = MockProcessRunner()
        let adb = ADBClient(processRunner: processRunner, adbPath: "/opt/homebrew/bin/adb")
        let macroRunner = MacroRunner()
        let target = "10.147.15.231:5555"

        let macro = MacroDefinition(
            name: "Test Flow",
            steps: [
                MacroStep(kind: .launchApp, packageName: "com.whatsapp"),
                MacroStep(kind: .tap, startPoint: NormalizedPoint(x: 0.5, y: 0.5)),
                MacroStep(kind: .swipe, startPoint: NormalizedPoint(x: 0.5, y: 0.8), endPoint: NormalizedPoint(x: 0.5, y: 0.2), durationMs: 250),
                MacroStep(kind: .inputText, text: "hello world"),
                MacroStep(kind: .keyEvent, keyEvent: .back)
            ]
        )

        macroRunner.run(
            macro: macro,
            target: target,
            displayWidth: 1080,
            displayHeight: 2400,
            adb: adb
        )

        for _ in 0..<100 {
            if case .completed = macroRunner.playbackState {
                break
            }
            if case .failed = macroRunner.playbackState {
                break
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        #expect(macroRunner.playbackState == .completed(macroID: macro.id))
        let calls = processRunner.runCalls
        #expect(calls.count == 5)
        #expect(calls[0].arguments == ["-s", target, "shell", "monkey", "-p", "com.whatsapp", "-c", "android.intent.category.LAUNCHER", "1"])
        #expect(calls[1].arguments == ["-s", target, "shell", "input", "tap", "540", "1200"])
        #expect(calls[2].arguments == ["-s", target, "shell", "input", "swipe", "540", "1920", "540", "480", "250"])
        #expect(calls[3].arguments == ["-s", target, "shell", "input", "text", "'hello%sworld'"])
        #expect(calls[4].arguments == ["-s", target, "shell", "input", "keyevent", "4"])

        // Verify stop() cancels a running macro before subsequent steps execute.
        let cancelRunner = MockProcessRunner()
        let cancelADB = ADBClient(processRunner: cancelRunner, adbPath: "/opt/homebrew/bin/adb")
        let longMacro = MacroDefinition(
            name: "Cancellable Flow",
            steps: [
                MacroStep(kind: .wait, waitMs: 5000),
                MacroStep(kind: .keyEvent, keyEvent: .home)
            ]
        )

        macroRunner.run(
            macro: longMacro,
            target: target,
            displayWidth: 1080,
            displayHeight: 2400,
            adb: cancelADB
        )
        try await Task.sleep(nanoseconds: 20_000_000)
        macroRunner.stop()

        #expect(macroRunner.playbackState == .cancelled)
        try await Task.sleep(nanoseconds: 30_000_000)
        #expect(cancelRunner.runCalls.isEmpty)
    }

    // MARK: - 3. Handoff & Hotspot

    @Test
    func handoffValidateURLAcceptsHttpHttpsAndRejectsUnsafeSchemes() {
        #expect(HandoffService.validateURL("https://example.com/path?q=1")?.absoluteString == "https://example.com/path?q=1")
        #expect(HandoffService.validateURL("  http://10.0.0.1:8080/test  ")?.absoluteString == "http://10.0.0.1:8080/test")

        #expect(HandoffService.validateURL("javascript:alert(1)") == nil)
        #expect(HandoffService.validateURL("file:///etc/passwd") == nil)
        #expect(HandoffService.validateURL("") == nil)
        #expect(HandoffService.validateURL("   ") == nil)
        #expect(HandoffService.validateURL("https://") == nil)
    }

    @Test
    func handoffAuthenticatePayloadVerifiesHMACAndRejectsTamperedOrExpired() {
        let secret = "super-secret-shared-key"
        let body = Data(#"{"url":"https://example.com"}"#.utf8)
        let nowTS = String(Int(Date().timeIntervalSince1970))
        let validSig = hmacHex(body: body, timestamp: nowTS, secret: secret)

        #expect(HandoffService.authenticatePayload(
            body: body,
            timestamp: nowTS,
            signatureHex: validSig,
            sharedSecret: secret
        ))

        // Tampered body
        let tamperedBody = Data(#"{"url":"https://evil.example"}"#.utf8)
        #expect(!HandoffService.authenticatePayload(
            body: tamperedBody,
            timestamp: nowTS,
            signatureHex: validSig,
            sharedSecret: secret
        ))

        // Wrong secret
        #expect(!HandoffService.authenticatePayload(
            body: body,
            timestamp: nowTS,
            signatureHex: validSig,
            sharedSecret: "wrong-secret"
        ))

        // Expired timestamp (10 minutes ago, beyond 5-minute replay window)
        let expiredTS = String(Int(Date().timeIntervalSince1970 - 600))
        let expiredSig = hmacHex(body: body, timestamp: expiredTS, secret: secret)
        #expect(!HandoffService.authenticatePayload(
            body: body,
            timestamp: expiredTS,
            signatureHex: expiredSig,
            sharedSecret: secret
        ))
    }

    @Test
    @MainActor
    func hotspotControllerAndADBProbeReportUnsupportedAndPermissionRequiredHonestly() async throws {
        let target = "10.147.15.231:5555"

        // Case 1: .permissionRequired
        let permRunner = MockProcessRunner()
        permRunner.setRunHandler { _, args, _ in
            if args.contains("status") {
                return ProcessResult(
                    exitCode: 1,
                    stdout: "",
                    stderr: "java.lang.SecurityException: Permission Denial: requires android.permission.TETHER_PRIVILEGED"
                )
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        let permADB = ADBClient(processRunner: permRunner, adbPath: "/opt/homebrew/bin/adb")
        let probedPerm = try await permADB.probeHotspotState(target: target)
        #expect(probedPerm.status == .permissionRequired)
        #expect(probedPerm.capabilitySupported == false)

        let controller = HotspotController()
        let deviceID = UUID()
        let togglePerm = await controller.toggleHotspot(deviceID: deviceID, target: target, enable: true, adb: permADB)
        #expect(togglePerm.status == .permissionRequired)
        #expect(togglePerm.capabilitySupported == false)
        #expect(permRunner.runCalls.contains { $0.arguments.contains("android.settings.TETHER_SETTINGS") })

        // Case 2: .unsupported
        let unsupportedRunner = MockProcessRunner()
        unsupportedRunner.setRunHandler { _, args, _ in
            if args.contains("status") {
                return ProcessResult(exitCode: 1, stdout: "", stderr: "Unknown command: start-softap / unsupported")
            }
            return ProcessResult(exitCode: 0, stdout: "", stderr: "")
        }
        let unsupportedADB = ADBClient(processRunner: unsupportedRunner, adbPath: "/opt/homebrew/bin/adb")
        let probedUnsupported = try await unsupportedADB.probeHotspotState(target: target)
        #expect(probedUnsupported.status == .unsupported)
        #expect(probedUnsupported.capabilitySupported == false)

        let toggleUnsupported = await controller.toggleHotspot(deviceID: deviceID, target: target, enable: true, adb: unsupportedADB)
        #expect(toggleUnsupported.status == .unsupported)
        #expect(toggleUnsupported.capabilitySupported == false)
        #expect(unsupportedRunner.runCalls.contains { $0.arguments.contains("android.settings.TETHER_SETTINGS") })
    }

    // MARK: - 4. Camera

    @Test
    func cameraFramePacketHeaderEncodeDecodeRoundTrips() {
        let header = CameraFramePacketHeader(
            sequenceNumber: 0x01020304,
            timestampUs: 0x00000001_23456789,
            isKeyframe: true,
            payloadLength: 4096
        )

        let encoded = header.encode()
        #expect(encoded.count == CameraFramePacketHeader.encodedSize)

        let decoded = CameraFramePacketHeader.decode(from: encoded)
        #expect(decoded == header)

        // Truncated data returns nil
        #expect(CameraFramePacketHeader.decode(from: encoded.prefix(16)) == nil)
    }

    @Test
    func boundedFrameQueueDropsOldestFrameWhenCapacityExceeded() {
        let queue = BoundedFrameQueue(capacity: 2)

        func makeFrame(seq: UInt32) -> CameraEncodedFrame {
            CameraEncodedFrame(
                header: CameraFramePacketHeader(
                    sequenceNumber: seq,
                    timestampUs: UInt64(seq) * 33_333,
                    isKeyframe: seq == 1,
                    payloadLength: 4
                ),
                nalPayload: Data([0x00, 0x00, 0x00, 0x01])
            )
        }

        let dropped1 = queue.push(makeFrame(seq: 1))
        let dropped2 = queue.push(makeFrame(seq: 2))
        #expect(!dropped1)
        #expect(!dropped2)
        #expect(queue.count == 2)
        #expect(queue.droppedCount == 0)

        let dropped3 = queue.push(makeFrame(seq: 3))
        #expect(dropped3)
        #expect(queue.count == 2)
        #expect(queue.droppedCount == 1)

        // Oldest (seq 1) was evicted; seq 2 and seq 3 remain in order.
        #expect(queue.pop()?.header.sequenceNumber == 2)
        #expect(queue.pop()?.header.sequenceNumber == 3)
        #expect(queue.pop() == nil)
    }

    // MARK: - Helpers

    private func hmacHex(body: Data, timestamp: String, secret: String) -> String {
        var signedData = Data(timestamp.utf8)
        signedData.append(0x2E)
        signedData.append(body)
        let key = SymmetricKey(data: Data(secret.utf8))
        let code = HMAC<SHA256>.authenticationCode(for: signedData, using: key)
        return code.map { String(format: "%02x", $0) }.joined()
    }
}

/// Process runner stub whose spawned processes immediately exit so `isProcessRunning` returns `false`.
private final class ImmediateExitProcessRunner: ProcessRunning, @unchecked Sendable {
    func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> ProcessResult {
        ProcessResult(exitCode: 0, stdout: "", stderr: "")
    }

    func spawn(executable: String, arguments: [String]) throws -> Int32 {
        7777
    }

    func isProcessRunning(pid: Int32) -> Bool {
        false
    }

    func terminateProcess(pid: Int32) {}
}
