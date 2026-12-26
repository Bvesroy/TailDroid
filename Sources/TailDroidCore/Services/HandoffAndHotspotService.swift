import AppKit
import CryptoKit
import Foundation
import Network

// MARK: - HandoffService

/// Coordinates bidirectional URL handoff between macOS and paired Android devices.
@MainActor
public final class HandoffService: ObservableObject {
    @Published public private(set) var history: [HandoffPayload] = []
    @Published public var preferences: HandoffPreferences {
        didSet {
            persistPreferences()
        }
    }
    @Published public private(set) var isListenerRunning: Bool = false

    private let userDefaults: UserDefaults
    private let preferencesDefaultsKey: String
    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.taildroid.handoff.listener", qos: .userInitiated)

    /// Maximum allowed clock skew / replay window (5 minutes) for HMAC-authenticated requests.
    private nonisolated static let replayWindowSeconds: TimeInterval = 300
    private static let maxHistoryCount: Int = 50

    public init(
        userDefaults: UserDefaults = .standard,
        preferencesDefaultsKey: String = "com.taildroid.handoff.preferences"
    ) {
        self.userDefaults = userDefaults
        self.preferencesDefaultsKey = preferencesDefaultsKey
        if let data = userDefaults.data(forKey: preferencesDefaultsKey),
           let decoded = try? JSONDecoder().decode(HandoffPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = HandoffPreferences()
        }
    }

    /// Validates that `raw` is a well-formed `http` or `https` URL with a non-empty host.
    public nonisolated static func validateURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.isEmpty,
              let url = components.url else {
            return nil
        }
        return url
    }

    /// Verifies an HMAC-SHA256 signature over `"\(timestamp)." + body` using constant-time comparison
    /// and enforces a 5-minute replay window on `timestamp` (Unix seconds or milliseconds).
    public nonisolated static func authenticatePayload(
        body: Data,
        timestamp: String,
        signatureHex: String,
        sharedSecret: String
    ) -> Bool {
        let trimmedSecret = sharedSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTimestamp = timestamp.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSig = signatureHex.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmedSecret.isEmpty, !trimmedTimestamp.isEmpty, !trimmedSig.isEmpty else {
            return false
        }
        guard let rawTS = Double(trimmedTimestamp), rawTS.isFinite else {
            return false
        }

        let timestampSeconds = rawTS > 1_000_000_000_000 ? rawTS / 1000.0 : rawTS
        let age = abs(Date().timeIntervalSince1970 - timestampSeconds)
        guard age <= replayWindowSeconds else {
            return false
        }

        guard let providedBytes = decodeHex(trimmedSig), providedBytes.count == 32 else {
            return false
        }

        var signedData = Data(trimmedTimestamp.utf8)
        signedData.append(0x2E) // '.'
        signedData.append(body)

        let key = SymmetricKey(data: Data(trimmedSecret.utf8))
        let computed = HMAC<SHA256>.authenticationCode(for: signedData, using: key)
        let expectedBytes = Data(computed)

        return constantTimeEqual(expectedBytes, providedBytes)
    }

    /// Queries the frontmost browser (Google Chrome or Safari) for its active tab URL and title.
    /// Returns `nil` cleanly if neither browser is frontmost or Automation permission is denied.
    public static func extractActiveBrowserTab() -> (url: URL, title: String?, appName: String)? {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let bundleID = frontApp.bundleIdentifier else {
            return nil
        }

        let appName: String
        let scriptSource: String

        switch bundleID {
        case "com.google.Chrome":
            appName = "Google Chrome"
            scriptSource = """
            tell application "Google Chrome"
                if (count of windows) > 0 then
                    set t to active tab of front window
                    return (URL of t) & "\n" & (title of t)
                end if
            end tell
            """
        case "com.apple.Safari":
            appName = "Safari"
            scriptSource = """
            tell application "Safari"
                if (count of documents) > 0 then
                    set t to current tab of front window
                    return (URL of t) & "\n" & (name of t)
                end if
            end tell
            """
        default:
            return nil
        }

        guard let script = NSAppleScript(source: scriptSource) else {
            return nil
        }

        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if errorInfo != nil {
            return nil
        }

        guard let rawResult = descriptor.stringValue, !rawResult.isEmpty else {
            return nil
        }

        let lines = rawResult.components(separatedBy: "\n")
        guard let rawURL = lines.first, let validURL = validateURL(rawURL) else {
            return nil
        }

        let rawTitle = lines.dropFirst().joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = rawTitle.isEmpty ? nil : rawTitle

        return (url: validURL, title: title, appName: appName)
    }

    /// Sends a validated `http`/`https` URL to the paired Android device via ADB and records it in history.
    public func sendToAndroid(
        url: URL,
        title: String?,
        deviceID: UUID,
        target: String,
        adb: ADBClient
    ) async throws {
        guard let validURL = Self.validateURL(url.absoluteString) else {
            throw TailDroidError.invalidInput(field: "url", reason: "Only valid http/https URLs can be handed off.")
        }

        try await adb.openURL(target: target, url: validURL)

        let payload = HandoffPayload(
            urlString: validURL.absoluteString,
            title: title,
            direction: .macToAndroid,
            sourceApp: "TailDroid",
            deviceID: deviceID,
            timestamp: Date()
        )
        appendHistory(payload)
    }

    /// Starts an authenticated `NWListener` on the specified port to receive `Intent.ACTION_SEND`
    /// JSON payloads from `android-companion` over local/Tailscale interfaces.
    public func startAuthenticatedListener(
        port: UInt16 = 28766,
        sharedSecretProvider: @escaping @Sendable () -> String?,
        onReceive: @escaping @MainActor (HandoffPayload) -> Void
    ) {
        stopListener()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true

        do {
            let newListener = try NWListener(using: parameters, on: nwPort)
            self.listener = newListener

            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isListenerRunning = true
                    case .failed, .cancelled:
                        self.isListenerRunning = false
                    default:
                        break
                    }
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.handleIncomingConnection(
                    connection,
                    sharedSecretProvider: sharedSecretProvider,
                    onReceive: onReceive
                )
            }

            newListener.start(queue: listenerQueue)
        } catch {
            self.isListenerRunning = false
        }
    }

    /// Stops the active handoff listener if running.
    public func stopListener() {
        listener?.cancel()
        listener = nil
        isListenerRunning = false
    }

    /// Records an incoming handoff payload into `history`.
    public func recordIncoming(_ payload: HandoffPayload) {
        appendHistory(payload)
    }

    // MARK: - Private Helpers

    private func appendHistory(_ payload: HandoffPayload) {
        history.insert(payload, at: 0)
        if history.count > Self.maxHistoryCount {
            history = Array(history.prefix(Self.maxHistoryCount))
        }
    }

    private func persistPreferences() {
        if let data = try? JSONEncoder().encode(preferences) {
            userDefaults.set(data, forKey: preferencesDefaultsKey)
        }
    }

    private nonisolated func handleIncomingConnection(
        _ connection: NWConnection,
        sharedSecretProvider: @escaping @Sendable () -> String?,
        onReceive: @escaping @MainActor (HandoffPayload) -> Void
    ) {
        guard Self.isAllowedRemoteEndpoint(connection.endpoint) else {
            connection.cancel()
            return
        }

        connection.start(queue: listenerQueue)
        Self.receiveFullRequest(on: connection, buffer: Data()) { [weak self] requestData in
            guard let self, let requestData else {
                connection.cancel()
                return
            }

            guard let parsed = Self.parseHTTPRequest(requestData) else {
                Self.sendHTTPResponse(connection, status: "400 Bad Request", body: "Invalid request")
                return
            }

            guard let secret = sharedSecretProvider(), !secret.isEmpty else {
                Self.sendHTTPResponse(connection, status: "401 Unauthorized", body: "Missing shared secret")
                return
            }

            let timestamp = parsed.headers["x-taildroid-timestamp"] ?? ""
            let signature = parsed.headers["x-taildroid-signature"] ?? ""
            guard Self.authenticatePayload(
                body: parsed.body,
                timestamp: timestamp,
                signatureHex: signature,
                sharedSecret: secret
            ) else {
                Self.sendHTTPResponse(connection, status: "401 Unauthorized", body: "Invalid HMAC signature")
                return
            }

            guard let payload = Self.decodeCompanionPayload(from: parsed.body) else {
                Self.sendHTTPResponse(connection, status: "400 Bad Request", body: "Invalid handoff payload")
                return
            }

            Self.sendHTTPResponse(connection, status: "200 OK", body: "OK")
            Task { @MainActor [weak self] in
                self?.recordIncoming(payload)
                onReceive(payload)
            }
        }
    }

    private nonisolated static func receiveFullRequest(
        on connection: NWConnection,
        buffer: Data,
        completion: @escaping @Sendable (Data?) -> Void
    ) {
        let maxRequestBytes = 65_536
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, isComplete, error in
            if error != nil {
                completion(nil)
                return
            }

            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }

            if accumulated.count > maxRequestBytes {
                completion(nil)
                return
            }

            if let headerRange = accumulated.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = accumulated[..<headerRange.lowerBound]
                let bodyStart = headerRange.upperBound
                let contentLength = extractContentLength(from: headerData)
                let currentBodyLength = accumulated.count - bodyStart
                if currentBodyLength >= contentLength {
                    let end = bodyStart + contentLength
                    completion(Data(accumulated[..<end]))
                    return
                }
            } else if isComplete {
                completion(accumulated.isEmpty ? nil : accumulated)
                return
            }

            if isComplete {
                completion(accumulated.isEmpty ? nil : accumulated)
                return
            }

            receiveFullRequest(on: connection, buffer: accumulated, completion: completion)
        }
    }

    private nonisolated static func extractContentLength(from headerData: Data) -> Int {
        guard let headerString = String(data: headerData, encoding: .utf8) else { return 0 }
        for line in headerString.components(separatedBy: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2,
               parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length",
               let length = Int(parts[1].trimmingCharacters(in: .whitespaces)),
               length >= 0 {
                return length
            }
        }
        return 0
    }

    private nonisolated static func parseHTTPRequest(
        _ data: Data
    ) -> (headers: [String: String], body: Data)? {
        guard let separatorRange = data.range(of: Data("\r\n\r\n".utf8)) else {
            return nil
        }
        let headerData = data[..<separatorRange.lowerBound]
        guard let headerText = String(data: headerData, encoding: .utf8) else {
            return nil
        }
        let lines = headerText.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 {
                let key = parts[0].trimmingCharacters(in: .whitespaces).lowercased()
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                headers[key] = value
            }
        }
        let body = Data(data[separatorRange.upperBound...])
        return (headers: headers, body: body)
    }

    private nonisolated static func decodeCompanionPayload(from body: Data) -> HandoffPayload? {
        struct CompanionSendPayload: Decodable {
            let url: String?
            let urlString: String?
            let text: String?
            let extraText: String?
            let title: String?
            let subject: String?
            let extraSubject: String?
            let deviceID: UUID?
            let deviceId: UUID?
            let sourceApp: String?
            let packageName: String?
        }

        guard let decoded = try? JSONDecoder().decode(CompanionSendPayload.self, from: body) else {
            return nil
        }

        let rawCandidate = decoded.url ?? decoded.urlString ?? decoded.text ?? decoded.extraText ?? ""
        guard let validURL = validateURL(rawCandidate) else {
            return nil
        }

        let title = (decoded.title ?? decoded.subject ?? decoded.extraSubject)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = (title?.isEmpty == false) ? title : nil

        return HandoffPayload(
            urlString: validURL.absoluteString,
            title: cleanTitle,
            direction: .androidToMac,
            sourceApp: decoded.sourceApp ?? decoded.packageName ?? "android-companion",
            deviceID: decoded.deviceID ?? decoded.deviceId,
            timestamp: Date()
        )
    }

    private nonisolated static func sendHTTPResponse(
        _ connection: NWConnection,
        status: String,
        body: String
    ) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private nonisolated static func isAllowedRemoteEndpoint(_ endpoint: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = endpoint else {
            return false
        }
        let rawHost: String
        switch host {
        case let .ipv4(addr):
            rawHost = "\(addr)"
        case let .ipv6(addr):
            rawHost = "\(addr)"
        case let .name(name, _):
            rawHost = name
        @unknown default:
            return false
        }
        let cleanHost = rawHost.split(separator: "%").first.map(String.init) ?? rawHost
        return NetworkSecurityValidator.isLoopback(cleanHost)
            || NetworkSecurityValidator.isTailscaleIPv4(cleanHost)
            || NetworkSecurityValidator.isTailscaleIPv6(cleanHost)
            || NetworkSecurityValidator.isPrivateLANIPv4(cleanHost)
    }

    private nonisolated static func decodeHex(_ hex: String) -> Data? {
        guard hex.count % 2 == 0 else { return nil }
        var bytes = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let nextIndex = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<nextIndex], radix: 16) else {
                return nil
            }
            bytes.append(byte)
            index = nextIndex
        }
        return bytes
    }

    private nonisolated static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }
}

// MARK: - HotspotController

/// Manages Android Wi-Fi hotspot state queries and honest fallback to Tethering settings.
@MainActor
public final class HotspotController: ObservableObject {
    @Published public private(set) var stateByDevice: [UUID: HotspotState] = [:]
    @Published public private(set) var isBusy: Bool = false

    public init() {}

    /// Refreshes the observed hotspot state for `deviceID`.
    public func refreshState(deviceID: UUID, target: String, adb: ADBClient) async {
        isBusy = true
        defer { isBusy = false }

        do {
            let state = try await adb.probeHotspotState(target: target)
            stateByDevice[deviceID] = state
        } catch {
            stateByDevice[deviceID] = HotspotState(
                status: .unknown,
                capabilitySupported: false,
                ssid: nil,
                detailMessage: "Failed to query hotspot state: \(error.localizedDescription)",
                lastCheckedAt: Date()
            )
        }
    }

    /// Attempts to toggle the Android device's hotspot, verifies the resulting state, and if
    /// `.unsupported` or `.permissionRequired`, opens Tethering settings on the phone and
    /// reports honestly that manual activation on the phone is required.
    public func toggleHotspot(
        deviceID: UUID,
        target: String,
        enable: Bool,
        adb: ADBClient
    ) async -> HotspotState {
        isBusy = true
        defer { isBusy = false }

        let attemptState: HotspotState
        do {
            attemptState = try await adb.setHotspotEnabled(target: target, enabled: enable)
        } catch {
            let errorState = HotspotState(
                status: .unknown,
                capabilitySupported: false,
                ssid: nil,
                detailMessage: "Hotspot toggle failed: \(error.localizedDescription)",
                lastCheckedAt: Date()
            )
            stateByDevice[deviceID] = errorState
            return errorState
        }

        var finalState: HotspotState
        if attemptState.status == .unsupported || attemptState.status == .permissionRequired {
            finalState = attemptState
        } else if let verified = try? await adb.probeHotspotState(target: target),
                  verified.status != .unknown {
            finalState = verified
        } else {
            finalState = attemptState
        }

        if finalState.status == .unsupported || finalState.status == .permissionRequired {
            try? await adb.openTetheringSettings(target: target)
            finalState = HotspotState(
                status: finalState.status,
                capabilitySupported: false,
                ssid: finalState.ssid,
                detailMessage: "Android restricts programmatic hotspot toggling (\(finalState.status.rawValue)). Tethering settings have been opened on the phone; manual activation on the phone is required.",
                lastCheckedAt: Date()
            )
        }

        stateByDevice[deviceID] = finalState
        return finalState
    }
}
