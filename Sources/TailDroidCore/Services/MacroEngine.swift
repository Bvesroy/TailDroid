import ApplicationServices
import Combine
import CoreGraphics
import Foundation

// MARK: - MacroRepository

/// Persistent storage and import/export helpers for `MacroDefinition` items.
public enum MacroRepository {
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Default macro storage file location:
    /// `~/Library/Application Support/TailDroid/macros.json`.
    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("TailDroid", isDirectory: true)
            .appendingPathComponent("macros.json", isDirectory: false)
    }

    /// Loads saved macros from `url`, returning an empty array if the file does not exist or cannot be decoded.
    public static func loadMacros(from url: URL = defaultStorageURL()) -> [MacroDefinition] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: url)
            return try makeDecoder().decode([MacroDefinition].self, from: data)
        } catch {
            return []
        }
    }

    /// Saves `macros` atomically to `url`, creating parent directories as needed.
    public static func saveMacros(_ macros: [MacroDefinition], to url: URL = defaultStorageURL()) throws {
        do {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try makeEncoder().encode(macros)
            try data.write(to: url, options: .atomic)
        } catch let error as TailDroidError {
            throw error
        } catch {
            throw TailDroidError.storageWriteFailed(reason: error.localizedDescription)
        }
    }

    /// Validates and exports a single `MacroDefinition` to `url`.
    public static func exportMacro(_ macro: MacroDefinition, to url: URL) throws {
        try validate(macro)
        do {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try makeEncoder().encode(macro)
            try data.write(to: url, options: .atomic)
        } catch let error as TailDroidError {
            throw error
        } catch {
            throw TailDroidError.storageWriteFailed(reason: error.localizedDescription)
        }
    }

    /// Imports a single `MacroDefinition` from `url`, validating its schema and rejecting malformed or empty-name macros.
    public static func importMacro(from url: URL) throws -> MacroDefinition {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw TailDroidError.storageReadFailed(reason: error.localizedDescription)
        }

        let macro: MacroDefinition
        do {
            macro = try makeDecoder().decode(MacroDefinition.self, from: data)
        } catch {
            throw TailDroidError.invalidInput(
                field: "macro",
                reason: "Malformed macro JSON: \(error.localizedDescription)"
            )
        }

        try validate(macro)
        return macro
    }

    /// Validates a `MacroDefinition` and all of its steps.
    public static func validate(_ macro: MacroDefinition) throws {
        let trimmedName = macro.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw TailDroidError.invalidInput(field: "name", reason: "Macro name cannot be empty.")
        }

        for (index, step) in macro.steps.enumerated() {
            let stepField = "steps[\(index)]"
            switch step.kind {
            case .launchApp:
                let pkg = step.packageName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !pkg.isEmpty else {
                    throw TailDroidError.invalidInput(field: "\(stepField).packageName", reason: "launchApp requires a packageName.")
                }
            case .tap, .longPress:
                guard step.startPoint != nil else {
                    throw TailDroidError.invalidInput(field: "\(stepField).startPoint", reason: "\(step.kind.rawValue) requires a startPoint.")
                }
            case .swipe:
                guard step.startPoint != nil, step.endPoint != nil else {
                    throw TailDroidError.invalidInput(field: "\(stepField).endPoint", reason: "swipe requires both startPoint and endPoint.")
                }
            case .inputText:
                guard let text = step.text, !text.isEmpty else {
                    throw TailDroidError.invalidInput(field: "\(stepField).text", reason: "inputText requires non-empty text.")
                }
            case .keyEvent:
                guard step.keyEvent != nil else {
                    throw TailDroidError.invalidInput(field: "\(stepField).keyEvent", reason: "keyEvent requires a keyEvent value.")
                }
            case .wait:
                if let waitMs = step.waitMs, waitMs < 0 {
                    throw TailDroidError.invalidInput(field: "\(stepField).waitMs", reason: "waitMs cannot be negative.")
                }
            case .screenshot:
                break
            case .waitForFocus:
                let expected = step.expectedPackageOrFocus?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                guard !expected.isEmpty else {
                    throw TailDroidError.invalidInput(
                        field: "\(stepField).expectedPackageOrFocus",
                        reason: "waitForFocus requires expectedPackageOrFocus."
                    )
                }
            }
        }
    }
}

// MARK: - MacroRecorder

/// Records user interactions into `MacroStep` items using either a scoped `CGEventTap`
/// (when Accessibility permission is granted and recording is explicitly armed) or manual step entry.
@MainActor
public final class MacroRecorder: ObservableObject {
    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var recordedSteps: [MacroStep] = []
    @Published public private(set) var recordingTargetSize: (width: Int, height: Int) = (1080, 2400)
    @Published public private(set) var accessibilityGranted: Bool = false

    private var tapSession: EventTapSession?

    public init() {
        self.accessibilityGranted = AXIsProcessTrusted()
    }

    /// Arms macro recording. A scoped `CGEventTap` is created only if `AXIsProcessTrusted()` is true;
    /// otherwise `accessibilityGranted` is set to `false` and callers should use `recordManualStep(_:)`.
    public func startRecording(
        targetSize: (width: Int, height: Int) = (1080, 2400),
        windowFrame: CGRect? = nil,
        isLandscape: Bool = false
    ) {
        stopRecording()

        recordingTargetSize = (width: max(1, targetSize.width), height: max(1, targetSize.height))
        recordedSteps = []
        isRecording = true

        let trusted = AXIsProcessTrusted()
        accessibilityGranted = trusted
        guard trusted else {
            return
        }

        let session = EventTapSession(
            windowFrame: windowFrame,
            isLandscape: isLandscape
        ) { [weak self] step in
            Task { @MainActor [weak self] in
                guard let self, self.isRecording else { return }
                self.recordedSteps.append(step)
            }
        }

        if session.start() {
            tapSession = session
        } else {
            accessibilityGranted = false
        }
    }

    /// Stops recording and immediately tears down any active `CGEventTap`.
    public func stopRecording() {
        isRecording = false
        tapSession?.tearDown()
        tapSession = nil
    }

    /// Appends a manually constructed `MacroStep` (always available even when Accessibility is not granted).
    public func recordManualStep(_ step: MacroStep) {
        recordedSteps.append(step)
    }

    /// Converts a window-space `CGPoint` into a `[0, 1]` `NormalizedPoint`, handling scaling,
    /// portrait/landscape rotation, and clamping.
    public func convertWindowPointToNormalized(
        point: CGPoint,
        windowFrame: CGRect,
        isLandscape: Bool
    ) -> NormalizedPoint {
        guard windowFrame.width > 0, windowFrame.height > 0 else {
            return NormalizedPoint(x: 0, y: 0)
        }

        let rawX = (point.x - windowFrame.origin.x) / windowFrame.width
        let rawY = (point.y - windowFrame.origin.y) / windowFrame.height
        let clampedX = min(max(Double(rawX), 0), 1)
        let clampedY = min(max(Double(rawY), 0), 1)

        if isLandscape {
            // Rotate 90 degrees clockwise when mapping portrait-oriented window coordinates to landscape.
            return NormalizedPoint(x: clampedY, y: 1.0 - clampedX)
        }
        return NormalizedPoint(x: clampedX, y: clampedY)
    }
}

/// Non-isolated owner for `CFMachPort` / `CFRunLoopSource` so `deinit` tears down cleanly under Swift 6 concurrency.
private final class EventTapSession: @unchecked Sendable {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let windowFrame: CGRect?
    private let isLandscape: Bool
    private let onStep: @Sendable (MacroStep) -> Void
    private var mouseDownPoint: CGPoint?
    private var mouseDownTimestamp: TimeInterval = 0

    init(
        windowFrame: CGRect?,
        isLandscape: Bool,
        onStep: @escaping @Sendable (MacroStep) -> Void
    ) {
        self.windowFrame = windowFrame
        self.isLandscape = isLandscape
        self.onStep = onStep
    }

    deinit {
        tearDown()
    }

    func start() -> Bool {
        let mask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon -> Unmanaged<CGEvent>? in
                guard let refcon else {
                    return Unmanaged.passUnretained(event)
                }
                let session = Unmanaged<EventTapSession>.fromOpaque(refcon).takeUnretainedValue()
                session.handleEvent(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: userInfo
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.eventTap = tap
        self.runLoopSource = source
        return true
    }

    func tearDown() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
    }

    private func handleEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        guard let frame = windowFrame, frame.width > 0, frame.height > 0 else {
            return
        }

        let location = event.location
        guard frame.contains(location) else {
            return
        }

        switch type {
        case .leftMouseDown:
            mouseDownPoint = location
            mouseDownTimestamp = ProcessInfo.processInfo.systemUptime
        case .leftMouseUp:
            let startLoc = mouseDownPoint ?? location
            let elapsedMs = Int(((ProcessInfo.processInfo.systemUptime - mouseDownTimestamp) * 1000.0).rounded())
            mouseDownPoint = nil

            let startNorm = normalize(point: startLoc, in: frame)
            let endNorm = normalize(point: location, in: frame)
            let distance = hypot(location.x - startLoc.x, location.y - startLoc.y)

            if distance > 12 {
                onStep(MacroStep(
                    kind: .swipe,
                    startPoint: startNorm,
                    endPoint: endNorm,
                    durationMs: max(100, elapsedMs)
                ))
            } else if elapsedMs >= 500 {
                onStep(MacroStep(
                    kind: .longPress,
                    startPoint: startNorm,
                    durationMs: elapsedMs
                ))
            } else {
                onStep(MacroStep(
                    kind: .tap,
                    startPoint: startNorm
                ))
            }
        default:
            break
        }
    }

    private func normalize(point: CGPoint, in frame: CGRect) -> NormalizedPoint {
        let clampedX = min(max(Double((point.x - frame.origin.x) / frame.width), 0), 1)
        let clampedY = min(max(Double((point.y - frame.origin.y) / frame.height), 0), 1)
        if isLandscape {
            return NormalizedPoint(x: clampedY, y: 1.0 - clampedX)
        }
        return NormalizedPoint(x: clampedX, y: clampedY)
    }
}

// MARK: - MacroRunner

/// Executes `MacroDefinition` steps sequentially via typed `ADBClient` methods.
@MainActor
public final class MacroRunner: ObservableObject {
    @Published public private(set) var playbackState: MacroPlaybackState = .idle
    @Published public private(set) var lastLog: [String] = []

    private var runningTask: Task<Void, Never>?

    private static let sensitiveRegexes: [NSRegularExpression] = {
        let patterns = [
            #"\botp\b"#,
            #"\b2fa\b"#,
            #"\bmfa\b"#,
            #"\btwo[- ]?factor\b"#,
            #"\bone[- ]?time\s*(?:password|passcode|code|pin)\b"#,
            #"\bpassword\b"#,
            #"\bpasscode\b"#,
            #"\b(?:verification|security|auth(?:entication)?)\s*code\b"#,
            #"\b(?:pin\s*code|enter\s*pin)\b"#,
            #"\bcvv\b"#,
            #"\bcvc\b"#,
            #"\b(?:credit|debit)\s*card\b"#,
            #"\b(?:apple|google)\s*pay\b"#,
            #"\b(?:auto[- ]?)?(?:approve|authorize|confirm)\s*(?:payment|transaction|transfer|purchase|login)\b"#
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    public init() {}

    /// Security safeguard that detects implicit OTP, password, 2FA, or payment auto-approval patterns.
    public static func containsSensitivePattern(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        return sensitiveRegexes.contains { regex in
            regex.firstMatch(in: trimmed, options: [], range: range) != nil
        }
    }

    /// Starts executing `macro` against `target` using typed `ADBClient` methods.
    public func run(
        macro: MacroDefinition,
        target: String,
        displayWidth: Int,
        displayHeight: Int,
        adb: ADBClient,
        screenshotDir: URL? = nil
    ) {
        runningTask?.cancel()
        lastLog = []

        let totalSteps = macro.steps.count
        playbackState = .running(macroID: macro.id, stepIndex: 0, totalSteps: totalSteps)
        appendLog("Starting macro '\(macro.name)' (\(totalSteps) steps) on \(target).")

        runningTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try MacroRepository.validate(macro)

                for (index, step) in macro.steps.enumerated() {
                    if Task.isCancelled {
                        self.playbackState = .cancelled
                        self.appendLog("Macro cancelled before step \(index + 1).")
                        return
                    }

                    self.playbackState = .running(macroID: macro.id, stepIndex: index, totalSteps: totalSteps)
                    try await self.executeStep(
                        step,
                        stepIndex: index,
                        macroID: macro.id,
                        target: target,
                        displayWidth: displayWidth,
                        displayHeight: displayHeight,
                        adb: adb,
                        screenshotDir: screenshotDir
                    )
                }

                if Task.isCancelled {
                    self.playbackState = .cancelled
                    self.appendLog("Macro cancelled.")
                } else {
                    self.playbackState = .completed(macroID: macro.id)
                    self.appendLog("Macro '\(macro.name)' completed.")
                }
            } catch is CancellationError {
                self.playbackState = .cancelled
                self.appendLog("Macro cancelled.")
            } catch {
                if Task.isCancelled {
                    self.playbackState = .cancelled
                    self.appendLog("Macro cancelled.")
                } else {
                    let message = error.localizedDescription
                    self.playbackState = .failed(message)
                    self.appendLog("Macro failed: \(message)")
                }
            }
            self.runningTask = nil
        }
    }

    /// Immediately cancels any running macro playback and sets `playbackState` to `.cancelled`.
    public func stop() {
        runningTask?.cancel()
        runningTask = nil
        playbackState = .cancelled
        appendLog("Macro playback stopped by user.")
    }

    private func executeStep(
        _ step: MacroStep,
        stepIndex: Int,
        macroID: UUID,
        target: String,
        displayWidth: Int,
        displayHeight: Int,
        adb: ADBClient,
        screenshotDir: URL?
    ) async throws {
        let stepLabel = "Step \(stepIndex + 1) (\(step.kind.rawValue))"

        switch step.kind {
        case .launchApp:
            guard let packageName = step.packageName?.trimmingCharacters(in: .whitespacesAndNewlines), !packageName.isEmpty else {
                throw TailDroidError.invalidInput(field: "packageName", reason: "\(stepLabel) missing packageName.")
            }
            appendLog("\(stepLabel): launching \(packageName)")
            try await adb.launchApp(target: target, packageName: packageName)

        case .tap:
            guard let point = step.startPoint else {
                throw TailDroidError.invalidInput(field: "startPoint", reason: "\(stepLabel) missing startPoint.")
            }
            let coords = point.toPixelCoordinates(width: displayWidth, height: displayHeight)
            appendLog("\(stepLabel): tap (\(coords.x), \(coords.y))")
            try await adb.tap(target: target, x: coords.x, y: coords.y)

        case .swipe:
            guard let start = step.startPoint, let end = step.endPoint else {
                throw TailDroidError.invalidInput(field: "swipe", reason: "\(stepLabel) missing startPoint or endPoint.")
            }
            let startCoords = start.toPixelCoordinates(width: displayWidth, height: displayHeight)
            let endCoords = end.toPixelCoordinates(width: displayWidth, height: displayHeight)
            let durationMs = max(50, step.durationMs ?? 300)
            appendLog("\(stepLabel): swipe (\(startCoords.x), \(startCoords.y)) -> (\(endCoords.x), \(endCoords.y)) in \(durationMs)ms")
            try await adb.swipe(
                target: target,
                x1: startCoords.x,
                y1: startCoords.y,
                x2: endCoords.x,
                y2: endCoords.y,
                durationMs: durationMs
            )

        case .longPress:
            guard let point = step.startPoint else {
                throw TailDroidError.invalidInput(field: "startPoint", reason: "\(stepLabel) missing startPoint.")
            }
            let coords = point.toPixelCoordinates(width: displayWidth, height: displayHeight)
            let durationMs = max(200, step.durationMs ?? 600)
            appendLog("\(stepLabel): longPress (\(coords.x), \(coords.y)) for \(durationMs)ms")
            try await adb.longPress(target: target, x: coords.x, y: coords.y, durationMs: durationMs)

        case .inputText:
            guard let text = step.text, !text.isEmpty else {
                throw TailDroidError.invalidInput(field: "text", reason: "\(stepLabel) missing text.")
            }
            if Self.containsSensitivePattern(text) {
                throw TailDroidError.invalidInput(
                    field: "text",
                    reason: "\(stepLabel) blocked: sensitive OTP/password/2FA/payment input is not permitted."
                )
            }
            appendLog("\(stepLabel): inputText (\(text.count) chars)")
            try await adb.inputText(target: target, text: text)

        case .keyEvent:
            guard let keyEvent = step.keyEvent else {
                throw TailDroidError.invalidInput(field: "keyEvent", reason: "\(stepLabel) missing keyEvent.")
            }
            appendLog("\(stepLabel): keyEvent \(keyEvent.rawValue)")
            try await adb.sendKeyEvent(target: target, keyEvent: keyEvent)

        case .wait:
            let waitMs = max(0, step.waitMs ?? 500)
            appendLog("\(stepLabel): waiting \(waitMs)ms")
            if waitMs > 0 {
                try await Task.sleep(nanoseconds: UInt64(waitMs) * 1_000_000)
            }

        case .screenshot:
            let directory = screenshotDir ?? FileManager.default.temporaryDirectory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let outputURL = directory.appendingPathComponent("macro-\(macroID.uuidString)-step-\(stepIndex + 1).png")
            appendLog("\(stepLabel): capturing screenshot to \(outputURL.lastPathComponent)")
            try await adb.captureScreenshot(target: target, outputURL: outputURL)

        case .waitForFocus:
            guard let expected = step.expectedPackageOrFocus?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !expected.isEmpty else {
                throw TailDroidError.invalidInput(
                    field: "expectedPackageOrFocus",
                    reason: "\(stepLabel) missing expectedPackageOrFocus."
                )
            }
            let timeoutMs = max(500, step.waitMs ?? 10_000)
            let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
            appendLog("\(stepLabel): waiting for focus matching '\(expected)' (timeout \(timeoutMs)ms)")

            while Date() < deadline {
                try Task.checkCancellation()
                if let focused = try await adb.getCurrentFocusedWindow(target: target),
                   focused.localizedCaseInsensitiveContains(expected) {
                    appendLog("\(stepLabel): matched focused window '\(focused)'")
                    return
                }
                try await Task.sleep(nanoseconds: 250_000_000)
            }

            throw TailDroidError.processTimedOut(
                executable: "waitForFocus(\(expected))",
                timeout: TimeInterval(timeoutMs) / 1000.0
            )
        }
    }

    private func appendLog(_ entry: String) {
        lastLog.append(entry)
    }
}
