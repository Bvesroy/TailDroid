import Foundation
import Network

/// UDP beacon announcement sent by the Android TailDroid Companion app after a reboot or network change.
public struct ADBBeaconAnnouncement: Codable, Sendable, Equatable {
    public let deviceName: String
    public let model: String
    public let localIP: String?
    public let tailscaleIP: String?
    public let adbPort: Int
    public let timestamp: Date

    public init(
        deviceName: String,
        model: String,
        localIP: String? = nil,
        tailscaleIP: String? = nil,
        adbPort: Int,
        timestamp: Date = Date()
    ) {
        self.deviceName = deviceName
        self.model = model
        self.localIP = localIP
        self.tailscaleIP = tailscaleIP
        self.adbPort = adbPort
        self.timestamp = timestamp
    }
}

/// Lightweight UDP listener that receives ADB endpoint announcements from the Android Companion app.
public actor ADBBeaconService {
    public static let defaultPort: UInt16 = 28767

    private let port: UInt16
    private let queue: DispatchQueue
    private var listener: NWListener?
    private var announcementsByModel: [String: ADBBeaconAnnouncement] = [:]
    private var announcementsByDeviceName: [String: ADBBeaconAnnouncement] = [:]

    public init(port: UInt16 = ADBBeaconService.defaultPort) {
        self.port = port
        self.queue = DispatchQueue(label: "com.taildroid.adb-beacon", qos: .utility)
    }

    /// Starts the UDP beacon listener. Calling this while already running is a no-op.
    public func start() {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else {
            return
        }

        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true

        do {
            let newListener = try NWListener(using: parameters, on: nwPort)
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

                connection.start(queue: queue)
                connection.receiveMessage { [weak self] data, _, _, error in
                    defer { connection.cancel() }
                    guard error == nil, let data, !data.isEmpty else {
                        return
                    }
                    Task {
                        await self?.ingestPacket(data)
                    }
                }
            }

            listener = newListener
            newListener.start(queue: queue)
        } catch {
            listener = nil
        }
    }

    /// Stops the UDP beacon listener and releases the bound socket.
    public func stop() {
        let activeListener = listener
        listener = nil
        activeListener?.stateUpdateHandler = nil
        activeListener?.newConnectionHandler = nil
        activeListener?.cancel()
    }

    /// Returns the most recent valid endpoint announcement for `device` within `maxAge` seconds.
    public func latestEndpoint(
        for device: PairedDevice,
        maxAge: TimeInterval = 300
    ) -> (localIP: String?, tailscaleIP: String?, adbPort: Int)? {
        guard maxAge >= 0 else {
            return nil
        }

        var candidates: [ADBBeaconAnnouncement] = []
        if let modelKey = Self.normalizedKey(device.model),
           let byModel = announcementsByModel[modelKey] {
            candidates.append(byModel)
        }
        if let nameKey = Self.normalizedKey(device.name),
           let byName = announcementsByDeviceName[nameKey] {
            candidates.append(byName)
        }

        guard let latest = candidates.max(by: { $0.timestamp < $1.timestamp }) else {
            return nil
        }

        let age = Date().timeIntervalSince(latest.timestamp)
        guard age <= maxAge else {
            return nil
        }

        return (
            localIP: latest.localIP,
            tailscaleIP: latest.tailscaleIP,
            adbPort: latest.adbPort
        )
    }

    /// Ingests an announcement directly for deterministic unit testing without binding UDP sockets.
    public func ingestForTesting(_ announcement: ADBBeaconAnnouncement) {
        storeIfValid(announcement)
    }

    // MARK: - Private Helpers

    private func clearListenerIfMatching(_ target: NWListener) {
        if listener === target {
            listener = nil
        }
    }

    private func ingestPacket(_ data: Data) {
        guard let announcement = Self.decodeAnnouncement(from: data) else {
            return
        }
        storeIfValid(announcement)
    }

    private func storeIfValid(_ announcement: ADBBeaconAnnouncement) {
        guard let validated = Self.validatedAnnouncement(announcement) else {
            return
        }

        if let modelKey = Self.normalizedKey(validated.model) {
            if let existing = announcementsByModel[modelKey] {
                if validated.timestamp >= existing.timestamp {
                    announcementsByModel[modelKey] = validated
                }
            } else {
                announcementsByModel[modelKey] = validated
            }
        }

        if let nameKey = Self.normalizedKey(validated.deviceName) {
            if let existing = announcementsByDeviceName[nameKey] {
                if validated.timestamp >= existing.timestamp {
                    announcementsByDeviceName[nameKey] = validated
                }
            } else {
                announcementsByDeviceName[nameKey] = validated
            }
        }
    }

    private static func decodeAnnouncement(from data: Data) -> ADBBeaconAnnouncement? {
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let decoded = try? isoDecoder.decode(ADBBeaconAnnouncement.self, from: data) {
            return decoded
        }

        let secondsDecoder = JSONDecoder()
        secondsDecoder.dateDecodingStrategy = .secondsSince1970
        return try? secondsDecoder.decode(ADBBeaconAnnouncement.self, from: data)
    }

    private static func validatedAnnouncement(_ announcement: ADBBeaconAnnouncement) -> ADBBeaconAnnouncement? {
        guard (1...65535).contains(announcement.adbPort) else {
            return nil
        }

        let trimmedModel = announcement.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = announcement.deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty || !trimmedName.isEmpty else {
            return nil
        }

        let normalizedLocalIP = normalizedOptionalString(announcement.localIP)
        if let normalizedLocalIP, !NetworkSecurityValidator.isPrivateLANIPv4(normalizedLocalIP) {
            return nil
        }

        let normalizedTailscaleIP = normalizedOptionalString(announcement.tailscaleIP)
        if let normalizedTailscaleIP,
           !NetworkSecurityValidator.isTailscaleIPv4(normalizedTailscaleIP),
           !NetworkSecurityValidator.isTailscaleIPv6(normalizedTailscaleIP) {
            return nil
        }

        return ADBBeaconAnnouncement(
            deviceName: trimmedName,
            model: trimmedModel,
            localIP: normalizedLocalIP,
            tailscaleIP: normalizedTailscaleIP,
            adbPort: announcement.adbPort,
            timestamp: announcement.timestamp
        )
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
