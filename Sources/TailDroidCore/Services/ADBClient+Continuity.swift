import Foundation

extension ADBClient {
    // MARK: - Continuity Input & Navigation

    /// Sends a single tap event at `(x, y)` on the target device.
    public func tap(target: String, x: Int, y: Int) async throws {
        guard x >= 0, y >= 0 else {
            throw TailDroidError.invalidInput(
                field: "coordinates",
                reason: "Tap coordinates must be non-negative."
            )
        }

        let result = try await runADB([
            "-s", target, "shell", "input", "tap", "\(x)", "\(y)"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell input tap \(x) \(y)",
                result: result
            )
        }
    }

    /// Sends a swipe gesture from `(x1, y1)` to `(x2, y2)` over `durationMs` milliseconds.
    public func swipe(
        target: String,
        x1: Int,
        y1: Int,
        x2: Int,
        y2: Int,
        durationMs: Int = 300
    ) async throws {
        guard x1 >= 0, y1 >= 0, x2 >= 0, y2 >= 0 else {
            throw TailDroidError.invalidInput(
                field: "coordinates",
                reason: "Swipe coordinates must be non-negative."
            )
        }
        guard durationMs > 0 else {
            throw TailDroidError.invalidInput(
                field: "durationMs",
                reason: "Swipe duration must be greater than zero."
            )
        }

        let result = try await runADB([
            "-s", target, "shell", "input", "swipe",
            "\(x1)", "\(y1)", "\(x2)", "\(y2)", "\(durationMs)"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell input swipe \(x1) \(y1) \(x2) \(y2) \(durationMs)",
                result: result
            )
        }
    }

    /// Sends a long-press gesture at `(x, y)` by performing a stationary swipe for `durationMs` milliseconds.
    public func longPress(
        target: String,
        x: Int,
        y: Int,
        durationMs: Int = 750
    ) async throws {
        try await swipe(
            target: target,
            x1: x,
            y1: y,
            x2: x,
            y2: y,
            durationMs: durationMs
        )
    }

    /// Types sanitized text into the focused input field on the target device without allowing shell execution.
    public func inputText(target: String, text: String) async throws {
        guard !text.contains("\0") else {
            throw TailDroidError.invalidInput(
                field: "text",
                reason: "Input text must not contain NUL bytes."
            )
        }

        let sanitized = Self.sanitizeInputText(text)
        guard !sanitized.isEmpty else { return }

        let quoted = Self.shellQuote(sanitized)
        let result = try await runADB([
            "-s", target, "shell", "input", "text", quoted
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell input text",
                result: result
            )
        }
    }

    /// Opens an `http` or `https` URL on the target device using Android's `VIEW` intent.
    public func openURL(target: String, url: URL) async throws {
        guard let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            throw TailDroidError.invalidInput(
                field: "url",
                reason: "Only http and https URLs with a valid host are supported."
            )
        }

        let rawURL = url.absoluteString
        guard !rawURL.contains(where: \.isNewline), !rawURL.contains("\0") else {
            throw TailDroidError.invalidInput(
                field: "url",
                reason: "URL must not contain control characters."
            )
        }

        let quotedURL = Self.shellQuote(rawURL)
        let result = try await runADB([
            "-s", target, "shell", "am", "start",
            "-a", "android.intent.action.VIEW",
            "-d", quotedURL
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell am start -a android.intent.action.VIEW",
                result: result
            )
        }
    }

    /// Returns the currently focused window or app component from `dumpsys window`, if available.
    public func getCurrentFocusedWindow(target: String) async throws -> String? {
        let result = try await runADB([
            "-s", target, "shell",
            "dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'"
        ])

        // `grep -E` exits with status 1 when no lines match; treat that as no focused window.
        if !result.succeeded {
            if result.exitCode == 1 && result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return nil
            }
            throw mappedADBError(
                target: target,
                command: "shell dumpsys window",
                result: result
            )
        }

        return Self.parseFocusedWindow(from: result.stdout)
    }

    /// Returns `true` when `dumpsys window` reports an active keyguard or lockscreen.
    public func isDeviceLocked(target: String) async throws -> Bool {
        let result = try await runADB([
            "-s", target, "shell",
            "dumpsys window | grep -E 'mDreamingLockscreen|mShowingLockscreen|isStatusBarKeyguard|mKeyguardShowing'"
        ])

        // `grep -E` exits with status 1 when no lines match; treat that as unlocked.
        if !result.succeeded {
            if result.exitCode == 1 && result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return false
            }
            throw mappedADBError(
                target: target,
                command: "shell dumpsys window",
                result: result
            )
        }

        return Self.parseKeyguardLocked(from: result.stdout)
    }

    /// Wakes the device, dismisses the lockscreen swipe guard, types a one-time PIN, and submits it.
    public func unlockWithOneTimePIN(target: String, pin: String) async throws {
        let trimmedPIN = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPIN.isEmpty,
              trimmedPIN.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value <= 0x7E }) else {
            throw TailDroidError.invalidInput(
                field: "pin",
                reason: "PIN must be non-empty printable ASCII without control characters."
            )
        }

        try await setPhysicalScreenPower(target: target, on: true)
        try await Task.sleep(nanoseconds: 250_000_000)
        try await swipe(target: target, x1: 540, y1: 1800, x2: 540, y2: 600, durationMs: 250)
        try await Task.sleep(nanoseconds: 350_000_000)
        try await inputText(target: target, text: trimmedPIN)
        try await Task.sleep(nanoseconds: 150_000_000)
        try await sendRawKeyEvent(target: target, keyCode: 66)
    }

    /// Wakes (`KEYCODE_WAKEUP`) or sleeps (`KEYCODE_SLEEP`) the physical device screen.
    public func setPhysicalScreenPower(target: String, on: Bool) async throws {
        try await sendRawKeyEvent(target: target, keyCode: on ? 224 : 223)
    }

    private func sendRawKeyEvent(target: String, keyCode: Int) async throws {
        let result = try await runADB([
            "-s", target, "shell", "input", "keyevent", "\(keyCode)"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell input keyevent \(keyCode)",
                result: result
            )
        }
    }

    // MARK: - Hotspot & Tethering

    /// Probes the target device's Wi-Fi hotspot capability and current state safely.
    public func probeHotspotState(target: String) async throws -> HotspotState {
        let wifiStatusResult = try await runADB([
            "-s", target, "shell", "cmd", "wifi", "status"
        ])
        try throwIfTransportError(target: target, command: "shell cmd wifi status", result: wifiStatusResult)

        let dumpsysWifiResult = try await runADB([
            "-s", target, "shell", "dumpsys", "wifi"
        ])
        try throwIfTransportError(target: target, command: "shell dumpsys wifi", result: dumpsysWifiResult)

        let tetherDunResult = try await runADB([
            "-s", target, "shell", "settings", "get", "global", "tether_dun_required"
        ])
        try throwIfTransportError(
            target: target,
            command: "shell settings get global tether_dun_required",
            result: tetherDunResult
        )

        return Self.parseHotspotState(
            wifiStatusOutput: wifiStatusResult.stdout + "\n" + wifiStatusResult.stderr,
            dumpsysWifiOutput: dumpsysWifiResult.stdout + "\n" + dumpsysWifiResult.stderr,
            tetherDunOutput: tetherDunResult.succeeded ? tetherDunResult.stdout : nil,
            checkedAt: Date()
        )
    }

    /// Attempts to enable or disable the device's Wi-Fi hotspot if supported, verifying the resulting state.
    public func setHotspotEnabled(target: String, enabled: Bool) async throws -> HotspotState {
        let probe = try await probeHotspotState(target: target)
        guard probe.capabilitySupported,
              probe.status != .unsupported,
              probe.status != .permissionRequired else {
            return probe
        }

        let desiredStatus: HotspotStatus = enabled ? .enabled : .disabled
        if probe.status == desiredStatus {
            return probe
        }

        let subcommand = enabled ? "start-softap" : "stop-softap"
        let result = try await runADB([
            "-s", target, "shell", "cmd", "wifi", subcommand
        ])
        try throwIfTransportError(target: target, command: "shell cmd wifi \(subcommand)", result: result)

        let combined = "\(result.stdout)\n\(result.stderr)"
        let lower = combined.lowercased()

        if Self.indicatesPermissionError(lower) {
            return HotspotState(
                status: .permissionRequired,
                capabilitySupported: false,
                ssid: probe.ssid,
                detailMessage: nonEmptyDetail(result),
                lastCheckedAt: Date()
            )
        }

        if !result.succeeded && Self.indicatesUnsupported(lower) {
            return HotspotState(
                status: .unsupported,
                capabilitySupported: false,
                ssid: probe.ssid,
                detailMessage: nonEmptyDetail(result),
                lastCheckedAt: Date()
            )
        }

        let verified = try await probeHotspotState(target: target)
        if verified.status == desiredStatus ||
            verified.status == .permissionRequired ||
            verified.status == .unsupported {
            return verified
        }

        return HotspotState(
            status: .unsupported,
            capabilitySupported: false,
            ssid: verified.ssid ?? probe.ssid,
            detailMessage: "Hotspot state did not change after \(subcommand); OEM or permission policy may block ADB control.",
            lastCheckedAt: Date()
        )
    }

    /// Opens Android's Tethering & Mobile Hotspot settings screen on the target device.
    public func openTetheringSettings(target: String) async throws {
        let result = try await runADB([
            "-s", target, "shell", "am", "start",
            "-a", "android.settings.TETHER_SETTINGS"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell am start -a android.settings.TETHER_SETTINGS",
                result: result
            )
        }
    }

    // MARK: - Continuity Parsing & Sanitization Helpers

    /// Sanitizes user text for `adb shell input text` by stripping control characters and encoding spaces as `%s`.
    static func sanitizeInputText(_ text: String) -> String {
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)

        for scalar in text.unicodeScalars {
            if scalar == " " {
                scalars.append("%")
                scalars.append("s")
            } else if scalar.value < 0x20 || scalar.value == 0x7F {
                // Drop ASCII control characters (newlines, tabs, NUL, DEL) so `input text` cannot break lines.
                continue
            } else {
                scalars.append(scalar)
            }
        }

        return String(String.UnicodeScalarView(scalars))
    }

    /// Returns `true` when `dumpsys window` output indicates an active lockscreen or keyguard.
    public static func parseKeyguardLocked(from output: String) -> Bool {
        let lockedIndicators = [
            "mdreaminglockscreen=true",
            "mshowinglockscreen=true",
            "isstatusbarkeyguard=true",
            "mkeyguardshowing=true",
            "showing=true"
        ]

        return output
            .components(separatedBy: .newlines)
            .contains { rawLine in
                let line = rawLine.lowercased()
                return lockedIndicators.contains { line.contains($0) }
            }
    }

    /// Extracts the focused component or window identifier from `dumpsys window` output.
    static func parseFocusedWindow(from output: String) -> String? {
        let lines = output.components(separatedBy: .newlines)
        var fallbackApp: String?

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("mCurrentFocus=") {
                if let extracted = extractWindowComponent(from: line) {
                    return extracted
                }
            } else if line.hasPrefix("mFocusedApp="), fallbackApp == nil {
                fallbackApp = extractWindowComponent(from: line)
            }
        }

        return fallbackApp
    }

    private static func extractWindowComponent(from line: String) -> String? {
        guard let equalsIndex = line.firstIndex(of: "=") else { return nil }
        let value = String(line[line.index(after: equalsIndex)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == "null" {
            return nil
        }

        if let openBrace = value.firstIndex(of: "{"),
           let closeBrace = value.lastIndex(of: "}"),
           openBrace < closeBrace {
            let inner = String(value[value.index(after: openBrace)..<closeBrace])
            let tokens = inner.split(whereSeparator: \.isWhitespace).map(String.init)
            if let component = tokens.first(where: { $0.contains("/") && $0 != "null" }) {
                return component
            }
            if let lastToken = tokens.last, lastToken != "null" {
                return lastToken
            }
            return nil
        }

        return value
    }

    static func parseHotspotState(
        wifiStatusOutput: String,
        dumpsysWifiOutput: String,
        tetherDunOutput: String?,
        checkedAt: Date = Date()
    ) -> HotspotState {
        let combined = "\(wifiStatusOutput)\n\(dumpsysWifiOutput)"
        let lower = combined.lowercased()
        let ssid = extractSoftAPSSID(from: combined)

        if indicatesPermissionError(lower) {
            return HotspotState(
                status: .permissionRequired,
                capabilitySupported: false,
                ssid: ssid,
                detailMessage: "Android denied Wi-Fi/SoftAP inspection over ADB.",
                lastCheckedAt: checkedAt
            )
        }

        let isEnabled =
            lower.contains("softap is enabled") ||
            lower.contains("mwifiapstate=13") ||
            lower.contains("wifiapstate=13") ||
            lower.contains("curstate=startedstate") ||
            lower.contains("curstate=enabledstate") ||
            lower.contains("ap state: enabled")

        if isEnabled {
            return HotspotState(
                status: .enabled,
                capabilitySupported: true,
                ssid: ssid,
                detailMessage: "Hotspot is active.",
                lastCheckedAt: checkedAt
            )
        }

        let isDisabled =
            lower.contains("softap is disabled") ||
            lower.contains("mwifiapstate=11") ||
            lower.contains("wifiapstate=11") ||
            lower.contains("curstate=stoppedstate") ||
            lower.contains("curstate=disabledstate") ||
            lower.contains("ap state: disabled")

        if isDisabled {
            let dunSuffix: String
            if let dun = tetherDunOutput?.trimmingCharacters(in: .whitespacesAndNewlines),
               !dun.isEmpty,
               dun != "null" {
                dunSuffix = " (tether_dun_required=\(dun))"
            } else {
                dunSuffix = ""
            }
            return HotspotState(
                status: .disabled,
                capabilitySupported: true,
                ssid: ssid,
                detailMessage: "Hotspot is disabled.\(dunSuffix)",
                lastCheckedAt: checkedAt
            )
        }

        if indicatesUnsupported(lower) {
            return HotspotState(
                status: .unsupported,
                capabilitySupported: false,
                ssid: ssid,
                detailMessage: "SoftAP control is unsupported on this device.",
                lastCheckedAt: checkedAt
            )
        }

        return HotspotState(
            status: .unknown,
            capabilitySupported: false,
            ssid: ssid,
            detailMessage: "Unable to determine hotspot state from ADB.",
            lastCheckedAt: checkedAt
        )
    }

    private func throwIfTransportError(
        target: String,
        command: String,
        result: ProcessResult
    ) throws {
        guard !result.succeeded else { return }
        let combined = "\(result.stdout) \(result.stderr)".lowercased()
        if combined.contains("unauthorized") ||
            combined.contains("offline") ||
            combined.contains("not found") ||
            combined.contains("no devices") {
            throw mappedADBError(target: target, command: command, result: result)
        }
    }

    private static func indicatesPermissionError(_ lowercasedOutput: String) -> Bool {
        lowercasedOutput.contains("permission denial") ||
        lowercasedOutput.contains("securityexception") ||
        lowercasedOutput.contains("not allowed") ||
        lowercasedOutput.contains("requires android.permission")
    }

    private static func indicatesUnsupported(_ lowercasedOutput: String) -> Bool {
        lowercasedOutput.contains("unknown command") ||
        lowercasedOutput.contains("not supported") ||
        lowercasedOutput.contains("unsupported") ||
        lowercasedOutput.contains("can't find service: wifi")
    }

    private static func extractSoftAPSSID(from output: String) -> String? {
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("SSID:") || line.hasPrefix("mSsid=") || line.hasPrefix("ssid=") {
                let separator: Character = line.contains("=") ? "=" : ":"
                if let idx = line.firstIndex(of: separator) {
                    let rawValue = String(line[line.index(after: idx)...])
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    if !rawValue.isEmpty && rawValue != "null" && rawValue != "<unknown ssid>" {
                        return rawValue
                    }
                }
            }
        }
        return nil
    }
}
