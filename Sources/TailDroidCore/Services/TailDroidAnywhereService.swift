import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation

// MARK: - Anywhere Models

/// Provisioning mode for bootstrapping the Android companion for TailDroid Anywhere.
public enum AnywhereProvisioningMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case usbBootstrap
    case wirelessQR

    public var id: String { rawValue }
}

/// Current transport state of a TailDroid Anywhere session.
public enum AnywhereTransportState: Sendable, Equatable {
    case idle
    case connectingSignalling
    case iceNegotiating
    case connectedP2P
    case connectedTURNRelay
    case reconnecting
    case error(String)
}

/// Persistent configuration for TailDroid Anywhere signalling and TURN relay.
public struct AnywhereServerConfig: Codable, Sendable, Equatable {
    public static let userDefaultsKey = "TailDroid.AnywhereConfig"

    public var enabled: Bool
    public var signallingURL: String
    public var turnServerURL: String
    public var turnUsername: String
    public var turnCredential: String
    public var autoProvisionCompanion: Bool

    public init(
        enabled: Bool = false,
        signallingURL: String = "",
        turnServerURL: String = "",
        turnUsername: String = "",
        turnCredential: String = "",
        autoProvisionCompanion: Bool = true
    ) {
        self.enabled = enabled
        self.signallingURL = signallingURL
        self.turnServerURL = turnServerURL
        self.turnUsername = turnUsername
        self.turnCredential = turnCredential
        self.autoProvisionCompanion = autoProvisionCompanion
    }

    public static func load(from userDefaults: UserDefaults = .standard) -> AnywhereServerConfig {
        guard let data = userDefaults.data(forKey: userDefaultsKey),
              let decoded = try? JSONDecoder().decode(AnywhereServerConfig.self, from: data) else {
            return AnywhereServerConfig()
        }
        return decoded
    }

    public func save(to userDefaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            userDefaults.set(data, forKey: Self.userDefaultsKey)
        }
    }
}

/// Ephemeral pairing token encoded into a `taildroid://pair?...` URI or QR code.
public struct AnywherePairingToken: Codable, Sendable, Equatable {
    public let deviceID: UUID
    public let pairingCode: String
    public let hmacSecret: String
    public let signallingURL: String
    public let hotspotSSID: String?
    public let expiresAt: Date

    public init(
        deviceID: UUID,
        pairingCode: String,
        hmacSecret: String,
        signallingURL: String,
        hotspotSSID: String? = nil,
        expiresAt: Date
    ) {
        self.deviceID = deviceID
        self.pairingCode = pairingCode
        self.hmacSecret = hmacSecret
        self.signallingURL = signallingURL
        self.hotspotSSID = hotspotSSID
        self.expiresAt = expiresAt
    }

    public var isExpired: Bool {
        isExpired(at: Date())
    }

    public func isExpired(at referenceDate: Date) -> Bool {
        referenceDate >= expiresAt
    }

    public func toPairingURI() -> String {
        var components = URLComponents()
        components.scheme = "taildroid"
        components.host = "pair"

        var items: [URLQueryItem] = [
            URLQueryItem(name: "deviceId", value: deviceID.uuidString),
            URLQueryItem(name: "code", value: pairingCode),
            URLQueryItem(name: "secret", value: hmacSecret),
            URLQueryItem(name: "sig", value: signallingURL),
            URLQueryItem(name: "exp", value: String(expiresAt.timeIntervalSince1970))
        ]
        if let hotspotSSID, !hotspotSSID.isEmpty {
            items.append(URLQueryItem(name: "ssid", value: hotspotSSID))
        }
        components.queryItems = items
        return components.string ?? "taildroid://pair"
    }

    public static func fromPairingURI(_ uri: String) -> AnywherePairingToken? {
        guard let components = URLComponents(string: uri),
              components.scheme?.lowercased() == "taildroid",
              components.host?.lowercased() == "pair",
              let queryItems = components.queryItems else {
            return nil
        }

        var values: [String: String] = [:]
        for item in queryItems {
            if let value = item.value {
                values[item.name] = value
            }
        }

        guard let deviceIDString = values["deviceId"],
              let deviceID = UUID(uuidString: deviceIDString),
              let pairingCode = values["code"], !pairingCode.isEmpty,
              let hmacSecret = values["secret"], !hmacSecret.isEmpty,
              let signallingURL = values["sig"],
              let expString = values["exp"],
              let expTimestamp = TimeInterval(expString) else {
            return nil
        }

        let hotspotSSID = values["ssid"].flatMap { $0.isEmpty ? nil : $0 }
        return AnywherePairingToken(
            deviceID: deviceID,
            pairingCode: pairingCode,
            hmacSecret: hmacSecret,
            signallingURL: signallingURL,
            hotspotSSID: hotspotSSID,
            expiresAt: Date(timeIntervalSince1970: expTimestamp)
        )
    }
}

// MARK: - TailDroidAnywhereService

/// Manages TailDroid Anywhere provisioning, QR pairing tokens, USB companion bootstrap,
/// and HMAC-SHA256 authenticated WebSocket signalling.
@MainActor
public final class TailDroidAnywhereService: ObservableObject {
    @Published public var config: AnywhereServerConfig {
        didSet {
            config.save(to: userDefaults)
        }
    }

    @Published public private(set) var transportState: AnywhereTransportState = .idle
    @Published public private(set) var activePairingToken: AnywherePairingToken?
    @Published public private(set) var lastLog: [String] = []

    private let userDefaults: UserDefaults
    private let urlSession: URLSession
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?

    private static let maxLogEntries = 100
    public static let companionPackage = "com.taildroid.companion"
    private static let companionComponent = "com.taildroid.companion/.MainActivity"

    /// Returns candidate filesystem locations where the companion APK may be found.
    public static func defaultCompanionAPKSearchPaths() -> [URL] {
        var paths: [URL] = []
        if let bundleAPK = Bundle.main.resourceURL?.appendingPathComponent("taildroid-companion.apk") {
            paths.append(bundleAPK)
        }
        let appSupportAPK = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TailDroid/taildroid-companion.apk")
        paths.append(appSupportAPK)
        let devAPK = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("android-companion/app/build/outputs/apk/debug/app-debug.apk")
        paths.append(devAPK)
        return paths
    }

    public init(
        userDefaults: UserDefaults = .standard,
        urlSession: URLSession = .shared
    ) {
        self.userDefaults = userDefaults
        self.urlSession = urlSession
        self.config = AnywhereServerConfig.load(from: userDefaults)
    }

    /// Generates a QR code `CGImage` for the given string using CoreImage.
    public nonisolated static func generateQRCodeCGImage(
        from string: String,
        scale: CGFloat = 6
    ) -> CGImage? {
        guard !string.isEmpty, scale > 0 else { return nil }

        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"

        guard let outputImage = filter.outputImage else { return nil }
        let scaledImage = outputImage.transformed(
            by: CGAffineTransform(scaleX: scale, y: scale)
        )
        let context = CIContext()
        return context.createCGImage(scaledImage, from: scaledImage.extent)
    }

    /// Generates and stores a new short-lived pairing token with a random 6-digit code and 256-bit HMAC secret.
    @discardableResult
    public func generateNewPairingToken(
        deviceID: UUID = UUID(),
        hotspotSSID: String? = nil
    ) -> AnywherePairingToken {
        let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
        let key = SymmetricKey(size: .bits256)
        let secret = key.withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }

        let token = AnywherePairingToken(
            deviceID: deviceID,
            pairingCode: code,
            hmacSecret: secret,
            signallingURL: config.signallingURL,
            hotspotSSID: hotspotSSID,
            expiresAt: Date().addingTimeInterval(600)
        )
        activePairingToken = token
        appendLog("Generated pairing token for device \(deviceID.uuidString) (expires in 10m).")
        return token
    }

    /// Installs the companion APK (if present) and launches `com.taildroid.companion/.MainActivity`
    /// with the pairing URI intent over USB ADB.
    public func provisionCompanionViaUSB(
        target: String,
        adb: ADBClient,
        apkURL: URL?,
        token: AnywherePairingToken
    ) async throws {
        guard let apkURL else {
            throw TailDroidError.invalidInput(
                field: "apkURL",
                reason: "Companion APK has not been built or selected. Select a valid .apk file first."
            )
        }
        guard FileManager.default.fileExists(atPath: apkURL.path) else {
            throw TailDroidError.invalidInput(
                field: "apkURL",
                reason: "Companion APK does not exist at \(apkURL.path)."
            )
        }

        appendLog("Installing companion APK on \(target)...")
        try await adb.installAPK(target: target, apkURL: apkURL)

        let pairingURI = token.toPairingURI()
        appendLog("Launching \(Self.companionComponent) with pairing intent on \(target)...")
        let launchResult = try await adb.runADB(
            [
                "-s", target,
                "shell", "am", "start",
                "-n", Self.companionComponent,
                "-a", "android.intent.action.VIEW",
                "-d", pairingURI
            ],
            timeout: 15
        )
        if !launchResult.succeeded {
            throw adb.mappedADBError(
                target: target,
                command: "shell am start -n \(Self.companionComponent)",
                result: launchResult
            )
        }
        try? await adb.grantAllCompanionPermissions(
            target: target,
            packageName: Self.companionPackage
        )
        appendLog("USB companion provisioning completed for \(target).")
    }

    /// Connects to the configured WebSocket signalling server using HMAC-SHA256 authentication.
    public func connectSignalling(deviceID: UUID, secret: String) {
        disconnectSignalling()

        guard let url = Self.validatedSignallingURL(config.signallingURL) else {
            let message = "Invalid signalling URL: '\(config.signallingURL)'."
            transportState = .error(message)
            appendLog(message)
            return
        }

        let timestamp = String(Int64(Date().timeIntervalSince1970))
        let signature = Self.computeHMACSignature(
            deviceID: deviceID,
            timestamp: timestamp,
            secret: secret
        )

        var request = URLRequest(url: url)
        request.setValue(deviceID.uuidString, forHTTPHeaderField: "X-TailDroid-Device-ID")
        request.setValue(timestamp, forHTTPHeaderField: "X-TailDroid-Timestamp")
        request.setValue(signature, forHTTPHeaderField: "X-TailDroid-Signature")

        transportState = .connectingSignalling
        appendLog("Connecting to signalling server at \(url.absoluteString)...")

        let task = urlSession.webSocketTask(with: request)
        webSocketTask = task
        task.resume()

        let authPayload: [String: String] = [
            "type": "auth",
            "deviceId": deviceID.uuidString,
            "timestamp": timestamp,
            "signature": signature
        ]
        if let authData = try? JSONSerialization.data(withJSONObject: authPayload),
           let authText = String(data: authData, encoding: .utf8) {
            task.send(.string(authText)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor [weak self] in
                    self?.handleSignallingError(error)
                }
            }
        }

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(for: task)
        }
    }

    /// Disconnects any active WebSocket signalling session and resets transport state to `.idle`.
    public func disconnectSignalling() {
        receiveTask?.cancel()
        receiveTask = nil

        if let task = webSocketTask {
            task.cancel(with: .normalClosure, reason: nil)
            webSocketTask = nil
            appendLog("Disconnected from signalling server.")
        }
        transportState = .idle
    }

    // MARK: - Helpers

    nonisolated static func computeHMACSignature(
        deviceID: UUID,
        timestamp: String,
        secret: String
    ) -> String {
        let message = "\(deviceID.uuidString):\(timestamp)"
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func validatedSignallingURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "ws" || scheme == "wss",
              let host = components.host,
              !host.isEmpty else {
            return nil
        }
        return components.url
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                handleIncomingMessage(message)
            } catch {
                if !Task.isCancelled {
                    handleSignallingError(error)
                }
                break
            }
        }
    }

    private func handleIncomingMessage(_ message: URLSessionWebSocketTask.Message) {
        let text: String?
        switch message {
        case let .string(str):
            text = str
        case let .data(data):
            text = String(data: data, encoding: .utf8)
        @unknown default:
            text = nil
        }

        guard let text,
              let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            return
        }

        switch type {
        case "auth_ok":
            transportState = .iceNegotiating
            appendLog("Signalling authenticated; negotiating ICE...")
        case "connected_p2p":
            transportState = .connectedP2P
            appendLog("Connected via P2P.")
        case "connected_turn":
            transportState = .connectedTURNRelay
            appendLog("Connected via TURN relay.")
        case "reconnecting":
            transportState = .reconnecting
            appendLog("Reconnecting...")
        case "error":
            let detail = (json["message"] as? String) ?? "Signalling error"
            transportState = .error(detail)
            appendLog("Signalling error: \(detail)")
        default:
            appendLog("Received signalling event: \(type)")
        }
    }

    private func handleSignallingError(_ error: Error) {
        let message = error.localizedDescription
        transportState = .error(message)
        appendLog("Signalling connection failed: \(message)")
    }

    private func appendLog(_ entry: String) {
        lastLog.append(entry)
        if lastLog.count > Self.maxLogEntries {
            lastLog.removeFirst(lastLog.count - Self.maxLogEntries)
        }
    }
}
