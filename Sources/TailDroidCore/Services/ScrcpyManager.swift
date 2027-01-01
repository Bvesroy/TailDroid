import Foundation

/// Manages `scrcpy` mirroring subprocesses keyed by ADB target, preventing duplicate sessions.
public final class ScrcpyManager: ScrcpyManaging, @unchecked Sendable {
    public let scrcpyPath: String
    private let processRunner: any ProcessRunning
    private let lock = NSLock()
    private var activePIDs: [String: Int32] = [:]

    public init(
        processRunner: any ProcessRunning = ProcessRunner(),
        scrcpyPath: String = BinaryLocator.locateScrcpy() ?? "/opt/homebrew/bin/scrcpy"
    ) {
        self.processRunner = processRunner
        self.scrcpyPath = scrcpyPath
    }

    /// Launches `scrcpy` for `target`, or returns the existing PID if already running for `target`.
    public func launch(
        target: String,
        preferences: DisplayPreferences,
        recordURL: URL? = nil
    ) async throws -> Int32 {
        var arguments = Self.buildArguments(
            target: target,
            preferences: preferences,
            recordURL: recordURL
        )
        if preferences.virtualDisplayEnabled,
           preferences.streamMode == .mirror,
           !arguments.contains(where: { $0.hasPrefix("--start-app=") }) {
            arguments.append("--start-app=com.android.settings")
        }

        if let existingPID = lock.withLock({
            if let pid = activePIDs[target] {
                if processRunner.isProcessRunning(pid: pid) {
                    return pid
                }
                activePIDs.removeValue(forKey: target)
            }
            return nil
        }) {
            return existingPID
        }

        do {
            let pid = try processRunner.spawn(executable: scrcpyPath, arguments: arguments)
            if preferences.streamMode != .audioOnly {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            if !processRunner.isProcessRunning(pid: pid), preferences.audioSource != .output {
                var fallbackPrefs = preferences
                fallbackPrefs.audioSource = .output
                fallbackPrefs.audioDup = false
                let fallbackArgs = Self.buildArguments(
                    target: target,
                    preferences: fallbackPrefs,
                    recordURL: recordURL
                )
                let fallbackPID = try processRunner.spawn(executable: scrcpyPath, arguments: fallbackArgs)
                if fallbackPrefs.streamMode != .audioOnly {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                if processRunner.isProcessRunning(pid: fallbackPID) || fallbackPrefs.streamMode == .audioOnly {
                    lock.withLock { activePIDs[target] = fallbackPID }
                    return fallbackPID
                }
            }

            if !processRunner.isProcessRunning(pid: pid),
               preferences.audioEnabled,
               preferences.streamMode != .audioOnly {
                var videoOnlyPrefs = preferences
                videoOnlyPrefs.audioEnabled = false
                let videoOnlyArgs = Self.buildArguments(
                    target: target,
                    preferences: videoOnlyPrefs,
                    recordURL: recordURL
                )
                let videoOnlyPID = try processRunner.spawn(executable: scrcpyPath, arguments: videoOnlyArgs)
                try? await Task.sleep(nanoseconds: 250_000_000)
                if processRunner.isProcessRunning(pid: videoOnlyPID) {
                    lock.withLock { activePIDs[target] = videoOnlyPID }
                    return videoOnlyPID
                }
            }

            guard processRunner.isProcessRunning(pid: pid) || preferences.streamMode == .audioOnly else {
                throw TailDroidError.scrcpyLaunchFailed(reason: "scrcpy exited immediately after launch.")
            }
            lock.withLock { activePIDs[target] = pid }
            return pid
        } catch let error as TailDroidError {
            throw error
        } catch {
            throw TailDroidError.scrcpyLaunchFailed(reason: error.localizedDescription)
        }
    }

    /// Terminates the tracked `scrcpy` process for `target`, if running.
    public func stop(for target: String) async {
        let pid: Int32? = lock.withLock {
            activePIDs.removeValue(forKey: target)
        }
        if let pid, processRunner.isProcessRunning(pid: pid) {
            processRunner.terminateProcess(pid: pid)
        }
    }

    /// Returns the active PID for `target` if tracked and still alive, cleaning up stale entries.
    public func isRunning(for target: String) -> Int32? {
        lock.withLock {
            guard let pid = activePIDs[target] else {
                return nil
            }
            if processRunner.isProcessRunning(pid: pid) {
                return pid
            }
            activePIDs.removeValue(forKey: target)
            return nil
        }
    }

    /// Terminates all tracked `scrcpy` processes.
    public func stopAll() async {
        let pids: [Int32] = lock.withLock {
            let values = Array(activePIDs.values)
            activePIDs.removeAll()
            return values
        }
        for pid in pids where processRunner.isProcessRunning(pid: pid) {
            processRunner.terminateProcess(pid: pid)
        }
    }

    /// Launches a virtual desktop window (`--new-display --start-app=...`) for a specific Android app.
    public func launchVirtualApp(
        target: String,
        packageName: String,
        preferences: DisplayPreferences
    ) throws -> Int32 {
        var virtualPrefs = preferences
        virtualPrefs.streamMode = .mirror
        virtualPrefs.virtualDisplayEnabled = true
        var args = Self.buildArguments(target: target, preferences: virtualPrefs, recordURL: nil)
        args.append("--start-app=\(packageName)")
        do {
            return try processRunner.spawn(executable: scrcpyPath, arguments: args)
        } catch {
            throw TailDroidError.scrcpyLaunchFailed(reason: error.localizedDescription)
        }
    }

    /// Builds `scrcpy` CLI arguments from `DisplayPreferences` and optional recording URL.
    public static func buildArguments(
        target: String,
        preferences: DisplayPreferences,
        recordURL: URL? = nil
    ) -> [String] {
        var args: [String] = ["--serial", target]

        switch preferences.streamMode {
        case .mirror, .camera:
            if preferences.streamMode == .camera {
                args.append("--video-source=camera")
            }
            args.append(contentsOf: [
                "--render-driver=metal",
                "--video-codec=\(preferences.videoCodec.rawValue)"
            ])
            if let maxSize = preferences.maxSize {
                args.append(contentsOf: ["--max-size", "\(maxSize)"])
            }
            args.append(contentsOf: ["--max-fps", "\(preferences.maxFPS)"])
            args.append(contentsOf: ["--video-bit-rate", "\(preferences.videoBitRateMbps)M"])

            if preferences.lowLatencyMode {
                args.append("--video-buffer=0")
                let keyframeInterval = preferences.videoBitRateMbps <= 4 ? 2 : 1
                args.append("--video-codec-options=i-frame-interval=\(keyframeInterval)")
            }
            if preferences.alwaysOnTop {
                args.append("--always-on-top")
            }
            if preferences.virtualDisplayEnabled {
                args.append("--new-display=1920x1080/240")
            }
            if preferences.hidInputMode == .uhid {
                args.append("--keyboard=uhid")
                args.append("--mouse=uhid")
            }
            if preferences.gamepadEnabled {
                args.append("--gamepad=uhid")
            }
            if !preferences.audioEnabled {
                args.append("--no-audio")
            }

        case .audioOnly:
            args.append("--no-video")
        }

        if preferences.audioEnabled || preferences.streamMode == .audioOnly {
            args.append("--audio-source=\(preferences.audioSource.rawValue)")
            args.append("--audio-codec=\(preferences.audioCodec.rawValue)")
            if preferences.audioCodec != .raw {
                args.append(contentsOf: ["--audio-bit-rate", "\(preferences.audioBitRateKbps)K"])
            }
            let effectiveAudioBuffer = target.contains(":")
                ? max(preferences.audioBufferMs, 100)
                : preferences.audioBufferMs
            args.append("--audio-buffer=\(effectiveAudioBuffer)")
            if preferences.audioSource == .playback && preferences.audioDup {
                args.append("--audio-dup")
            }
        }

        if preferences.stayAwake {
            args.append("--stay-awake")
        }
        if preferences.turnScreenOff {
            args.append("--turn-screen-off")
        }
        if preferences.showTouches {
            args.append("--show-touches")
        }
        if !preferences.clipboardSync {
            args.append("--no-clipboard-autosync")
        }
        if let recordURL {
            args.append(contentsOf: ["--record", recordURL.path])
        }

        return args
    }
}
