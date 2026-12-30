import Foundation
import Network
import Testing
@testable import TailDroidCore

@Suite("ParallelFallbackTests")
final class ParallelFallbackTests {
    private let tempDir: URL

    init() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TailDroidParallelFallbackTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: - ParallelEndpointProber.parseARPNeighbors(from:)

    @Test
    func parseARPNeighborsExtractsValidPrivateLANIPsAndFiltersInvalidEntries() {
        let arpOutput = """
        ? (10.184.230.126) at aa:bb:cc:dd:ee:01 on en0 ifscope [ethernet]
        router.local (192.168.1.1) at aa:bb:cc:dd:ee:02 on en0 ifscope [ethernet]
        ? (172.16.42.19) at aa:bb:cc:dd:ee:03 on en1 ifscope [ethernet]
        ? (10.184.230.0) at (incomplete) on en0 ifscope [ethernet]
        ? (192.168.1.255) at ff:ff:ff:ff:ff:ff on en0 ifscope [ethernet]
        ? (224.0.0.251) at 1:0:5e:0:0:fb on en0 ifscope permanent [ethernet]
        ? (239.255.255.250) at 1:0:5e:7f:ff:fa on en0 ifscope permanent [ethernet]
        ? (8.8.8.8) at aa:bb:cc:dd:ee:04 on en0 ifscope [ethernet]
        ? (1.1.1.1) at aa:bb:cc:dd:ee:05 on en0 ifscope [ethernet]
        """

        let neighbors = ParallelEndpointProber.parseARPNeighbors(from: arpOutput)

        #expect(neighbors.contains("10.184.230.126"))
        #expect(neighbors.contains("192.168.1.1"))
        #expect(neighbors.contains("172.16.42.19"))

        #expect(!neighbors.contains("10.184.230.0"))
        #expect(!neighbors.contains("192.168.1.255"))
        #expect(!neighbors.contains("224.0.0.251"))
        #expect(!neighbors.contains("239.255.255.250"))
        #expect(!neighbors.contains("8.8.8.8"))
        #expect(!neighbors.contains("1.1.1.1"))
    }

    @Test
    func parseARPNeighborsHandlesEmptyOutput() {
        let neighbors = ParallelEndpointProber.parseARPNeighbors(from: "")
        #expect(neighbors.isEmpty)
    }

    // MARK: - ParallelEndpointProber.rankByReachability(_:timeout:)

    @Test
    func rankByReachabilitySeparatesReachableAndUnreachableEndpoints() async throws {
        let (openListener, openPort) = try await startEphemeralLoopbackListener()
        defer { openListener.cancel() }

        let closedPort = try await allocateAndCloseEphemeralLoopbackPort()

        let openCandidate: (mode: ConnectionMode, ip: String, port: Int) = (
            mode: .localWiFi,
            ip: "127.0.0.1",
            port: Int(openPort)
        )
        let closedCandidate: (mode: ConnectionMode, ip: String, port: Int) = (
            mode: .tailscale,
            ip: "127.0.0.1",
            port: Int(closedPort)
        )

        let ranked = await ParallelEndpointProber.rankByReachability(
            [closedCandidate, openCandidate],
            timeout: 1.5
        )

        #expect(ranked.reachable.contains { $0.ip == openCandidate.ip && $0.port == openCandidate.port && $0.mode == openCandidate.mode })
        #expect(!ranked.reachable.contains { $0.port == closedCandidate.port })
        #expect(ranked.unreachable.contains { $0.ip == closedCandidate.ip && $0.port == closedCandidate.port && $0.mode == closedCandidate.mode })
        #expect(!ranked.unreachable.contains { $0.port == openCandidate.port })
    }

    // MARK: - SetupWizardCoordinator

    @Test
    @MainActor
    func setupWizardInstallCompanionFallbackDefaultsToFalse() {
        let adb = MockADBService()
        let tailscale = MockTailscaleService()
        let scrcpy = MockScrcpyManager()
        let store = EncryptedConfigStore(
            fileURL: tempDir.appendingPathComponent("devices.enc"),
            keyProvider: InMemoryKeyProvider()
        )
        let wizard = SetupWizardCoordinator(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store
        )

        #expect(wizard.installCompanionFallback == false)
    }

    // MARK: - Helpers

    private func startEphemeralLoopbackListener() async throws -> (NWListener, UInt16) {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: .any
        )

        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "com.taildroid.tests.ephemeral-listener.\(UUID().uuidString)")
        listener.newConnectionHandler = { connection in
            connection.cancel()
        }

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard once.claim() else { return }
                    listener.stateUpdateHandler = nil
                    if let assignedPort = listener.port?.rawValue {
                        continuation.resume(returning: assignedPort)
                    } else {
                        continuation.resume(throwing: CancellationError())
                    }
                case .failed(let error):
                    guard once.claim() else { return }
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: error)
                case .cancelled:
                    guard once.claim() else { return }
                    listener.stateUpdateHandler = nil
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }

        return (listener, port)
    }

    private func allocateAndCloseEphemeralLoopbackPort() async throws -> UInt16 {
        let (listener, port) = try await startEphemeralLoopbackListener()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                if case .cancelled = state, once.claim() {
                    listener.stateUpdateHandler = nil
                    continuation.resume()
                }
            }
            listener.cancel()
        }
        return port
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !claimed else { return false }
        claimed = true
        return true
    }
}
