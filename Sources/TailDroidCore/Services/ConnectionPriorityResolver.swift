import Foundation

/// A prioritized connection target candidate for an Android device.
public struct ConnectionCandidate: Sendable, Codable, Equatable, Hashable {
    public let mode: ConnectionMode
    public let target: String
    public let host: String
    public let port: Int?

    public init(mode: ConnectionMode, target: String, host: String, port: Int?) {
        self.mode = mode
        self.target = target
        self.host = host
        self.port = port
    }
}

/// Resolves candidate ADB connection targets in strict priority order:
/// 1. `.usb` (authorized USB device)
/// 2. `.localWiFi` (private LAN IPv4)
/// 3. `.tailscale` (dynamically resolved Tailscale peer IP, preferring `100.64.0.0/10`)
public struct ConnectionPriorityResolver: Sendable {
    public init() {}

    public func resolveCandidates(
        for device: PairedDevice,
        adbDevices: [ADBDeviceInfo],
        tailscalePeer: TailscalePeer?,
        isLocalWiFiReachable: Bool = true
    ) -> [ConnectionCandidate] {
        Self.resolveCandidates(
            for: device,
            adbDevices: adbDevices,
            tailscalePeer: tailscalePeer,
            isLocalWiFiReachable: isLocalWiFiReachable
        )
    }

    public static func resolveCandidates(
        for device: PairedDevice,
        adbDevices: [ADBDeviceInfo],
        tailscalePeer: TailscalePeer?,
        isLocalWiFiReachable: Bool = true
    ) -> [ConnectionCandidate] {
        var candidates: [ConnectionCandidate] = []
        var seenTargets: Set<String> = []

        func appendUnique(_ candidate: ConnectionCandidate) {
            guard seenTargets.insert(candidate.target).inserted else { return }
            candidates.append(candidate)
        }

        // 1. USB: existing authorized USB device matching serial or hardwareSerial.
        if let usbMatch = adbDevices.first(where: { adbDevice in
            !adbDevice.isWireless
                && adbDevice.authState == .authorized
                && (adbDevice.serial == device.serial
                    || (device.hardwareSerial != nil && adbDevice.serial == device.hardwareSerial))
        }) {
            appendUnique(
                ConnectionCandidate(
                    mode: .usb,
                    target: usbMatch.serial,
                    host: usbMatch.serial,
                    port: nil
                )
            )
        }

        // 2. Local Wi-Fi: private LAN IPv4 if already connected in adbDevices or reachable.
        if let rawWiFiIP = device.localWiFiIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawWiFiIP.isEmpty,
           isPrivateLANIPv4(rawWiFiIP)
        {
            let expectedTarget = formatTarget(host: rawWiFiIP, port: device.adbPort)
            let alreadyConnected = adbDevices.first { adbDevice in
                adbDevice.isWireless
                    && adbDevice.authState == .authorized
                    && (adbDevice.serial == expectedTarget || adbDevice.serial.hasPrefix("\(rawWiFiIP):"))
            }

            if let alreadyConnected {
                let port = parsePort(from: alreadyConnected.serial) ?? device.adbPort
                appendUnique(
                    ConnectionCandidate(
                        mode: .localWiFi,
                        target: alreadyConnected.serial,
                        host: rawWiFiIP,
                        port: port
                    )
                )
            } else if isLocalWiFiReachable {
                appendUnique(
                    ConnectionCandidate(
                        mode: .localWiFi,
                        target: expectedTarget,
                        host: rawWiFiIP,
                        port: device.adbPort
                    )
                )
            }
        }

        // 3. Tailscale: dynamically resolved TailscalePeer IP (preferring IPv4 100.64.0.0/10).
        if let tailscaleIP = resolveTailscaleIP(for: device, peer: tailscalePeer) {
            let target = formatTarget(host: tailscaleIP, port: device.adbPort)
            appendUnique(
                ConnectionCandidate(
                    mode: .tailscale,
                    target: target,
                    host: tailscaleIP,
                    port: device.adbPort
                )
            )
        }

        return candidates
    }

    private static func resolveTailscaleIP(for device: PairedDevice, peer: TailscalePeer?) -> String? {
        if let peer {
            if let ipv4 = peer.tailscaleIPs.first(where: { TailscaleClient.isTailscaleIPv4($0) }) {
                return ipv4
            }
            if let ipv6 = peer.tailscaleIPs.first(where: { isTailscaleIPv6($0) }) {
                return ipv6
            }
        }

        if let savedIP = device.tailscaleIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           !savedIP.isEmpty,
           TailscaleClient.isTailscaleIPv4(savedIP) || isTailscaleIPv6(savedIP)
        {
            return savedIP
        }

        return nil
    }

    private static func formatTarget(host: String, port: Int) -> String {
        if host.contains(":") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }

    private static func parsePort(from target: String) -> Int? {
        guard let colonIndex = target.lastIndex(of: ":") else { return nil }
        return Int(target[target.index(after: colonIndex)...])
    }

    private static func isTailscaleIPv6(_ ip: String) -> Bool {
        ip.lowercased().hasPrefix("fd7a:115c:a1e0:")
    }

    private static func isPrivateLANIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
              let a = UInt8(parts[0]),
              let b = UInt8(parts[1]),
              UInt8(parts[2]) != nil,
              UInt8(parts[3]) != nil
        else {
            return false
        }

        if a == 10 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        if a == 192 && b == 168 { return true }
        if a == 169 && b == 254 { return true }
        return false
    }
}
