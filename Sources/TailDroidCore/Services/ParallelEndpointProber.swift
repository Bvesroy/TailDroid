import Foundation
import Network

/// Probes LAN ARP neighbors and TCP endpoint reachability concurrently to accelerate
/// multi-transport ADB connection selection.
public struct ParallelEndpointProber: Sendable {
    public init() {}

    /// Parses macOS `arp -a` output into unique, valid private LAN IPv4 addresses,
    /// excluding network (`.0`) and broadcast (`.255`) addresses.
    public static func parseARPNeighbors(from arpOutput: String) -> [String] {
        var seen: Set<String> = []
        var neighbors: [String] = []

        for line in arpOutput.split(whereSeparator: \.isNewline) {
            guard let openParen = line.firstIndex(of: "("),
                  let closeParen = line[line.index(after: openParen)...].firstIndex(of: ")")
            else {
                continue
            }

            let ip = String(line[line.index(after: openParen)..<closeParen])
                .trimmingCharacters(in: .whitespacesAndNewlines)

            guard NetworkSecurityValidator.isPrivateLANIPv4(ip),
                  !ip.hasSuffix(".0"),
                  !ip.hasSuffix(".255"),
                  seen.insert(ip).inserted
            else {
                continue
            }

            neighbors.append(ip)
        }

        return neighbors
    }

    /// Runs `/usr/sbin/arp -a` (2s timeout) and returns parsed private LAN neighbor IPs.
    public static func discoverLANARPNeighbors() async -> [String] {
        do {
            let result = try await ProcessRunner().run(
                executable: "/usr/sbin/arp",
                arguments: ["-a"],
                timeout: 2.0
            )
            guard result.succeeded else {
                return []
            }
            return parseARPNeighbors(from: result.stdout)
        } catch {
            return []
        }
    }

    /// Performs a bounded TCP handshake probe against `host:port` using `NWConnection`.
    public static func isTCPReachable(
        host: String,
        port: Int,
        timeout: TimeInterval = 0.75
    ) async -> Bool {
        guard port > 0, port <= 65_535,
              let nwPort = NWEndpoint.Port(rawValue: UInt16(port))
        else {
            return false
        }

        let boundedTimeout = max(0.05, timeout)

        return await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: nwPort,
                using: .tcp
            )
            let state = ProbeState(connection: connection, continuation: continuation)
            let queue = DispatchQueue(label: "com.taildroid.tcp-probe", qos: .userInitiated)

            connection.stateUpdateHandler = { nwState in
                switch nwState {
                case .ready:
                    state.complete(true)
                case .failed, .cancelled:
                    state.complete(false)
                default:
                    break
                }
            }

            let timeoutItem = DispatchWorkItem {
                state.complete(false)
            }
            state.setTimeoutWorkItem(timeoutItem)
            queue.asyncAfter(deadline: .now() + boundedTimeout, execute: timeoutItem)

            connection.start(queue: queue)
        }
    }

    /// Concurrently probes all candidates and partitions them into `reachable` and `unreachable`,
    /// preserving priority tier (`localWiFi` before `tailscale`) and relative order within each tier.
    public static func rankByReachability(
        _ candidates: [(mode: ConnectionMode, ip: String, port: Int)],
        timeout: TimeInterval = 0.75
    ) async -> (
        reachable: [(mode: ConnectionMode, ip: String, port: Int)],
        unreachable: [(mode: ConnectionMode, ip: String, port: Int)]
    ) {
        guard !candidates.isEmpty else {
            return ([], [])
        }

        var reachabilityByIndex = Array(repeating: false, count: candidates.count)

        await withTaskGroup(of: (Int, Bool).self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask {
                    let reachable = await isTCPReachable(
                        host: candidate.ip,
                        port: candidate.port,
                        timeout: timeout
                    )
                    return (index, reachable)
                }
            }

            for await (index, reachable) in group {
                reachabilityByIndex[index] = reachable
            }
        }

        let indexed = candidates.enumerated().map { (index: $0.offset, candidate: $0.element) }
        let sortByTierAndIndex: ((index: Int, candidate: (mode: ConnectionMode, ip: String, port: Int)),
                                 (index: Int, candidate: (mode: ConnectionMode, ip: String, port: Int))) -> Bool = { lhs, rhs in
            let lhsTier = priorityTier(for: lhs.candidate.mode)
            let rhsTier = priorityTier(for: rhs.candidate.mode)
            if lhsTier != rhsTier {
                return lhsTier < rhsTier
            }
            return lhs.index < rhs.index
        }

        let reachable = indexed
            .filter { reachabilityByIndex[$0.index] }
            .sorted(by: sortByTierAndIndex)
            .map(\.candidate)

        let unreachable = indexed
            .filter { !reachabilityByIndex[$0.index] }
            .sorted(by: sortByTierAndIndex)
            .map(\.candidate)

        return (reachable, unreachable)
    }

    private static func priorityTier(for mode: ConnectionMode) -> Int {
        switch mode {
        case .usb:
            return 0
        case .localWiFi:
            return 1
        case .tailscale:
            return 2
        case .disconnected:
            return 3
        }
    }
}

private final class ProbeState: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var finished = false
    private let connection: NWConnection
    private var timeoutWorkItem: DispatchWorkItem?

    init(connection: NWConnection, continuation: CheckedContinuation<Bool, Never>) {
        self.connection = connection
        self.continuation = continuation
    }

    func setTimeoutWorkItem(_ item: DispatchWorkItem) {
        lock.lock()
        defer { lock.unlock() }
        if finished {
            item.cancel()
        } else {
            timeoutWorkItem = item
        }
    }

    func complete(_ reachable: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let item = timeoutWorkItem
        timeoutWorkItem = nil
        lock.unlock()

        item?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        cont?.resume(returning: reachable)
    }
}
