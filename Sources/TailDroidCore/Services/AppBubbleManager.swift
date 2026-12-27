import Combine
import CoreGraphics
import Foundation

/// Manages floating Android app bubble sessions using independent `scrcpy` virtual-display processes.
@MainActor
public final class AppBubbleManager: ObservableObject {
    public static let unsupportedFallbackMessage = "App may not support virtual display; try main screen mirror."

    @Published public private(set) var sessions: [FloatingAppSession] = []
    @Published public private(set) var savedPreferences: [String: AppBubblePreferences] = [:]

    public let scrcpyPath: String
    private let processRunner: any ProcessRunning
    private let preferencesURL: URL
    private let fileManager: FileManager
    private let startupCheckDelayNanoseconds: UInt64

    /// Default persisted preferences file location:
    /// `~/Library/Application Support/TailDroid/app_bubbles.json`.
    public static var defaultPreferencesURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("TailDroid", isDirectory: true)
            .appendingPathComponent("app_bubbles.json", isDirectory: false)
    }

    public init(
        processRunner: any ProcessRunning = ProcessRunner(),
        scrcpyPath: String = BinaryLocator.locateScrcpy() ?? "/opt/homebrew/bin/scrcpy",
        preferencesURL: URL = AppBubbleManager.defaultPreferencesURL,
        fileManager: FileManager = .default,
        startupCheckDelayNanoseconds: UInt64 = 250_000_000
    ) {
        self.processRunner = processRunner
        self.scrcpyPath = scrcpyPath
        self.preferencesURL = preferencesURL
        self.fileManager = fileManager
        self.startupCheckDelayNanoseconds = startupCheckDelayNanoseconds
        loadSavedPreferences()
    }

    /// Canonical persistence key for a device and Android package pair.
    public static func preferenceKey(deviceID: UUID, packageName: String) -> String {
        "\(deviceID.uuidString)|\(packageName)"
    }

    /// Computes the window origin `(x, y)` inside `screenFrame` with a 16pt margin for a snap target.
    nonisolated public static func origin(
        for cornerSnap: BubbleCornerSnap,
        windowSize: (width: Int, height: Int),
        screenFrame: CGRect
    ) -> (x: Int, y: Int)? {
        let margin: CGFloat = 16
        let minX = screenFrame.minX + margin
        let maxX = max(minX, screenFrame.maxX - CGFloat(windowSize.width) - margin)
        let topY = screenFrame.minY + margin
        let bottomY = max(topY, screenFrame.maxY - CGFloat(windowSize.height) - margin)

        switch cornerSnap {
        case .free:
            return nil
        case .topLeft:
            return (x: Int(minX.rounded()), y: Int(topY.rounded()))
        case .topRight:
            return (x: Int(maxX.rounded()), y: Int(topY.rounded()))
        case .bottomLeft:
            return (x: Int(minX.rounded()), y: Int(bottomY.rounded()))
        case .bottomRight:
            return (x: Int(maxX.rounded()), y: Int(bottomY.rounded()))
        case .center:
            let centerX = max(minX, screenFrame.midX - CGFloat(windowSize.width) / 2.0)
            let centerY = max(topY, screenFrame.midY - CGFloat(windowSize.height) / 2.0)
            return (x: Int(centerX.rounded()), y: Int(centerY.rounded()))
        }
    }

    /// Builds `scrcpy 5.1` CLI arguments for a floating virtual-display app bubble.
    public static func buildBubbleArguments(
        target: String,
        packageName: String,
        displayName: String,
        config: VirtualDisplayConfiguration,
        audioEnabled: Bool = false
    ) -> [String] {
        var args: [String] = [
            "--serial", target,
            "--new-display=\(config.width)x\(config.height)/\(config.dpi)",
            "--start-app=\(packageName)",
            "--window-title=\(displayName)",
            "--max-fps=\(config.fps)"
        ]

        if config.alwaysOnTop {
            args.append("--always-on-top")
        }
        if config.borderless {
            args.append("--window-borderless")
        }
        if let windowX = config.windowX {
            args.append("--window-x=\(windowX)")
        }
        if let windowY = config.windowY {
            args.append("--window-y=\(windowY)")
        }
        if let windowWidth = config.windowWidth {
            args.append("--window-width=\(windowWidth)")
        }
        if let windowHeight = config.windowHeight {
            args.append("--window-height=\(windowHeight)")
        }
        if audioEnabled || config.audioEnabled {
            args.append(contentsOf: [
                "--audio-source=playback",
                "--audio-codec=opus",
                "--audio-buffer=100"
            ])
        } else {
            args.append("--no-audio")
        }

        return args
    }

    /// Launches a floating app bubble or reuses an existing active `.running` session for `(deviceID, packageName)`.
    @discardableResult
    public func launchBubble(
        deviceID: UUID,
        target: String,
        packageName: String,
        displayName: String,
        configuration: VirtualDisplayConfiguration? = nil,
        screenFrame: CGRect? = nil
    ) async -> FloatingAppSession {
        if let existingIndex = sessions.firstIndex(where: {
            $0.deviceID == deviceID && $0.packageName == packageName && $0.state == .running
        }) {
            if let pid = sessions[existingIndex].pid, processRunner.isProcessRunning(pid: pid) {
                sessions[existingIndex].lastActiveAt = Date()
                return sessions[existingIndex]
            }
            sessions[existingIndex].state = .stopped
            sessions[existingIndex].lastActiveAt = Date()
        }

        let key = Self.preferenceKey(deviceID: deviceID, packageName: packageName)
        var resolvedConfig = configuration ?? savedPreferences[key]?.displayConfig ?? VirtualDisplayConfiguration()
        if resolvedConfig.windowX == nil && resolvedConfig.windowY == nil {
            let fallbackWindowSize = BubbleWindowPreset.compact.windowSize
            let windowSize = (
                width: resolvedConfig.windowWidth ?? fallbackWindowSize.width,
                height: resolvedConfig.windowHeight ?? fallbackWindowSize.height
            )
            let targetScreenFrame = screenFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            if let origin = Self.origin(for: resolvedConfig.cornerSnap, windowSize: windowSize, screenFrame: targetScreenFrame) {
                resolvedConfig.windowX = origin.x
                resolvedConfig.windowY = origin.y
            }
        }

        let session = FloatingAppSession(
            deviceID: deviceID,
            packageName: packageName,
            displayName: displayName,
            configuration: resolvedConfig,
            state: .starting
        )
        sessions.append(session)

        return await spawnBubbleProcess(sessionID: session.id, target: target)
    }

    /// Terminates the `scrcpy` process for `sessionID` and marks it `.stopped`.
    public func closeBubble(sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }

        if let pid = sessions[index].pid, processRunner.isProcessRunning(pid: pid) {
            processRunner.terminateProcess(pid: pid)
        }
        sessions[index].state = .stopped
        sessions[index].lastActiveAt = Date()
    }

    /// Terminates all active bubble processes, optionally scoped to a single `deviceID`.
    public func closeAllBubbles(for deviceID: UUID? = nil) {
        let now = Date()
        for index in sessions.indices {
            if let deviceID, sessions[index].deviceID != deviceID {
                continue
            }
            if let pid = sessions[index].pid, processRunner.isProcessRunning(pid: pid) {
                processRunner.terminateProcess(pid: pid)
            }
            if sessions[index].state == .running || sessions[index].state == .starting {
                sessions[index].state = .stopped
                sessions[index].lastActiveAt = now
            }
        }
    }

    /// Polls tracked PIDs and updates sessions whose processes have exited to `.disconnected` or `.stopped`.
    public func refreshSessionStates() {
        let now = Date()
        for index in sessions.indices {
            let currentState = sessions[index].state
            guard currentState == .running || currentState == .starting else { continue }

            guard let pid = sessions[index].pid else {
                sessions[index].state = .stopped
                sessions[index].lastActiveAt = now
                continue
            }

            if !processRunner.isProcessRunning(pid: pid) {
                sessions[index].state = currentState == .running ? .disconnected : .stopped
                sessions[index].lastActiveAt = now
            }
        }
    }

    /// Reopens a previously closed, disconnected, or failed bubble session on `target`.
    public func reopenBubble(sessionID: UUID, target: String) async {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }

        if let pid = sessions[index].pid, processRunner.isProcessRunning(pid: pid) {
            sessions[index].state = .running
            sessions[index].lastActiveAt = Date()
            return
        }

        sessions[index].state = .starting
        sessions[index].errorMessage = nil
        sessions[index].lastActiveAt = Date()
        _ = await spawnBubbleProcess(sessionID: sessionID, target: target)
    }

    /// Saves per-device app bubble preferences and persists them to `app_bubbles.json`.
    public func savePreference(_ pref: AppBubblePreferences, for deviceID: UUID) {
        let key = Self.preferenceKey(deviceID: deviceID, packageName: pref.packageName)
        savedPreferences[key] = pref
        persistSavedPreferences()
    }

    // MARK: - Private Helpers

    private func spawnBubbleProcess(sessionID: UUID, target: String) async -> FloatingAppSession {
        guard let initialIndex = sessions.firstIndex(where: { $0.id == sessionID }) else {
            return FloatingAppSession(
                id: sessionID,
                deviceID: UUID(),
                packageName: "",
                displayName: "",
                state: .failed,
                errorMessage: "Bubble session not found."
            )
        }

        let sessionSnapshot = sessions[initialIndex]
        let args = Self.buildBubbleArguments(
            target: target,
            packageName: sessionSnapshot.packageName,
            displayName: sessionSnapshot.displayName,
            config: sessionSnapshot.configuration
        )

        let pid: Int32
        do {
            pid = try processRunner.spawn(executable: scrcpyPath, arguments: args)
        } catch {
            if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
                sessions[idx].state = .failed
                sessions[idx].errorMessage = error.localizedDescription
                sessions[idx].lastActiveAt = Date()
                return sessions[idx]
            }
            return sessionSnapshot
        }

        if let idx = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[idx].pid = pid
        }

        if startupCheckDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: startupCheckDelayNanoseconds)
        }

        guard let finalIndex = sessions.firstIndex(where: { $0.id == sessionID }) else {
            return sessionSnapshot
        }

        if processRunner.isProcessRunning(pid: pid) {
            sessions[finalIndex].state = .running
            sessions[finalIndex].errorMessage = nil
        } else {
            sessions[finalIndex].state = .unsupported
            sessions[finalIndex].errorMessage = Self.unsupportedFallbackMessage
        }
        sessions[finalIndex].lastActiveAt = Date()
        return sessions[finalIndex]
    }

    private func loadSavedPreferences() {
        guard fileManager.fileExists(atPath: preferencesURL.path) else { return }
        do {
            let data = try Data(contentsOf: preferencesURL)
            let decoder = JSONDecoder()
            savedPreferences = try decoder.decode([String: AppBubblePreferences].self, from: data)
        } catch {
            savedPreferences = [:]
        }
    }

    private func persistSavedPreferences() {
        do {
            let directory = preferencesURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(savedPreferences)
            try data.write(to: preferencesURL, options: [.atomic])
        } catch {
            // Persistence failure should not crash active bubble management.
        }
    }
}
