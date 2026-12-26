import Foundation

/// Concrete `TailscaleServicing` implementation backed by the local `tailscale` CLI.
public final class TailscaleClient: TailscaleServicing, Sendable {
    private let processRunner: ProcessRunning
    private let tailscalePath: String
    private let commandTimeout: TimeInterval

    public init(
        processRunner: ProcessRunning,
        tailscalePath: String = TailscaleClient.defaultTailscalePath(),
        commandTimeout: TimeInterval = 10.0
    ) {
        self.processRunner = processRunner
        self.tailscalePath = tailscalePath
        self.commandTimeout = commandTimeout
    }

    /// Locates the `tailscale` CLI binary in standard macOS installation paths.
    public static func defaultTailscalePath() -> String {
        let candidates = [
            "/opt/homebrew/bin/tailscale",
            "/usr/local/bin/tailscale",
            "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/local/bin/tailscale"
    }

    public func getStatus() async throws -> TailscaleStatus {
        let result = try await processRunner.run(
            executable: tailscalePath,
            arguments: ["status", "--json"],
            timeout: commandTimeout
        )

        let data = Data(result.stdout.utf8)
        if !data.isEmpty, let decoded = try? JSONDecoder().decode(RawStatusResponse.self, from: data) {
            let selfPeer = decoded.selfNode.map { Self.mapPeer($0, fallbackID: "self") }
            let peers = (decoded.peer ?? [:]).map { key, value in
                Self.mapPeer(value, fallbackID: key)
            }
            .sorted { $0.hostName.localizedCaseInsensitiveCompare($1.hostName) == .orderedAscending }

            return TailscaleStatus(
                backendState: decoded.backendState ?? "Unknown",
                selfPeer: selfPeer,
                peers: peers
            )
        }

        if !result.succeeded {
            throw TailDroidError.processFailed(
                executable: tailscalePath,
                exitCode: result.exitCode,
                stderr: result.stderr
            )
        }

        throw TailDroidError.unknown("Failed to decode output from 'tailscale status --json'.")
    }

    public func resolvePeer(matching device: PairedDevice) async throws -> TailscalePeer? {
        let status = try await getStatus()
        guard status.isRunning else {
            throw TailDroidError.tailscaleNotRunning(state: status.backendState)
        }

        let targetHostname = Self.normalizeDNSOrHostname(device.tailscaleHostname)
        let targetIP = device.tailscaleIP?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Score candidates: online peers first, then hostname -> dnsName -> known IP.
        var bestMatch: (score: Int, peer: TailscalePeer)?

        for peer in status.peers {
            var matchScore = 0
            let peerHost = Self.normalizeDNSOrHostname(peer.hostName)
            let peerDNS = Self.normalizeDNSOrHostname(peer.dnsName)
            let peerDNSLabel = peerDNS?.split(separator: ".").first.map(String.init)

            if let targetHostname, !targetHostname.isEmpty {
                if let peerHost, peerHost == targetHostname {
                    matchScore = max(matchScore, 300)
                } else if let peerDNS, peerDNS == targetHostname {
                    matchScore = max(matchScore, 250)
                } else if let peerDNSLabel, peerDNSLabel == targetHostname {
                    matchScore = max(matchScore, 200)
                }
            }

            if let targetIP, !targetIP.isEmpty, peer.tailscaleIPs.contains(targetIP) {
                matchScore = max(matchScore, 100)
            }

            guard matchScore > 0 else { continue }
            if peer.online {
                matchScore += 1000
            }

            let orderedPeer = Self.withPreferredIPv4First(peer)
            if bestMatch == nil || matchScore > bestMatch!.score {
                bestMatch = (matchScore, orderedPeer)
            }
        }

        return bestMatch?.peer
    }

    public func ping(ip: String) async throws -> Double {
        try await pingDetailed(ip: ip).rttMs
    }

    public func pingDetailed(ip: String) async throws -> TailscalePingResult {
        let trimmedIP = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedIP.isEmpty else {
            throw TailDroidError.invalidInput(field: "ip", reason: "IP address must not be empty.")
        }

        let result = try await processRunner.run(
            executable: tailscalePath,
            arguments: ["ping", "--c", "1", "--timeout", "3s", trimmedIP],
            timeout: max(commandTimeout, 5.0)
        )

        guard result.succeeded else {
            let reason = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                : result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw TailDroidError.tailscalePingFailed(
                ip: trimmedIP,
                reason: reason.isEmpty ? "Peer unreachable (exit \(result.exitCode))." : reason
            )
        }

        if let parsed = Self.parsePingResult(from: result.stdout) {
            return parsed
        }

        if result.stdout.localizedCaseInsensitiveContains("is local Tailscale IP") {
            return TailscalePingResult(rttMs: 0.0, pathType: .unknown)
        }

        throw TailDroidError.tailscalePingFailed(
            ip: trimmedIP,
            reason: "Unable to parse RTT from tailscale ping output."
        )
    }

    // MARK: - Helpers

    /// Parses RTT and transport path type (`Direct P2P` vs `DERP` relay) from `tailscale ping` output.
    public static func parsePingResult(from output: String) -> TailscalePingResult? {
        guard let rttMs = parsePingRTTMilliseconds(from: output) else {
            return nil
        }

        let pathType = parsePathType(from: output)
        return TailscalePingResult(rttMs: rttMs, pathType: pathType)
    }

    private static func parsePathType(from output: String) -> TailscalePathType {
        let range = NSRange(output.startIndex..<output.endIndex, in: output)

        if let derpRegex = try? NSRegularExpression(pattern: #"via\s+DERP\(([^)]+)\)"#, options: [.caseInsensitive]),
           let match = derpRegex.firstMatch(in: output, options: [], range: range),
           let regionRange = Range(match.range(at: 1), in: output)
        {
            let region = output[regionRange].trimmingCharacters(in: .whitespacesAndNewlines)
            if !region.isEmpty {
                return .derpRelay(region: region)
            }
        }

        if let directRegex = try? NSRegularExpression(pattern: #"via\s+(\S+)\s+in\b"#, options: [.caseInsensitive]),
           let match = directRegex.firstMatch(in: output, options: [], range: range),
           let endpointRange = Range(match.range(at: 1), in: output)
        {
            let endpoint = String(output[endpointRange])
            if !endpoint.uppercased().hasPrefix("DERP(") {
                return .direct(endpoint: endpoint)
            }
        }

        return .unknown
    }

    /// Parses RTT in milliseconds from `tailscale ping` output (e.g. `in 24.5ms`, `in 850µs`, `in 1.2s`).
    public static func parsePingRTTMilliseconds(from output: String) -> Double? {
        let pattern = #"in\s+([0-9]+(?:\.[0-9]+)?)\s*(ms|µs|us|s)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        guard let match = regex.firstMatch(in: output, options: [], range: range),
              let valueRange = Range(match.range(at: 1), in: output),
              let unitRange = Range(match.range(at: 2), in: output),
              let value = Double(output[valueRange])
        else {
            return nil
        }

        switch output[unitRange].lowercased() {
        case "ms":
            return value
        case "µs", "us":
            return value / 1000.0
        case "s":
            return value * 1000.0
        default:
            return nil
        }
    }

    /// Returns true if the IPv4 address belongs to Tailscale's CGNAT range `100.64.0.0/10`.
    static func isTailscaleIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4,
              let first = UInt8(parts[0]),
              let second = UInt8(parts[1]),
              UInt8(parts[2]) != nil,
              UInt8(parts[3]) != nil
        else {
            return false
        }
        return first == 100 && (64...127).contains(second)
    }

    private static func normalizeDNSOrHostname(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        return normalized.isEmpty ? nil : normalized
    }

    private static func mapPeer(_ raw: RawPeerNode, fallbackID: String) -> TailscalePeer {
        let ips = raw.tailscaleIPs ?? []
        let curAddr = raw.curAddr?.trimmingCharacters(in: .whitespacesAndNewlines)
        let relay = raw.relay?.trimmingCharacters(in: .whitespacesAndNewlines)
        let peer = TailscalePeer(
            id: raw.id ?? fallbackID,
            hostName: raw.hostName ?? "",
            dnsName: raw.dnsName ?? "",
            tailscaleIPs: ips,
            online: raw.online ?? false,
            os: raw.os,
            curAddr: (curAddr?.isEmpty == false) ? curAddr : nil,
            relay: (relay?.isEmpty == false) ? relay : nil
        )
        return withPreferredIPv4First(peer)
    }

    private static func withPreferredIPv4First(_ peer: TailscalePeer) -> TailscalePeer {
        let ipv4 = peer.tailscaleIPs.filter { isTailscaleIPv4($0) }
        let others = peer.tailscaleIPs.filter { !isTailscaleIPv4($0) }
        return TailscalePeer(
            id: peer.id,
            hostName: peer.hostName,
            dnsName: peer.dnsName,
            tailscaleIPs: ipv4 + others,
            online: peer.online,
            os: peer.os,
            curAddr: peer.curAddr,
            relay: peer.relay
        )
    }
}

private struct RawStatusResponse: Decodable {
    let backendState: String?
    let selfNode: RawPeerNode?
    let peer: [String: RawPeerNode]?

    enum CodingKeys: String, CodingKey {
        case backendState = "BackendState"
        case selfNode = "Self"
        case peer = "Peer"
    }
}

private struct RawPeerNode: Decodable {
    let id: String?
    let hostName: String?
    let dnsName: String?
    let tailscaleIPs: [String]?
    let online: Bool?
    let os: String?
    let curAddr: String?
    let relay: String?

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case hostName = "HostName"
        case dnsName = "DNSName"
        case tailscaleIPs = "TailscaleIPs"
        case online = "Online"
        case os = "OS"
        case curAddr = "CurAddr"
        case relay = "Relay"
    }
}
