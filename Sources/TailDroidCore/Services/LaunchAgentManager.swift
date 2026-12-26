import Foundation

/// Current installation and runtime status of the TailDroid LaunchAgent.
public struct LaunchAgentStatus: Sendable, Equatable {
    public let isInstalled: Bool
    public let isRunning: Bool
    public let plistPath: String
    public let executablePath: String?

    public init(
        isInstalled: Bool,
        isRunning: Bool,
        plistPath: String,
        executablePath: String?
    ) {
        self.isInstalled = isInstalled
        self.isRunning = isRunning
        self.plistPath = plistPath
        self.executablePath = executablePath
    }
}

/// Manages installation, removal, and status inspection of `com.taildroid.agent` in `~/Library/LaunchAgents`.
public final class LaunchAgentManager: @unchecked Sendable {
    public static let label = "com.taildroid.agent"
    public static let plistFileName = "com.taildroid.agent.plist"

    private let fileManager: FileManager
    private let launchAgentsDirectory: URL
    private let logsDirectory: URL
    private let explicitExecutablePath: String?

    public init(
        fileManager: FileManager = .default,
        agentExecutablePath: String? = nil,
        launchAgentsDirectory: URL? = nil,
        logsDirectory: URL? = nil
    ) {
        self.fileManager = fileManager
        self.explicitExecutablePath = agentExecutablePath

        let homeURL = fileManager.homeDirectoryForCurrentUser
        self.launchAgentsDirectory = launchAgentsDirectory
            ?? homeURL.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        self.logsDirectory = logsDirectory
            ?? homeURL.appendingPathComponent("Library/Logs/TailDroid", isDirectory: true)
    }

    public var plistURL: URL {
        launchAgentsDirectory.appendingPathComponent(Self.plistFileName, isDirectory: false)
    }

    public var logsDirectoryURL: URL {
        logsDirectory
    }

    public func isInstalled() -> Bool {
        fileManager.fileExists(atPath: plistURL.path)
    }

    public func isRunning() -> Bool {
        let domainTarget = "gui/\(getuid())/\(Self.label)"
        if let result = try? runLaunchctl(arguments: ["print", domainTarget]), result.exitCode == 0 {
            return true
        }
        if let fallback = try? runLaunchctl(arguments: ["list", Self.label]), fallback.exitCode == 0 {
            return true
        }
        return false
    }

    public func status() -> LaunchAgentStatus {
        LaunchAgentStatus(
            isInstalled: isInstalled(),
            isRunning: isRunning(),
            plistPath: plistURL.path,
            executablePath: readConfiguredExecutablePath() ?? resolveExecutablePath()
        )
    }

    public func install(agentExecutablePath: String? = nil) throws {
        guard let resolvedPath = agentExecutablePath ?? explicitExecutablePath ?? resolveExecutablePath() else {
            throw TailDroidError.toolNotFound(
                name: "TailDroidAgent",
                searchedPaths: candidateExecutablePaths()
            )
        }

        guard fileManager.isExecutableFile(atPath: resolvedPath) else {
            throw TailDroidError.invalidInput(
                field: "TailDroidAgent",
                reason: "Executable not found or not executable at \(resolvedPath)"
            )
        }

        try fileManager.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logsDirectory, withIntermediateDirectories: true)

        let plistContent = renderPlist(executablePath: resolvedPath)
        guard let data = plistContent.data(using: .utf8) else {
            throw TailDroidError.storageWriteFailed(reason: "Failed to encode LaunchAgent plist as UTF-8.")
        }

        try data.write(to: plistURL, options: .atomic)

        // Ensure any prior instance is unloaded before bootstrapping the updated plist.
        let domain = "gui/\(getuid())"
        _ = try? runLaunchctl(arguments: ["bootout", "\(domain)/\(Self.label)"])
        _ = try? runLaunchctl(arguments: ["bootout", domain, plistURL.path])

        let bootstrapResult = try runLaunchctl(arguments: ["bootstrap", domain, plistURL.path])
        if bootstrapResult.exitCode != 0 {
            let loadResult = try runLaunchctl(arguments: ["load", "-w", plistURL.path])
            if loadResult.exitCode != 0 {
                let reason = bootstrapResult.stderr.isEmpty ? loadResult.stderr : bootstrapResult.stderr
                throw TailDroidError.processFailed(
                    executable: "/bin/launchctl",
                    exitCode: bootstrapResult.exitCode,
                    stderr: reason
                )
            }
        }
    }

    public func uninstall() throws {
        let domain = "gui/\(getuid())"
        if isInstalled() {
            let bootoutResult = try runLaunchctl(arguments: ["bootout", domain, plistURL.path])
            if bootoutResult.exitCode != 0 {
                _ = try? runLaunchctl(arguments: ["bootout", "\(domain)/\(Self.label)"])
                _ = try? runLaunchctl(arguments: ["unload", "-w", plistURL.path])
            }
            try fileManager.removeItem(at: plistURL)
        } else {
            _ = try? runLaunchctl(arguments: ["bootout", "\(domain)/\(Self.label)"])
        }
    }

    public func restart() throws {
        let existingPath = readConfiguredExecutablePath()
        try install(agentExecutablePath: existingPath)
    }

    // MARK: - Helpers

    public func resolveExecutablePath() -> String? {
        for path in candidateExecutablePaths() where fileManager.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func candidateExecutablePaths() -> [String] {
        var candidates: [String] = []

        if let bundleExec = Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/TailDroidAgent")
            .path as String? {
            candidates.append(bundleExec)
        }

        if let mainExec = Bundle.main.executableURL?.deletingLastPathComponent()
            .appendingPathComponent("TailDroidAgent").path {
            candidates.append(mainExec)
        }

        candidates.append("/Applications/TailDroid.app/Contents/MacOS/TailDroidAgent")
        candidates.append(
            fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Applications/TailDroid.app/Contents/MacOS/TailDroidAgent")
                .path
        )
        candidates.append("/usr/local/bin/TailDroidAgent")
        candidates.append("/opt/homebrew/bin/TailDroidAgent")

        return candidates
    }

    private func readConfiguredExecutablePath() -> String? {
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String] else {
            return nil
        }
        return args.first
    }

    private func renderPlist(executablePath: String) -> String {
        let stdoutPath = logsDirectory.appendingPathComponent("agent.stdout.log").path
        let stderrPath = logsDirectory.appendingPathComponent("agent.stderr.log").path

        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(Self.label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(xmlEscaped(executablePath))</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>ThrottleInterval</key>
            <integer>10</integer>
            <key>ProcessType</key>
            <string>Background</string>
            <key>StandardOutPath</key>
            <string>\(xmlEscaped(stdoutPath))</string>
            <key>StandardErrorPath</key>
            <string>\(xmlEscaped(stderrPath))</string>
        </dict>
        </plist>
        """
    }

    private func xmlEscaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private func runLaunchctl(arguments: [String]) throws -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8) ?? ""
        return (process.terminationStatus, stdout, stderr)
    }
}
