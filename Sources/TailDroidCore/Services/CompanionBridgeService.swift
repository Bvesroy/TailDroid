import Foundation
import Network

/// Message types exchanged over the persistent bidirectional Companion Bridge TCP channel.
public enum CompanionMessageType: String, Codable, Sendable, Equatable {
    case heartbeat
    case adbPortUpdate
    case clipboardSync
    case urlHandoff
    case enableWirelessADB
    case ack
}

/// Newline-delimited JSON frame exchanged between the Mac Companion Bridge and Android Companion app.
public struct CompanionBridgeMessage: Codable, Sendable, Equatable {
    public let type: CompanionMessageType
    public let deviceName: String
    public let model: String
    public let localIP: String?
    public let tailscaleIP: String?
    public let adbPort: Int?
    public let payload: String?
    public let timestamp: Date

    public init(
        type: CompanionMessageType,
        deviceName: String,
        model: String,
        localIP: String? = nil,
        tailscaleIP: String? = nil,
        adbPort: Int? = nil,
        payload: String? = nil,
        timestamp: Date = Date()
    ) {
        self.type = type
        self.deviceName = deviceName
        self.model = model
        self.localIP = localIP
        self.tailscaleIP = tailscaleIP
        self.adbPort = adbPort
        self.payload = payload
        self.timestamp = timestamp
    }
}

/// Snapshot of the most recent active Companion Bridge session for a paired Android device.
public struct CompanionSessionSnapshot: Sendable, Equatable {
    public let deviceKey: String
    public let deviceName: String
    public let model: String
    public let localIP: String?
    public let tailscaleIP: String?
    public let adbPort: Int?
    public let lastSeen: Date

    public init(
        deviceKey: String,
        deviceName: String,
        model: String,
        localIP: String? = nil,
        tailscaleIP: String? = nil,
        adbPort: Int? = nil,
        lastSeen: Date = Date()
    ) {
        self.deviceKey = deviceKey
        self.deviceName = deviceName
        self.model = model
        self.localIP = localIP
        self.tailscaleIP = tailscaleIP
        self.adbPort = adbPort
        self.lastSeen = lastSeen
    }
}

/// Persistent bidirectional TCP + Bonjour (`_taildroid._tcp`) bridge between Mac and the Android Companion app.
public actor CompanionBridgeService {
    public static let defaultPort: UInt16 = 28768
    public static let bonjourServiceType = "_taildroid._tcp"

    private struct ConnectionBox: @unchecked Sendable {
        let connection: NWConnection
    }

    private let port: UInt16
    private let queue: DispatchQueue
    private var listener: NWListener?

    private var sessions: [String: CompanionSessionSnapshot] = [:]
    private var activeConnections: [ObjectIdentifier: ConnectionBox] = [:]
    private var receiveBuffers: [ObjectIdentifier: Data] = [:]
    private var connectionIDByDeviceKey: [String: ObjectIdentifier] = [:]
    private var deviceKeyByConnectionID: [ObjectIdentifier: String] = [:]

    private var onBeaconUpdate: (@Sendable (ADBBeaconAnnouncement) async -> Void)?
    private var onClipboardReceived: (@Sendable (String) async -> Void)?
    private var onURLReceived: (@Sendable (String) async -> Void)?

    public init(port: UInt16 = CompanionBridgeService.defaultPort) {
        self.port = port
        self.queue = DispatchQueue(label: "com.taildroid.companion-bridge", qos: .utility)
    }

    /// Configures asynchronous callbacks for beacon updates, clipboard sync, and URL handoff events.
    public func setCallbacks(
        onBeaconUpdate: (@Sendable (ADBBeaconAnnouncement) async -> Void)? = nil,
        onClipboard: (@Sendable (String) async -> Void)? = nil,
        onURL: (@Sendable (String) async -> Void)? = nil
    ) {
        self.onBeaconUpdate = onBeaconUpdate
        self.onClipboardReceived = onClipboard
        self.onURLReceived = onURL
    }

    /// Starts the TCP listener and Bonjour service advertisement. Calling while already running is a no-op.
    public func start() {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else {
            return
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true

        do {
            let newListener = try NWListener(using: parameters, on: nwPort)
            let serviceName = Host.current().localizedName ?? "TailDroid-Mac"
            newListener.service = NWListener.Service(
                name: serviceName,
                type: Self.bonjourServiceType
            )

            let queue = self.queue

            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed, .cancelled:
                    Task {
                        await self?.clearListenerIfMatching(newListener)
                    }
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                guard let remoteIP = Self.extractIPv4Address(from: connection.endpoint),
                      Self.isAllowedSourceIP(remoteIP) else {
                    connection.cancel()
                    return
                }

                let box = ConnectionBox(connection: connection)
                Task {
                    await self?.acceptConnection(box, queue: queue)
                }
            }

            listener = newListener
            newListener.start(queue: queue)
        } catch {
            listener = nil
        }
    }

    /// Stops the TCP listener and closes all active companion connections.
    public func stop() {
        let activeListener = listener
        listener = nil
        activeListener?.stateUpdateHandler = nil
        activeListener?.newConnectionHandler = nil
        activeListener?.cancel()

        let boxes = Array(activeConnections.values)
        activeConnections.removeAll()
        receiveBuffers.removeAll()
        connectionIDByDeviceKey.removeAll()
        deviceKeyByConnectionID.removeAll()

        for box in boxes {
            box.connection.stateUpdateHandler = nil
            box.connection.cancel()
        }
    }

    /// Returns the most recent active session snapshot for `device` within `maxAge` seconds.
    public func activeSession(
        for device: PairedDevice,
        maxAge: TimeInterval = 180
    ) -> CompanionSessionSnapshot? {
        guard maxAge >= 0 else {
            return nil
        }

        let candidate: CompanionSessionSnapshot?
        if let modelKey = Self.normalizedKey(device.model),
           let byModel = sessions[modelKey] {
            candidate = byModel
        } else if let nameKey = Self.normalizedKey(device.name) {
            candidate = sessions.values.first {
                Self.normalizedKey($0.deviceName) == nameKey
            }
        } else {
            candidate = nil
        }

        guard let snapshot = candidate else {
            return nil
        }

        guard Date().timeIntervalSince(snapshot.lastSeen) <= maxAge else {
            return nil
        }

        return snapshot
    }

    /// Requests the Android Companion app to enable/advertise Wireless Debugging.
    public func sendEnableWirelessADB(to device: PairedDevice) async -> Bool {
        let message = CompanionBridgeMessage(
            type: .enableWirelessADB,
            deviceName: Host.current().localizedName ?? "TailDroid-Mac",
            model: "Mac",
            payload: nil,
            timestamp: Date()
        )
        return await sendMessage(message, to: device)
    }

    /// Sends a URL handoff command to open `urlString` on the Android device.
    public func sendURLHandoff(_ urlString: String, to device: PairedDevice) async -> Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }

        let message = CompanionBridgeMessage(
            type: .urlHandoff,
            deviceName: Host.current().localizedName ?? "TailDroid-Mac",
            model: "Mac",
            payload: trimmed,
            timestamp: Date()
        )
        return await sendMessage(message, to: device)
    }

    /// Sends clipboard text to the Android Companion app.
    public func sendClipboard(_ text: String, to device: PairedDevice) async -> Bool {
        guard !text.isEmpty else {
            return false
        }

        let message = CompanionBridgeMessage(
            type: .clipboardSync,
            deviceName: Host.current().localizedName ?? "TailDroid-Mac",
            model: "Mac",
            payload: text,
            timestamp: Date()
        )
        return await sendMessage(message, to: device)
    }

    /// Ingests a message directly for deterministic unit testing without binding TCP sockets.
    public func ingestMessageForTesting(_ message: CompanionBridgeMessage) async {
        await processMessage(message, fromConnectionID: nil)
    }

    // MARK: - Private Connection Management

    private func clearListenerIfMatching(_ target: NWListener) {
        if listener === target {
            listener = nil
        }
    }

    private func acceptConnection(_ box: ConnectionBox, queue: DispatchQueue) {
        let connection = box.connection
        let id = ObjectIdentifier(connection)
        activeConnections[id] = box
        receiveBuffers[id] = Data()

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                Task {
                    await self?.removeConnection(id: id)
                }
            default:
                break
            }
        }

        connection.start(queue: queue)
        scheduleReceive(on: box, id: id)
    }

    private func scheduleReceive(on box: ConnectionBox, id: ObjectIdentifier) {
        box.connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task {
                await self?.handleReceiveResult(
                    id: id,
                    box: box,
                    data: data,
                    isComplete: isComplete,
                    error: error
                )
            }
        }
    }

    private func handleReceiveResult(
        id: ObjectIdentifier,
        box: ConnectionBox,
        data: Data?,
        isComplete: Bool,
        error: NWError?
    ) async {
        guard activeConnections[id] != nil else {
            return
        }

        if let data, !data.isEmpty {
            var buffer = receiveBuffers[id] ?? Data()
            buffer.append(data)

            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[..<newlineIndex]
                buffer.removeSubrange(...newlineIndex)

                let trimmedData = Self.trimCarriageReturn(Data(lineData))
                if !trimmedData.isEmpty, let message = Self.decodeMessage(from: trimmedData) {
                    await processMessage(message, fromConnectionID: id)
                }
            }

            receiveBuffers[id] = buffer
        }

        if isComplete || error != nil {
            removeConnection(id: id)
            box.connection.cancel()
        } else {
            scheduleReceive(on: box, id: id)
        }
    }

    private func removeConnection(id: ObjectIdentifier) {
        activeConnections.removeValue(forKey: id)
        receiveBuffers.removeValue(forKey: id)

        if let deviceKey = deviceKeyByConnectionID.removeValue(forKey: id),
           connectionIDByDeviceKey[deviceKey] == id {
            connectionIDByDeviceKey.removeValue(forKey: deviceKey)
        }
    }

    // MARK: - Message Processing & Outbound Sending

    private func processMessage(
        _ message: CompanionBridgeMessage,
        fromConnectionID connectionID: ObjectIdentifier?
    ) async {
        let trimmedModel = message.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = message.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let modelKey = Self.normalizedKey(trimmedModel) else {
            return
        }

        if let connectionID {
            connectionIDByDeviceKey[modelKey] = connectionID
            deviceKeyByConnectionID[connectionID] = modelKey
        }

        let validLocalIP: String?
        if let localIP = Self.normalizedOptionalString(message.localIP),
           NetworkSecurityValidator.isPrivateLANIPv4(localIP) {
            validLocalIP = localIP
        } else {
            validLocalIP = nil
        }

        let validTailscaleIP: String?
        if let tailscaleIP = Self.normalizedOptionalString(message.tailscaleIP),
           NetworkSecurityValidator.isTailscaleIPv4(tailscaleIP)
            || NetworkSecurityValidator.isTailscaleIPv6(tailscaleIP) {
            validTailscaleIP = tailscaleIP
        } else {
            validTailscaleIP = nil
        }

        let validADBPort: Int?
        if let adbPort = message.adbPort, (1...65535).contains(adbPort) {
            validADBPort = adbPort
        } else {
            validADBPort = nil
        }

        let existing = sessions[modelKey]
        let mergedLocalIP = validLocalIP ?? existing?.localIP
        let mergedTailscaleIP = validTailscaleIP ?? existing?.tailscaleIP
        let mergedADBPort = validADBPort ?? existing?.adbPort
        let lastSeen = max(message.timestamp, existing?.lastSeen ?? .distantPast)

        let snapshot = CompanionSessionSnapshot(
            deviceKey: modelKey,
            deviceName: trimmedName.isEmpty ? (existing?.deviceName ?? trimmedModel) : trimmedName,
            model: trimmedModel,
            localIP: mergedLocalIP,
            tailscaleIP: mergedTailscaleIP,
            adbPort: mergedADBPort,
            lastSeen: lastSeen
        )
        sessions[modelKey] = snapshot

        if let port = validADBPort, let onBeaconUpdate {
            let announcement = ADBBeaconAnnouncement(
                deviceName: snapshot.deviceName,
                model: snapshot.model,
                localIP: mergedLocalIP,
                tailscaleIP: mergedTailscaleIP,
                adbPort: port,
                timestamp: message.timestamp
            )
            await onBeaconUpdate(announcement)
        }

        switch message.type {
        case .clipboardSync:
            if let text = message.payload, !text.isEmpty, let onClipboardReceived {
                await onClipboardReceived(text)
            }
        case .urlHandoff:
            if let url = message.payload, !url.isEmpty, let onURLReceived {
                await onURLReceived(url)
            }
        case .heartbeat, .adbPortUpdate, .enableWirelessADB, .ack:
            break
        }
    }

    private func sendMessage(_ message: CompanionBridgeMessage, to device: PairedDevice) async -> Bool {
        guard let box = activeConnection(for: device),
              let frameData = Self.encodeFrame(message) else {
            return false
        }

        return await withCheckedContinuation { continuation in
            box.connection.send(
                content: frameData,
                completion: .contentProcessed { error in
                    continuation.resume(returning: error == nil)
                }
            )
        }
    }

    private func activeConnection(for device: PairedDevice) -> ConnectionBox? {
        if let modelKey = Self.normalizedKey(device.model),
           let connID = connectionIDByDeviceKey[modelKey],
           let box = activeConnections[connID] {
            return box
        }

        if let nameKey = Self.normalizedKey(device.name),
           let matchedSession = sessions.values.first(where: { Self.normalizedKey($0.deviceName) == nameKey }),
           let connID = connectionIDByDeviceKey[matchedSession.deviceKey],
           let box = activeConnections[connID] {
            return box
        }

        return nil
    }

    // MARK: - Static Helpers

    private static func decodeMessage(from data: Data) -> CompanionBridgeMessage? {
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let decoded = try? isoDecoder.decode(CompanionBridgeMessage.self, from: data) {
            return decoded
        }

        let secondsDecoder = JSONDecoder()
        secondsDecoder.dateDecodingStrategy = .secondsSince1970
        return try? secondsDecoder.decode(CompanionBridgeMessage.self, from: data)
    }

    private static func encodeFrame(_ message: CompanionBridgeMessage) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard var data = try? encoder.encode(message) else {
            return nil
        }
        data.append(0x0A)
        return data
    }

    private static func trimCarriageReturn(_ data: Data) -> Data {
        if data.last == 0x0D {
            return data.dropLast()
        }
        return data
    }

    private static func normalizedOptionalString(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func normalizedKey(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isAllowedSourceIP(_ ip: String) -> Bool {
        NetworkSecurityValidator.isPrivateLANIPv4(ip) || NetworkSecurityValidator.isTailscaleIPv4(ip)
    }

    private static func extractIPv4Address(from endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else {
            return nil
        }

        switch host {
        case .ipv4(let address):
            let bytes = [UInt8](address.rawValue)
            guard bytes.count == 4 else { return nil }
            return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"

        case .ipv6(let address):
            // Handle IPv4-mapped IPv6 addresses (::ffff:a.b.c.d)
            let bytes = [UInt8](address.rawValue)
            guard bytes.count == 16,
                  bytes[0..<10].allSatisfy({ $0 == 0 }),
                  bytes[10] == 0xff,
                  bytes[11] == 0xff else {
                return nil
            }
            return "\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])"

        case .name(let hostString, _):
            let stripped = hostString.split(separator: "%", maxSplits: 1).first.map(String.init) ?? hostString
            return stripped

        @unknown default:
            return nil
        }
    }
}
