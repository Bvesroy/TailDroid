import Foundation

/// `ADBServicing` implementation backed by the `adb` CLI.
public struct ADBClient: ADBServicing, Sendable {
    public let adbPath: String
    public let defaultTimeout: TimeInterval
    private let processRunner: any ProcessRunning

    public init(
        processRunner: any ProcessRunning = ProcessRunner(),
        adbPath: String = BinaryLocator.locateADB() ?? "/opt/homebrew/bin/adb",
        defaultTimeout: TimeInterval = 15
    ) {
        self.processRunner = processRunner
        self.adbPath = adbPath
        self.defaultTimeout = defaultTimeout
    }

    public func listDevices() async throws -> [ADBDeviceInfo] {
        let result = try await runADB(["devices", "-l"])
        guard result.succeeded else {
            throw TailDroidError.adbCommandFailed(
                command: "devices -l",
                stderr: nonEmptyDetail(result)
            )
        }
        return Self.parseDevicesOutput(result.stdout)
    }

    /// Parses the output of `adb devices -l` into `ADBDeviceInfo` entries.
    public static func parseDevicesOutput(_ output: String) -> [ADBDeviceInfo] {
        var devices: [ADBDeviceInfo] = []

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("List of devices attached") { continue }
            if line.hasPrefix("*") { continue }

            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 2 else { continue }

            let serial = tokens[0]
            let stateToken = tokens[1]
            let authState: ADBAuthState
            switch stateToken {
            case "device":
                authState = .authorized
            case "unauthorized":
                authState = .unauthorized
            case "offline":
                authState = .offline
            default:
                continue
            }

            var product: String?
            var model: String?
            var device: String?
            var transportID: String?

            for token in tokens.dropFirst(2) {
                if let value = token.valueAfterPrefix("product:") {
                    product = value
                } else if let value = token.valueAfterPrefix("model:") {
                    model = value
                } else if let value = token.valueAfterPrefix("device:") {
                    device = value
                } else if let value = token.valueAfterPrefix("transport_id:") {
                    transportID = value
                }
            }

            devices.append(
                ADBDeviceInfo(
                    serial: serial,
                    authState: authState,
                    product: product,
                    model: model,
                    device: device,
                    transportID: transportID
                )
            )
        }

        return devices
    }

    public func listMdnsServices() async throws -> [ADBMdnsService] {
        do {
            let result = try await runADB(["mdns", "services"], timeout: 5)
            let combined = "\(result.stdout)\n\(result.stderr)".lowercased()
            if combined.contains("mdns daemon unavailable") && result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return []
            }
            return Self.parseMdnsServicesOutput(result.stdout)
        } catch {
            return []
        }
    }

    /// Parses the output of `adb mdns services` into `ADBMdnsService` entries.
    public static func parseMdnsServicesOutput(_ output: String) -> [ADBMdnsService] {
        var services: [ADBMdnsService] = []

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("list of discovered") || lower.contains("mdns daemon unavailable") {
                continue
            }

            let tokens = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard tokens.count >= 3 else { continue }

            let endpointToken = tokens[tokens.count - 1]
            guard let colonIndex = endpointToken.lastIndex(of: ":") else { continue }
            let host = String(endpointToken[..<colonIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let portString = String(endpointToken[endpointToken.index(after: colonIndex)...])
            guard !host.isEmpty,
                  let port = Int(portString),
                  (1...65535).contains(port) else {
                continue
            }

            let serviceType = tokens.first(where: { $0.contains("_adb-tls-") }) ?? tokens[tokens.count - 2]
            let serviceName = tokens[0]
            guard !serviceName.isEmpty, !serviceType.isEmpty else { continue }

            services.append(
                ADBMdnsService(
                    serviceName: serviceName,
                    serviceType: serviceType,
                    host: host,
                    port: port
                )
            )
        }

        return services
    }

    public func grantWriteSecureSettings(target: String, packageName: String) async throws {
        let validPackage = try validatedPackageName(packageName)
        let result = try await runADB([
            "-s", target, "shell", "pm", "grant", validPackage,
            "android.permission.WRITE_SECURE_SETTINGS"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell pm grant \(validPackage) android.permission.WRITE_SECURE_SETTINGS",
                result: result
            )
        }
    }

    public func grantAllCompanionPermissions(target: String, packageName: String) async throws {
        let validPackage = try validatedPackageName(packageName)

        let bestEffortCommands: [[String]] = [
            ["-s", target, "shell", "pm", "grant", validPackage, "android.permission.WRITE_SECURE_SETTINGS"],
            ["-s", target, "shell", "dumpsys", "deviceidle", "whitelist", "+\(validPackage)"],
            ["-s", target, "shell", "appops", "set", validPackage, "RUN_IN_BACKGROUND", "allow"],
            ["-s", target, "shell", "appops", "set", validPackage, "RUN_ANY_IN_BACKGROUND", "allow"]
        ]

        for args in bestEffortCommands {
            let result = try await runADB(args)
            if !result.succeeded {
                try throwIfDisconnected(
                    target: target,
                    command: args.dropFirst(2).joined(separator: " "),
                    result: result
                )
            }
        }

        let fgArgs = [
            "-s", target, "shell", "am", "start-foreground-service",
            "-n", "\(validPackage)/.CompanionKeepAliveService"
        ]
        let fgResult = try await runADB(fgArgs)
        let fgOutputLower = "\(fgResult.stdout) \(fgResult.stderr)".lowercased()
        if !fgResult.succeeded || fgOutputLower.contains("error:") {
            try throwIfDisconnected(
                target: target,
                command: "shell am start-foreground-service -n \(validPackage)/.CompanionKeepAliveService",
                result: fgResult
            )
            let legacyArgs = [
                "-s", target, "shell", "am", "startservice",
                "-n", "\(validPackage)/.CompanionKeepAliveService"
            ]
            let legacyResult = try await runADB(legacyArgs)
            if !legacyResult.succeeded {
                try throwIfDisconnected(
                    target: target,
                    command: "shell am startservice -n \(validPackage)/.CompanionKeepAliveService",
                    result: legacyResult
                )
            }
        }
    }

    private func throwIfDisconnected(target: String, command: String, result: ProcessResult) throws {
        let error = mappedADBError(target: target, command: command, result: result)
        switch error {
        case .adbDeviceNotFound, .adbDeviceOffline, .adbUnauthorized:
            throw error
        default:
            break
        }
    }

    public func setWirelessDebuggingEnabled(target: String, enabled: Bool) async throws {
        let value = enabled ? "1" : "0"
        let result = try await runADB([
            "-s", target, "shell", "settings", "put", "global", "adb_wifi_enabled", value
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell settings put global adb_wifi_enabled \(value)",
                result: result
            )
        }
    }

    public func hasWriteSecureSettings(target: String, packageName: String) async throws -> Bool {
        let validPackage = try validatedPackageName(packageName)
        let result = try await runADB([
            "-s", target, "shell", "dumpsys", "package", validPackage
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell dumpsys package \(validPackage)",
                result: result
            )
        }
        return result.stdout.contains("WRITE_SECURE_SETTINGS: granted=true")
    }

    public func checkAuthState(target: String) async throws -> ADBAuthState {
        let devices = try await listDevices()
        return devices.first(where: { $0.serial == target })?.authState ?? .notFound
    }

    public func pair(host: String, port: Int, code: String) async throws {
        let endpoint = "\(host):\(port)"
        let result = try await runADB(["pair", endpoint, code], timeout: 30)
        let combined = "\(result.stdout)\n\(result.stderr)"
        let lower = combined.lowercased()

        guard result.succeeded,
              lower.contains("successfully paired") || !lower.contains("failed") else {
            throw TailDroidError.adbPairingFailed(reason: nonEmptyDetail(result))
        }
    }

    public func enableTCPIP(serial: String, port: Int) async throws {
        let result = try await runADB(["-s", serial, "tcpip", "\(port)"])
        if !result.succeeded {
            throw mappedADBError(target: serial, command: "tcpip \(port)", result: result)
        }
    }

    public func connect(host: String, port: Int) async throws {
        let target = "\(host):\(port)"
        let result = try await runADB(["connect", target])
        let stdoutLower = result.stdout.lowercased()

        let connected = result.succeeded && (
            stdoutLower.contains("connected to") ||
            stdoutLower.contains("already connected to")
        )
        if !connected {
            throw TailDroidError.adbConnectionFailed(
                target: target,
                reason: nonEmptyDetail(result)
            )
        }
    }

    public func disconnect(target: String) async throws {
        let result = try await runADB(["disconnect", target])
        if !result.succeeded {
            throw TailDroidError.adbCommandFailed(
                command: "disconnect \(target)",
                stderr: nonEmptyDetail(result)
            )
        }
    }

    public func getState(target: String) async throws -> ADBAuthState {
        let result = try await runADB(["-s", target, "get-state"])
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let combined = "\(result.stdout) \(result.stderr)".lowercased()

        if result.succeeded && stdout == "device" {
            return .authorized
        }
        if combined.contains("unauthorized") {
            return .unauthorized
        }
        if combined.contains("offline") {
            return .offline
        }
        if combined.contains("not found") || combined.contains("no devices") {
            return .notFound
        }
        return .notFound
    }

    public func getDeviceProperty(target: String, property: String) async throws -> String? {
        let result = try await runADB(["-s", target, "shell", "getprop", property])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "shell getprop \(property)", result: result)
        }
        let value = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public func getBootID(target: String) async throws -> String? {
        let result = try await runADB([
            "-s", target, "shell", "cat", "/proc/sys/kernel/random/boot_id"
        ])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "shell cat boot_id", result: result)
        }
        let value = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public func pushFile(target: String, localURL: URL, remotePath: String) async throws {
        let result = try await runADB(
            ["-s", target, "push", localURL.path, remotePath],
            timeout: 120
        )
        if !result.succeeded {
            throw mappedADBError(target: target, command: "push", result: result)
        }
    }

    public func pullFile(target: String, remotePath: String, localURL: URL) async throws {
        let result = try await runADB(
            ["-s", target, "pull", remotePath, localURL.path],
            timeout: 120
        )
        if !result.succeeded {
            throw mappedADBError(target: target, command: "pull", result: result)
        }
    }

    public static func mimeType(forPath path: String) -> String {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "png":
            return "image/png"
        case "jpg", "jpeg":
            return "image/jpeg"
        case "webp":
            return "image/webp"
        case "gif":
            return "image/gif"
        case "mp4":
            return "video/mp4"
        case "mov", "m4v":
            return "video/quicktime"
        case "mp3":
            return "audio/mpeg"
        case "wav":
            return "audio/wav"
        case "m4a":
            return "audio/mp4"
        case "pdf":
            return "application/pdf"
        case "txt", "log", "md":
            return "text/plain"
        default:
            return "*/*"
        }
    }

    public func openRemoteFile(target: String, remotePath: String) async throws {
        let quotedURI = Self.shellQuote("file://\(remotePath)")
        let result = try await runADB(
            [
                "-s", target,
                "shell", "am", "start",
                "-a", "android.intent.action.VIEW",
                "-d", quotedURI,
                "-t", Self.mimeType(forPath: remotePath),
                "--activity-clear-top"
            ],
            timeout: 15
        )
        if !result.succeeded {
            throw mappedADBError(target: target, command: "openRemoteFile", result: result)
        }
    }

    public func captureScreenshot(target: String, outputURL: URL) async throws {
        let args = ["-s", target, "exec-out", "screencap", "-p"]

        if let concreteRunner = processRunner as? ProcessRunner {
            let dataResult = try await concreteRunner.runData(
                executable: adbPath,
                arguments: args,
                timeout: 30
            )
            guard dataResult.succeeded, !dataResult.stdout.isEmpty else {
                let stderr = String(decoding: dataResult.stderr, as: UTF8.self)
                throw TailDroidError.adbCommandFailed(
                    command: "exec-out screencap -p",
                    stderr: stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            try dataResult.stdout.write(to: outputURL, options: .atomic)
            return
        }

        let result = try await runADB(args, timeout: 30)
        guard result.succeeded, !result.stdout.isEmpty else {
            throw mappedADBError(target: target, command: "exec-out screencap -p", result: result)
        }
        try Data(result.stdout.utf8).write(to: outputURL, options: .atomic)
    }

    public func getClipboard(target: String) async throws -> String? {
        // Best-effort clipboard read across Android versions.
        if let result = try? await runADB(["-s", target, "shell", "cmd", "clipboard", "get"]),
           result.succeeded {
            let text = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            if !text.isEmpty,
               !lower.contains("unknown command"),
               !lower.contains("exception"),
               !lower.contains("ensurewithinmemorylimit"),
               !lower.contains("above allowed limit") {
                return text
            }
        }

        if let result = try? await runADB([
            "-s", target, "shell", "service", "call", "clipboard", "2", "s16", "com.android.shell"
        ]), result.succeeded {
            if let parsed = Self.parseServiceCallParcelString(result.stdout) {
                return parsed
            }
        }

        return nil
    }

    public func setClipboard(target: String, text: String) async throws {
        let quoted = Self.shellQuote(text)
        let cmdResult = try await runADB([
            "-s", target, "shell", "cmd", "clipboard", "set", quoted
        ])
        if cmdResult.succeeded && !cmdResult.stdout.lowercased().contains("unknown command") {
            return
        }

        let broadcastResult = try await runADB([
            "-s", target, "shell", "am", "broadcast",
            "-a", "clipper.set",
            "-e", "text", quoted
        ])
        if !broadcastResult.succeeded {
            throw mappedADBError(
                target: target,
                command: "setClipboard",
                result: cmdResult.stderr.isEmpty ? broadcastResult : cmdResult
            )
        }
    }

    public func sendKeyEvent(target: String, keyEvent: AndroidKeyEvent) async throws {
        let result = try await runADB([
            "-s", target, "shell", "input", "keyevent", "\(keyEvent.rawValue)"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell input keyevent \(keyEvent.rawValue)",
                result: result
            )
        }
    }

    public func setAutoRotation(target: String, enabled: Bool) async throws {
        let value = enabled ? "1" : "0"
        let result = try await runADB([
            "-s", target, "shell", "settings", "put", "system", "accelerometer_rotation", value
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell settings put system accelerometer_rotation \(value)",
                result: result
            )
        }
    }

    public func installAPK(target: String, apkURL: URL) async throws {
        guard apkURL.pathExtension.lowercased() == "apk" else {
            throw TailDroidError.invalidInput(
                field: "apkURL",
                reason: "File must have a .apk extension."
            )
        }
        guard FileManager.default.fileExists(atPath: apkURL.path) else {
            throw TailDroidError.invalidInput(
                field: "apkURL",
                reason: "APK file does not exist at \(apkURL.path)."
            )
        }

        let result = try await runADB(
            ["-s", target, "install", "-r", "-g", apkURL.path],
            timeout: 120
        )
        let stdoutLower = result.stdout.lowercased()
        guard result.succeeded, stdoutLower.contains("success") else {
            throw TailDroidError.adbCommandFailed(
                command: "install -r -g",
                stderr: nonEmptyDetail(result)
            )
        }
    }

    public func restartADBServer() async throws {
        let killResult = try await runADB(["kill-server"])
        if !killResult.succeeded {
            throw TailDroidError.adbCommandFailed(
                command: "kill-server",
                stderr: nonEmptyDetail(killResult)
            )
        }

        let startResult = try await runADB(["start-server"])
        if !startResult.succeeded {
            throw TailDroidError.adbCommandFailed(
                command: "start-server",
                stderr: nonEmptyDetail(startResult)
            )
        }
    }

    public func getBatteryInfo(target: String) async throws -> DeviceBatteryInfo? {
        let result = try await runADB(["-s", target, "shell", "dumpsys", "battery"])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell dumpsys battery",
                result: result
            )
        }
        return Self.parseBatteryInfo(from: result.stdout)
    }

    /// Parses `dumpsys battery` output into `DeviceBatteryInfo`.
    public static func parseBatteryInfo(from output: String) -> DeviceBatteryInfo? {
        var level: Int?
        var isCharging = false
        var temperatureC: Double?

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let value = line[line.index(after: colonIndex)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)

            switch key {
            case "level":
                level = Int(value)
            case "ac powered", "usb powered", "wireless powered":
                if value.lowercased() == "true" {
                    isCharging = true
                }
            case "status":
                if Int(value) == 2 {
                    isCharging = true
                }
            case "temperature":
                if let rawTemp = Double(value) {
                    temperatureC = rawTemp / 10.0
                }
            default:
                break
            }
        }

        guard let parsedLevel = level else {
            return nil
        }
        return DeviceBatteryInfo(
            level: parsedLevel,
            isCharging: isCharging,
            temperatureC: temperatureC
        )
    }

    public func fetchNotifications(target: String) async throws -> [AndroidNotification] {
        let primaryResult = try await runADB([
            "-s", target, "shell", "dumpsys", "notification", "--noredact"
        ])

        let output: String
        if primaryResult.succeeded,
           !primaryResult.stdout.lowercased().contains("unknown option") {
            output = primaryResult.stdout
        } else {
            let fallbackResult = try await runADB([
                "-s", target, "shell", "dumpsys", "notification"
            ])
            if !fallbackResult.succeeded {
                throw mappedADBError(
                    target: target,
                    command: "shell dumpsys notification",
                    result: fallbackResult
                )
            }
            output = fallbackResult.stdout
        }

        return Self.parseNotifications(from: output)
    }

    /// Parses `NotificationRecord(` entries from `dumpsys notification` output.
    public static func parseNotifications(from output: String) -> [AndroidNotification] {
        var notifications: [AndroidNotification] = []
        var seenIDs: Set<String> = []

        var inRecord = false
        var currentID: String?
        var currentPackage: String?
        var currentTitle = ""
        var currentBigTitle = ""
        var currentText = ""
        var currentBigText = ""
        var currentSubText = ""
        var currentTextLines: [String] = []
        var currentPostTime: Date?

        func flushCurrentRecord() {
            guard inRecord,
                  let id = currentID, !id.isEmpty,
                  let pkg = currentPackage, !pkg.isEmpty else {
                return
            }
            let trimmedTitle = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBigTitle = currentBigTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTitle: String
            if !trimmedBigTitle.isEmpty && (trimmedTitle.isEmpty || trimmedBigTitle.count >= trimmedTitle.count) {
                resolvedTitle = trimmedBigTitle
            } else {
                resolvedTitle = trimmedTitle
            }

            let trimmedText = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBigText = currentBigText.trimmingCharacters(in: .whitespacesAndNewlines)
            let joinedTextLines = currentTextLines
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")

            var resolvedText: String
            if !trimmedBigText.isEmpty {
                resolvedText = trimmedBigText
            } else if !joinedTextLines.isEmpty {
                resolvedText = joinedTextLines
            } else {
                resolvedText = trimmedText
            }

            let trimmedSubText = currentSubText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSubText.isEmpty && !resolvedText.contains(trimmedSubText) {
                if resolvedText.isEmpty {
                    resolvedText = trimmedSubText
                } else {
                    resolvedText = "\(trimmedSubText)\n\(resolvedText)"
                }
            }

            guard !resolvedTitle.isEmpty || !resolvedText.isEmpty else {
                return
            }
            guard seenIDs.insert(id).inserted else {
                return
            }
            notifications.append(
                AndroidNotification(
                    id: id,
                    packageName: pkg,
                    title: resolvedTitle,
                    text: resolvedText,
                    postTime: currentPostTime
                )
            )
        }

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.contains("NotificationRecord(") {
                flushCurrentRecord()
                inRecord = true
                currentID = nil
                currentPackage = nil
                currentTitle = ""
                currentBigTitle = ""
                currentText = ""
                currentBigText = ""
                currentSubText = ""
                currentTextLines = []
                currentPostTime = nil

                if let pkg = extractTokenValue(prefix: "pkg=", in: line) {
                    currentPackage = pkg
                }
                if let key = extractTokenValue(prefix: "key=", in: line) {
                    currentID = key.hasSuffix(":") ? String(key.dropLast()) : key
                }
                continue
            }

            guard inRecord else { continue }

            if currentPackage == nil, line.hasPrefix("pkg=") {
                currentPackage = String(line.dropFirst("pkg=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            } else if currentID == nil, line.hasPrefix("key=") {
                let rawKey = String(line.dropFirst("key=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                currentID = rawKey.hasSuffix(":") ? String(rawKey.dropLast()) : rawKey
            } else if line.hasPrefix("postTime="),
                      let ms = Double(line.dropFirst("postTime=".count).trimmingCharacters(in: .whitespacesAndNewlines)),
                      ms > 0 {
                currentPostTime = Date(timeIntervalSince1970: ms / 1000.0)
            } else if line.hasPrefix("android.title=") {
                currentTitle = extractNotificationExtraValue(from: line, key: "android.title=")
            } else if line.hasPrefix("android.title.big=") {
                currentBigTitle = extractNotificationExtraValue(from: line, key: "android.title.big=")
            } else if line.hasPrefix("android.text=") {
                currentText = extractNotificationExtraValue(from: line, key: "android.text=")
            } else if line.hasPrefix("android.bigText=") {
                currentBigText = extractNotificationExtraValue(from: line, key: "android.bigText=")
            } else if line.hasPrefix("android.subText=") {
                currentSubText = extractNotificationExtraValue(from: line, key: "android.subText=")
            } else if line.hasPrefix("android.textLines=") {
                currentTextLines = extractNotificationTextLines(from: line, key: "android.textLines=")
            }
        }

        flushCurrentRecord()
        return notifications
    }

    public func listInstalledPackages(target: String) async throws -> [String] {
        let result = try await runADB(["-s", target, "shell", "pm", "list", "packages", "-3"])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell pm list packages -3",
                result: result
            )
        }

        return result.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .compactMap { line -> String? in
                guard !line.isEmpty else { return nil }
                if line.hasPrefix("package:") {
                    let pkg = String(line.dropFirst("package:".count))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return pkg.isEmpty ? nil : pkg
                }
                return line
            }
            .sorted()
    }

    public func launchApp(target: String, packageName: String) async throws {
        let isValidPackage = !packageName.isEmpty && packageName.allSatisfy { char in
            char.isASCII && (char.isLetter || char.isNumber || char == "." || char == "_")
        }
        guard isValidPackage else {
            throw TailDroidError.invalidInput(
                field: "packageName",
                reason: "Package name must contain only alphanumeric characters, dots, or underscores."
            )
        }

        let result = try await runADB([
            "-s", target, "shell", "monkey",
            "-p", packageName,
            "-c", "android.intent.category.LAUNCHER",
            "1"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "shell monkey -p \(packageName)",
                result: result
            )
        }
    }

    public func reversePort(target: String, remotePort: Int, localPort: Int) async throws {
        let result = try await runADB([
            "-s", target, "reverse", "tcp:\(remotePort)", "tcp:\(localPort)"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "reverse tcp:\(remotePort) tcp:\(localPort)",
                result: result
            )
        }
    }

    public func removeReversePort(target: String, remotePort: Int) async throws {
        let result = try await runADB([
            "-s", target, "reverse", "--remove", "tcp:\(remotePort)"
        ])
        if !result.succeeded {
            throw mappedADBError(
                target: target,
                command: "reverse --remove tcp:\(remotePort)",
                result: result
            )
        }
    }

    public func startMicInjector(target: String, dexURL: URL, port: Int) async throws -> Int32 {
        guard FileManager.default.fileExists(atPath: dexURL.path) else {
            throw TailDroidError.invalidInput(
                field: "micHelperDEX",
                reason: "Missing mic helper DEX at \(dexURL.path)."
            )
        }
        let remoteDex = "/data/local/tmp/taildroid-mic.dex"
        try await pushFile(target: target, localURL: dexURL, remotePath: remoteDex)
        return try processRunner.spawn(
            executable: adbPath,
            arguments: [
                "-s", target,
                "shell",
                "CLASSPATH=\(remoteDex) app_process / com.taildroid.MicInjector \(port)"
            ]
        )
    }

    public func stopMicInjector(pid: Int32) {
        if pid > 0, processRunner.isProcessRunning(pid: pid) {
            processRunner.terminateProcess(pid: pid)
        }
    }

    public func placeCall(target: String, phoneNumber: String) async throws {
        let sanitized = Self.sanitizePhoneNumber(phoneNumber)
        guard !sanitized.isEmpty else {
            throw TailDroidError.invalidInput(
                field: "Phone Number",
                reason: "Enter a valid phone number (digits, +, *, #)."
            )
        }
        let encoded = sanitized.replacingOccurrences(of: "#", with: "%23")
        let result = try await runADB([
            "-s", target, "shell", "am", "start",
            "-a", "android.intent.action.CALL",
            "-d", "tel:\(encoded)"
        ])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "am start ACTION_CALL", result: result)
        }
    }

    public func endCall(target: String) async throws {
        let result = try await runADB([
            "-s", target, "shell", "input", "keyevent", "6"
        ])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "input keyevent 6 (ENDCALL)", result: result)
        }
    }

    public func answerCall(target: String) async throws {
        // Never send KEYCODE_CALL when the phone is idle — on Android that redials the last number
        // after a missed call. Verify the call is still ringing first, then prefer KEYCODE_HEADSETHOOK (79).
        let stateResult = try? await runADB([
            "-s", target, "shell", "dumpsys", "telephony.registry"
        ], timeout: 5)
        if let stdout = stateResult?.stdout,
           stdout.contains("mCallState="),
           Self.parseCallState(from: stdout) == .idle {
            throw TailDroidError.adbCommandFailed(
                command: "answerCall",
                stderr: "No incoming ringing call (call already missed or ended)."
            )
        }

        let hookResult = try await runADB([
            "-s", target, "shell", "input", "keyevent", "79"
        ])
        if !hookResult.succeeded {
            throw mappedADBError(target: target, command: "input keyevent 79 (HEADSETHOOK)", result: hookResult)
        }

        if let postStdout = (try? await runADB(["-s", target, "shell", "dumpsys", "telephony.registry"], timeout: 5))?.stdout,
           case .ringing = Self.parseCallState(from: postStdout) {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let recheck = (try? await runADB(["-s", target, "shell", "dumpsys", "telephony.registry"], timeout: 5))?.stdout ?? ""
            if case .ringing = Self.parseCallState(from: recheck) {
                _ = try? await runADB(["-s", target, "shell", "input", "keyevent", "5"])
            }
        }
    }

    public func sendDTMF(target: String, digit: String) async throws {
        let allowed = CharacterSet(charactersIn: "0123456789*#")
        let clean = String(digit.unicodeScalars.filter { allowed.contains($0) })
        guard clean.count == 1 else {
            throw TailDroidError.invalidInput(field: "DTMF", reason: "Expected a single DTMF digit (0-9, *, #).")
        }
        let result = try await runADB([
            "-s", target, "shell", "input", "text", clean
        ])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "input text \(clean)", result: result)
        }
    }

    public func fetchCallLog(target: String, limit: Int = 20) async throws -> [CallLogEntry] {
        let result = try await runADB([
            "-s", target, "shell", "content", "query",
            "--uri", "content://call_log/calls",
            "--projection", "_id:number:name:type:date",
            "--sort", "'date DESC'"
        ])
        guard result.succeeded else { return [] }
        return Self.parseCallLog(from: result.stdout, limit: limit)
    }

    public func fetchContacts(target: String, limit: Int = 50) async throws -> [AndroidContact] {
        let result = try await runADB([
            "-s", target, "shell", "content", "query",
            "--uri", "content://com.android.contacts/data/phones",
            "--projection", "_id:display_name:data1"
        ])
        guard result.succeeded else { return [] }
        return Self.parseContacts(from: result.stdout, limit: limit)
    }

    public func fetchCallState(target: String) async throws -> IncomingCallState {
        let result = try await runADB([
            "-s", target, "shell", "dumpsys", "telephony.registry"
        ])
        guard result.succeeded else { return .idle }
        return Self.parseCallState(from: result.stdout)
    }

    public func uninstallPackage(target: String, packageName: String) async throws {
        let trimmed = packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_") }) else {
            throw TailDroidError.invalidInput(field: "Package Name", reason: "Invalid Android package name.")
        }
        let result = try await runADB(["-s", target, "uninstall", trimmed])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "uninstall \(trimmed)", result: result)
        }
    }

    public func forceStopPackage(target: String, packageName: String) async throws {
        let trimmed = packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "_") }) else {
            throw TailDroidError.invalidInput(field: "Package Name", reason: "Invalid Android package name.")
        }
        let result = try await runADB(["-s", target, "shell", "am", "force-stop", trimmed])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "am force-stop \(trimmed)", result: result)
        }
    }

    public func fetchLogcat(target: String, lines: Int = 80) async throws -> String {
        let bounded = max(10, min(lines, 500))
        let result = try await runADB(["-s", target, "logcat", "-d", "-t", "\(bounded)"])
        if !result.succeeded {
            throw mappedADBError(target: target, command: "logcat -d -t \(bounded)", result: result)
        }
        return result.stdout
    }

    public static func parseCallLog(from output: String, limit: Int = 20) -> [CallLogEntry] {
        var entries: [CallLogEntry] = []
        var seen: Set<String> = []
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = parseContentRow(String(line))
            guard let number = fields["number"], !number.isEmpty, number != "NULL" else { continue }
            let id = fields["_id"] ?? UUID().uuidString
            let rawName = fields["name"]
            let name = (rawName == nil || rawName == "NULL" || rawName?.isEmpty == true) ? nil : rawName
            let callType = fields["type"].flatMap(Int.init) ?? 1
            let dateMs = fields["date"].flatMap(Int64.init)
            let normalized = CallRecommendationEngine.normalizePhone(number)
            let keyNumber = normalized.isEmpty ? number : normalized
            let dedupKey = "\(keyNumber)|\(callType)|\(dateMs.map { $0 / 5000 } ?? -1)"
            guard seen.insert(dedupKey).inserted else { continue }
            entries.append(CallLogEntry(id: id, number: number, name: name, callType: callType, dateMs: dateMs))
            if entries.count >= limit { break }
        }
        return entries
    }

    public static func parseContacts(from output: String, limit: Int = 50) -> [AndroidContact] {
        var contacts: [AndroidContact] = []
        var seen: Set<String> = []
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = parseContentRow(String(line))
            guard let name = fields["display_name"], !name.isEmpty, name != "NULL",
                  let number = fields["data1"], !number.isEmpty, number != "NULL"
            else { continue }
            let dedupKey = "\(name)|\(number)"
            guard seen.insert(dedupKey).inserted else { continue }
            let id = fields["_id"] ?? dedupKey
            contacts.append(AndroidContact(id: id, name: name, number: number))
            if contacts.count >= limit { break }
        }
        return contacts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public static func parseCallState(from output: String) -> IncomingCallState {
        var bestState = 0
        var ringingNumber: String?
        var fallbackNumber: String?
        var slotIsRinging = false
        var slotNumber: String?

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Phone Id=") {
                slotIsRinging = false
                slotNumber = nil
            } else if line.hasPrefix("mCallState="),
                      let value = Int(line.replacingOccurrences(of: "mCallState=", with: "")) {
                if value == 1 {
                    bestState = 1
                    slotIsRinging = true
                    if let slotNumber, ringingNumber == nil {
                        ringingNumber = slotNumber
                    }
                } else if value == 2, bestState == 0 {
                    bestState = 2
                }
            } else if line.hasPrefix("mRingingCallState="),
                      let value = Int(line.replacingOccurrences(of: "mRingingCallState=", with: "")),
                      value > 0 {
                bestState = 1
                slotIsRinging = true
                if let slotNumber, ringingNumber == nil {
                    ringingNumber = slotNumber
                }
            } else if line.hasPrefix("mForegroundCallState="),
                      let value = Int(line.replacingOccurrences(of: "mForegroundCallState=", with: "")),
                      value > 0,
                      bestState == 0 {
                bestState = 2
            } else if line.hasPrefix("mCallIncomingNumber=") {
                let num = line.replacingOccurrences(of: "mCallIncomingNumber=", with: "").trimmingCharacters(in: .whitespaces)
                if !num.isEmpty {
                    slotNumber = num
                    if fallbackNumber == nil {
                        fallbackNumber = num
                    }
                    if slotIsRinging, ringingNumber == nil {
                        ringingNumber = num
                    }
                }
            }
        }

        let incomingNumber = ringingNumber ?? fallbackNumber
        switch bestState {
        case 1: return .ringing(number: incomingNumber)
        case 2: return .offhook
        default: return .idle
        }
    }

    private static func parseContentRow(_ row: String) -> [String: String] {
        var result: [String: String] = [:]
        let body = row.replacingOccurrences(of: #"^Row:\s+\d+\s+"#, with: "", options: .regularExpression)
        for token in body.components(separatedBy: ", ") {
            let parts = token.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                result[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return result
    }

    public static func sanitizePhoneNumber(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "+0123456789*#")
        return String(raw.unicodeScalars.filter { allowed.contains($0) })
    }

    // MARK: - Helpers

    func runADB(
        _ arguments: [String],
        timeout: TimeInterval? = nil
    ) async throws -> ProcessResult {
        try await processRunner.run(
            executable: adbPath,
            arguments: arguments,
            timeout: timeout ?? defaultTimeout
        )
    }

    func nonEmptyDetail(_ result: ProcessResult) -> String {
        let err = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !err.isEmpty { return err }
        let out = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !out.isEmpty { return out }
        return "exit code \(result.exitCode)"
    }

    private func validatedPackageName(_ packageName: String) throws -> String {
        let trimmed = packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isValid = !trimmed.isEmpty && trimmed.allSatisfy { char in
            char.isASCII && (char.isLetter || char.isNumber || char == "." || char == "_")
        }
        guard isValid else {
            throw TailDroidError.invalidInput(
                field: "packageName",
                reason: "Package name must contain only alphanumeric characters, dots, or underscores."
            )
        }
        return trimmed
    }

    func mappedADBError(
        target: String,
        command: String,
        result: ProcessResult
    ) -> TailDroidError {
        let combined = "\(result.stdout) \(result.stderr)".lowercased()
        if combined.contains("unauthorized") {
            return .adbUnauthorized(serial: target)
        }
        if combined.contains("offline") {
            return .adbDeviceOffline(serial: target)
        }
        if combined.contains("not found") || combined.contains("no devices") {
            return .adbDeviceNotFound(target: target)
        }
        return .adbCommandFailed(command: command, stderr: nonEmptyDetail(result))
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Extracts quoted UTF-16 characters from Android `service call` Parcel dumps.
    /// Rejects non-zero Binder exception Parcels (e.g. `TransactionTooLarge` / `ensureWithinMemoryLimit`).
    static func parseServiceCallParcelString(_ output: String) -> String? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Check Binder Parcel status word: `00000000` means EX_NONE (success).
        // Handle both `Result: Parcel(00000000 ...)` and multi-line `Result: Parcel(\n0x00000000: fffffffd ...)`.
        if let parcelRange = trimmed.range(of: "Result: Parcel(") {
            let afterPrefix = trimmed[parcelRange.upperBound...]
            let tokens = afterPrefix.split(whereSeparator: \.isWhitespace).map(String.init)
            if let first = tokens.first {
                let statusWord: String
                if first.hasSuffix(":"), tokens.count > 1 {
                    statusWord = String(tokens[1].prefix(while: { $0.isHexDigit }))
                } else {
                    statusWord = String(first.prefix(while: { $0.isHexDigit }))
                }
                if !statusWord.isEmpty && statusWord != "00000000" {
                    return nil
                }
            }
        }

        var collected = ""
        let lines = trimmed.components(separatedBy: .newlines)
        for line in lines {
            guard let firstQuote = line.firstIndex(of: "'"),
                  let lastQuote = line.lastIndex(of: "'"),
                  firstQuote < lastQuote else {
                continue
            }
            let chunk = line[line.index(after: firstQuote)..<lastQuote]
            collected.append(contentsOf: chunk)
        }
        let cleaned = collected
            .replacingOccurrences(of: ".", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedLower = cleaned.lowercased()
        if cleaned.isEmpty
            || cleanedLower.contains("ensurewithinmemorylimit")
            || cleanedLower.contains("above allowed limit")
            || cleanedLower.contains("allocation of size")
            || cleanedLower.contains("parceljava:")
            || cleanedLower.contains("clipdatajava:")
            || cleanedLower.contains("clipboardservicejava:")
            || cleanedLower.contains("securityexception")
            || cleanedLower.contains("transactiontoolarge") {
            return nil
        }
        return cleaned
    }

    private static func extractTokenValue(prefix: String, in line: String) -> String? {
        for token in line.split(whereSeparator: \.isWhitespace) {
            let tokenStr = String(token)
            if tokenStr.hasPrefix(prefix) {
                let value = String(tokenStr.dropFirst(prefix.count))
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }

    private static let notificationExtraTypePrefixes: Set<String> = [
        "String",
        "SpannableString",
        "SpannableStringBuilder",
        "SpannedString",
        "StringBuilder",
        "CharSequence"
    ]

    private static func unwrapNotificationExtraValue(_ rawValue: String) -> String {
        let raw = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw == "null" {
            return ""
        }
        if let openParen = raw.firstIndex(of: "("),
           let closeParen = raw.lastIndex(of: ")"),
           openParen < closeParen {
            let typePrefix = raw[..<openParen].trimmingCharacters(in: .whitespacesAndNewlines)
            if notificationExtraTypePrefixes.contains(typePrefix) {
                return String(raw[raw.index(after: openParen)..<closeParen])
            }
        }
        return raw
    }

    private static func extractNotificationExtraValue(from line: String, key: String) -> String {
        let raw = String(line.dropFirst(key.count))
        return unwrapNotificationExtraValue(raw)
    }

    private static func extractNotificationTextLines(from line: String, key: String) -> [String] {
        var raw = String(line.dropFirst(key.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty || raw == "null" {
            return []
        }
        if let openBracket = raw.firstIndex(of: "["),
           let closeBracket = raw.lastIndex(of: "]"),
           openBracket < closeBracket {
            raw = String(raw[raw.index(after: openBracket)..<closeBracket])
        }
        return raw
            .components(separatedBy: ",")
            .map { unwrapNotificationExtraValue($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

private extension String {
    func valueAfterPrefix(_ prefix: String) -> String? {
        guard hasPrefix(prefix) else { return nil }
        let value = String(dropFirst(prefix.count))
        return value.isEmpty ? nil : value
    }
}
