import Foundation
import Darwin

/// Locates external CLI binaries (`adb`, `scrcpy`, `tailscale`) in standard macOS installation paths.
public enum BinaryLocator: Sendable {
    /// Standard search directories checked in order when locating CLI tools.
    public static let defaultSearchPaths: [String] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin"
    ]

    /// Returns the first executable path found for `name`, or `nil` if not found.
    public static func locate(
        _ name: String,
        searchPaths: [String] = defaultSearchPaths
    ) -> String? {
        let fileManager = FileManager.default
        if name.hasPrefix("/"), fileManager.isExecutableFile(atPath: name) {
            return name
        }
        for directory in searchPaths {
            let candidate = (directory as NSString).appendingPathComponent(name)
            if fileManager.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Returns the executable path for `name` or throws `TailDroidError.toolNotFound`.
    public static func locateOrThrow(
        _ name: String,
        searchPaths: [String] = defaultSearchPaths
    ) throws -> String {
        if let path = locate(name, searchPaths: searchPaths) {
            return path
        }
        throw TailDroidError.toolNotFound(name: name, searchedPaths: searchPaths)
    }

    /// Locates the `adb` binary in standard paths.
    public static func locateADB(searchPaths: [String] = defaultSearchPaths) -> String? {
        locate("adb", searchPaths: searchPaths)
    }

    /// Locates the `scrcpy` binary in standard paths.
    public static func locateScrcpy(searchPaths: [String] = defaultSearchPaths) -> String? {
        locate("scrcpy", searchPaths: searchPaths)
    }

    /// Locates the `tailscale` binary in standard paths.
    public static func locateTailscale(searchPaths: [String] = defaultSearchPaths) -> String? {
        locate("tailscale", searchPaths: searchPaths)
    }
}

/// Raw binary output from a subprocess execution.
public struct ProcessDataResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public var succeeded: Bool {
        exitCode == 0
    }

    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Subprocess execution service using `Foundation.Process` and POSIX process signals.
public struct ProcessRunner: ProcessRunning, Sendable {
    public init() {}

    /// Executes `executable` with `arguments`, enforcing `timeout` and capturing stdout/stderr without pipe deadlocks.
    public func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ProcessResult {
        let dataResult = try await runData(
            executable: executable,
            arguments: arguments,
            timeout: timeout
        )
        let stdout = String(data: dataResult.stdout, encoding: .utf8)
            ?? String(decoding: dataResult.stdout, as: UTF8.self)
        let stderr = String(data: dataResult.stderr, encoding: .utf8)
            ?? String(decoding: dataResult.stderr, as: UTF8.self)
        return ProcessResult(
            exitCode: dataResult.exitCode,
            stdout: stdout,
            stderr: stderr
        )
    }

    /// Executes `executable` with `arguments`, returning raw `Data` for stdout and stderr.
    public func runData(
        executable: String,
        arguments: [String],
        timeout: TimeInterval
    ) async throws -> ProcessDataResult {
        try Task.checkCancellation()

        let state = ProcessExecutionState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                state.setProcess(process)

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: TailDroidError.processFailed(
                        executable: executable,
                        exitCode: -1,
                        stderr: error.localizedDescription
                    ))
                    return
                }

                // Drain stdout and stderr concurrently on background queues to prevent 64KB pipe buffer deadlocks.
                let readGroup = DispatchGroup()
                let readQueue = DispatchQueue.global(qos: .userInitiated)

                readGroup.enter()
                readQueue.async {
                    let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    state.setStdout(data)
                    readGroup.leave()
                }

                readGroup.enter()
                readQueue.async {
                    let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    state.setStderr(data)
                    readGroup.leave()
                }

                if timeout > 0 {
                    let timeoutWork = DispatchWorkItem {
                        guard state.markTimedOutIfRunning() else { return }
                        Self.terminateAndKillIfNeeded(process)
                    }
                    state.setTimeoutWork(timeoutWork)
                    DispatchQueue.global(qos: .userInitiated).asyncAfter(
                        deadline: .now() + timeout,
                        execute: timeoutWork
                    )
                }

                process.terminationHandler = { terminatedProcess in
                    state.cancelTimeoutWork()
                    readGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        let outcome = state.finish(exitCode: terminatedProcess.terminationStatus)
                        switch outcome {
                        case .timedOut:
                            continuation.resume(
                                throwing: TailDroidError.processTimedOut(
                                    executable: executable,
                                    timeout: timeout
                                )
                            )
                        case .cancelled:
                            continuation.resume(throwing: TailDroidError.cancelled)
                        case let .completed(result):
                            continuation.resume(returning: result)
                        }
                    }
                }
            }
        } onCancel: {
            state.markCancelledAndTerminate()
        }
    }

    /// Launches a detached background process (such as `scrcpy`) and returns its PID.
    public func spawn(executable: String, arguments: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let prefix = BinaryLocator.defaultSearchPaths.joined(separator: ":")
        if !existingPath.contains("/opt/homebrew/bin") {
            env["PATH"] = "\(prefix):\(existingPath)"
        }
        if env["ADB"] == nil, let adbPath = BinaryLocator.locateADB() {
            env["ADB"] = adbPath
        }
        process.environment = env

        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated

        do {
            try process.run()
        } catch {
            throw TailDroidError.processFailed(
                executable: executable,
                exitCode: -1,
                stderr: error.localizedDescription
            )
        }

        return process.processIdentifier
    }

    /// Returns `true` if a process with `pid` is currently alive according to `kill(pid, 0)`.
    public func isProcessRunning(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0
    }

    /// Sends `SIGTERM` to `pid`.
    public func terminateProcess(pid: Int32) {
        guard pid > 0 else { return }
        _ = kill(pid, SIGTERM)
    }

    private static func terminateAndKillIfNeeded(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        guard pid > 0 else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
            if process.isRunning {
                _ = kill(pid, SIGKILL)
            }
        }
    }
}

private final class ProcessExecutionState: @unchecked Sendable {
    enum Outcome {
        case completed(ProcessDataResult)
        case timedOut
        case cancelled
    }

    private let lock = NSLock()
    private var process: Process?
    private var timeoutWork: DispatchWorkItem?
    private var stdoutData = Data()
    private var stderrData = Data()
    private var timedOut = false
    private var cancelled = false
    private var finished = false

    func setProcess(_ process: Process) {
        lock.withLock {
            self.process = process
        }
    }

    func setTimeoutWork(_ work: DispatchWorkItem) {
        lock.withLock {
            if !finished && !cancelled && !timedOut {
                self.timeoutWork = work
            } else {
                work.cancel()
            }
        }
    }

    func cancelTimeoutWork() {
        lock.withLock {
            timeoutWork?.cancel()
            timeoutWork = nil
        }
    }

    func setStdout(_ data: Data) {
        lock.withLock {
            stdoutData = data
        }
    }

    func setStderr(_ data: Data) {
        lock.withLock {
            stderrData = data
        }
    }

    func markTimedOutIfRunning() -> Bool {
        lock.withLock {
            guard !finished, !cancelled else { return false }
            timedOut = true
            return true
        }
    }

    func markCancelledAndTerminate() {
        let targetProcess: Process? = lock.withLock {
            guard !finished else { return nil }
            cancelled = true
            timeoutWork?.cancel()
            timeoutWork = nil
            return process
        }

        if let targetProcess, targetProcess.isRunning {
            targetProcess.terminate()
            let pid = targetProcess.processIdentifier
            if pid > 0 {
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5) {
                    if targetProcess.isRunning {
                        _ = kill(pid, SIGKILL)
                    }
                }
            }
        }
    }

    func finish(exitCode: Int32) -> Outcome {
        lock.withLock {
            finished = true
            timeoutWork?.cancel()
            timeoutWork = nil

            if cancelled {
                return .cancelled
            }
            if timedOut {
                return .timedOut
            }
            return .completed(
                ProcessDataResult(
                    exitCode: exitCode,
                    stdout: stdoutData,
                    stderr: stderrData
                )
            )
        }
    }
}
