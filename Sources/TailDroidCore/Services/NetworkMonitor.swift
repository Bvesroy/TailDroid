import Foundation
import Network

/// Observes macOS network path transitions (Wi-Fi changes, VPN changes, online/offline) using `NWPathMonitor`.
public final class NetworkMonitor: NetworkMonitoring, @unchecked Sendable {
    private struct PathSnapshot: Equatable {
        let status: NWPath.Status
        let interfaceNames: Set<String>
    }

    private let queue: DispatchQueue
    private let lock = NSLock()
    private var monitor: NWPathMonitor?
    private var lastSnapshot: PathSnapshot?
    private var _isNetworkAvailable: Bool = false
    private var _onPathChange: (@Sendable (Bool) -> Void)?

    public var onPathChange: (@Sendable (Bool) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onPathChange
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _onPathChange = newValue
        }
    }

    public var isNetworkAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isNetworkAvailable
    }

    public init(queueLabel: String = "com.taildroid.network-monitor") {
        self.queue = DispatchQueue(label: queueLabel, qos: .utility)
    }

    deinit {
        stop()
    }

    public func start() {
        lock.lock()
        guard monitor == nil else {
            lock.unlock()
            return
        }

        let newMonitor = NWPathMonitor()
        monitor = newMonitor
        lock.unlock()

        newMonitor.pathUpdateHandler = { [weak self] path in
            self?.handlePathUpdate(path)
        }
        newMonitor.start(queue: queue)
    }

    public func stop() {
        lock.lock()
        let activeMonitor = monitor
        monitor = nil
        lastSnapshot = nil
        lock.unlock()

        activeMonitor?.cancel()
    }

    private func handlePathUpdate(_ path: NWPath) {
        let isAvailable = (path.status == .satisfied)
        let interfaces = Set(path.availableInterfaces.map(\.name))
        let newSnapshot = PathSnapshot(status: path.status, interfaceNames: interfaces)

        var callbackToInvoke: (@Sendable (Bool) -> Void)?

        lock.lock()
        let previousSnapshot = lastSnapshot
        _isNetworkAvailable = isAvailable
        lastSnapshot = newSnapshot

        if let previousSnapshot, previousSnapshot != newSnapshot {
            callbackToInvoke = _onPathChange
        }
        lock.unlock()

        callbackToInvoke?(isAvailable)
    }
}
