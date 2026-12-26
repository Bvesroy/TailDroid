import Foundation
import Testing
@testable import TailDroidCore

@Suite("AudioRoutingTests")
struct AudioRoutingTests {
    @Test
    func scrcpyBuildArgumentsAudioSourceCodecBitrateBufferAndDup() {
        var playbackPrefs = DisplayPreferences.default
        playbackPrefs.audioSource = .playback
        playbackPrefs.audioCodec = .aac
        playbackPrefs.audioBitRateKbps = 192
        playbackPrefs.audioBufferMs = 140
        playbackPrefs.audioDup = true

        let playbackArgs = ScrcpyManager.buildArguments(target: "100.81.79.44:5555", preferences: playbackPrefs)
        #expect(playbackArgs.contains("--audio-source=playback"))
        #expect(playbackArgs.contains("--audio-codec=aac"))
        #expect(playbackArgs.contains("--audio-bit-rate"))
        #expect(playbackArgs.contains("192K"))
        #expect(playbackArgs.contains("--audio-buffer=140"))
        #expect(playbackArgs.contains("--audio-dup"))

        var micPrefs = DisplayPreferences.default
        micPrefs.audioSource = .micVoiceCommunication
        micPrefs.audioCodec = .raw
        micPrefs.audioDup = true
        let micArgs = ScrcpyManager.buildArguments(target: "100.81.79.44:5555", preferences: micPrefs)
        #expect(micArgs.contains("--audio-source=mic-voice-communication"))
        #expect(micArgs.contains("--audio-codec=raw"))
        #expect(!micArgs.contains("--audio-bit-rate"))
        #expect(!micArgs.contains("--audio-dup"))
    }

    @Test
    func scrcpyLaunchFallsBackWhenPrimaryAudioSourceFails() async throws {
        let runner = FallbackMockProcessRunner()
        let manager = ScrcpyManager(processRunner: runner, scrcpyPath: "/usr/local/bin/scrcpy")

        var prefs = DisplayPreferences.default
        prefs.audioSource = .voiceCall

        let pid = try await manager.launch(target: "100.81.79.44:5555", preferences: prefs, recordURL: nil)
        #expect(pid == 2002)
        #expect(runner.spawnedArguments.count == 2)
        #expect(runner.spawnedArguments[0].contains("--audio-source=voice-call"))
        #expect(runner.spawnedArguments[1].contains("--audio-source=output"))
    }

    @Test
    func displayPreferencesBackwardCompatibleAudioRoutingDefaults() throws {
        let legacyJSON = """
        {
          "maxSize": 1920,
          "maxFPS": 60,
          "videoBitRateMbps": 8,
          "stayAwake": true,
          "turnScreenOff": false,
          "showTouches": false,
          "clipboardSync": true,
          "keyboardInput": true,
          "mouseInput": true,
          "audioEnabled": true
        }
        """
        let decoded = try JSONDecoder().decode(DisplayPreferences.self, from: Data(legacyJSON.utf8))
        #expect(decoded.audioSource == .output)
        #expect(decoded.audioCodec == .opus)
        #expect(decoded.audioBitRateKbps == 128)
        #expect(decoded.audioBufferMs == 120)
        #expect(decoded.audioDup == false)
        #expect(decoded.preferredMacOutputUID == nil)
        #expect(decoded.preferredMacInputUID == nil)
    }

    @Test
    func adbClientReversePortAndRemoveReversePort() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/opt/homebrew/bin/adb")

        try await adb.reversePort(target: "100.81.79.44:5555", remotePort: 28765, localPort: 28765)
        try await adb.removeReversePort(target: "100.81.79.44:5555", remotePort: 28765)

        let calls = runner.runCalls
        #expect(calls.count == 2)
        #expect(calls[0].arguments == ["-s", "100.81.79.44:5555", "reverse", "tcp:28765", "tcp:28765"])
        #expect(calls[1].arguments == ["-s", "100.81.79.44:5555", "reverse", "--remove", "tcp:28765"])
    }

    @Test
    func adbClientStartAndStopMicInjector() async throws {
        let tempDEX = FileManager.default.temporaryDirectory
            .appendingPathComponent("test-taildroid-mic-\(UUID().uuidString).dex")
        try Data([0x64, 0x65, 0x78, 0x0A]).write(to: tempDEX)
        defer { try? FileManager.default.removeItem(at: tempDEX) }

        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/opt/homebrew/bin/adb")

        let pid = try await adb.startMicInjector(
            target: "10.147.15.231:5555",
            dexURL: tempDEX,
            port: 28765
        )
        #expect(pid > 0)
        #expect(runner.runCalls.count == 1)
        #expect(runner.runCalls[0].arguments == [
            "-s", "10.147.15.231:5555", "push", tempDEX.path, "/data/local/tmp/taildroid-mic.dex"
        ])
        #expect(runner.spawnCalls.count == 1)
        #expect(runner.spawnCalls[0].arguments == [
            "-s", "10.147.15.231:5555", "shell",
            "CLASSPATH=/data/local/tmp/taildroid-mic.dex app_process / com.taildroid.MicInjector 28765"
        ])
    }

    @Test
    func adbClientPlaceCallAndEndCall() async throws {
        let runner = MockProcessRunner()
        let adb = ADBClient(processRunner: runner, adbPath: "/opt/homebrew/bin/adb")

        try await adb.placeCall(target: "10.147.15.231:5555", phoneNumber: "+1 (555) 010-9988")
        try await adb.endCall(target: "10.147.15.231:5555")

        let calls = runner.runCalls
        #expect(calls.count == 2)
        #expect(calls[0].arguments == [
            "-s", "10.147.15.231:5555", "shell", "am", "start",
            "-a", "android.intent.action.CALL", "-d", "tel:+15550109988"
        ])
        #expect(calls[1].arguments == [
            "-s", "10.147.15.231:5555", "shell", "input", "keyevent", "6"
        ])
    }

    @Test
    func macAudioRouterListsDevicesSafely() {
        let outputs = MacAudioRouter.listOutputDevices()
        let inputs = MacAudioRouter.listInputDevices()
        #expect(outputs.count >= 0)
        #expect(inputs.count >= 0)
    }
}

private final class FallbackMockProcessRunner: ProcessRunning, @unchecked Sendable {
    private let lock = NSLock()
    var spawnedArguments: [[String]] = []
    private var nextPID: Int32 = 2001

    func run(executable: String, arguments: [String], timeout: TimeInterval) async throws -> ProcessResult {
        ProcessResult(exitCode: 0, stdout: "", stderr: "")
    }

    func spawn(executable: String, arguments: [String]) throws -> Int32 {
        lock.withLock {
            spawnedArguments.append(arguments)
            let pid = nextPID
            nextPID += 1
            return pid
        }
    }

    func isProcessRunning(pid: Int32) -> Bool {
        pid >= 2002
    }

    func terminateProcess(pid: Int32) {}
}
