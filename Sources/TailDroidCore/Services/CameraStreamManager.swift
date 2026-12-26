import Combine
import Foundation
import Network

/// A decoded H.264 video frame packet received from the Android camera streamer.
public struct CameraEncodedFrame: Sendable, Equatable {
    public let header: CameraFramePacketHeader
    public let nalPayload: Data
    public let receivedAt: Date

    public init(header: CameraFramePacketHeader, nalPayload: Data, receivedAt: Date = Date()) {
        self.header = header
        self.nalPayload = nalPayload
        self.receivedAt = receivedAt
    }
}

/// Thread-safe, bounded 2-slot frame queue that drops the oldest unconsumed frame
/// on overflow so video latency never accumulates.
public final class BoundedFrameQueue: @unchecked Sendable {
    public let capacity: Int

    private let lock = NSLock()
    private var buffer: [CameraEncodedFrame] = []
    private var _droppedCount: Int = 0

    public init(capacity: Int = 2) {
        self.capacity = max(1, capacity)
    }

    public var count: Int {
        lock.withLock { buffer.count }
    }

    public var droppedCount: Int {
        lock.withLock { _droppedCount }
    }

    /// Enqueues a new frame. If the queue is full, the oldest unconsumed frame
    /// is evicted and `droppedCount` is incremented.
    /// - Returns: `true` if an older frame was dropped to make room.
    @discardableResult
    public func push(_ frame: CameraEncodedFrame) -> Bool {
        lock.withLock {
            var dropped = false
            if buffer.count >= capacity {
                buffer.removeFirst()
                _droppedCount += 1
                dropped = true
            }
            buffer.append(frame)
            return dropped
        }
    }

    /// Pops and returns the oldest queued frame, or `nil` if empty.
    public func pop() -> CameraEncodedFrame? {
        lock.withLock {
            guard !buffer.isEmpty else { return nil }
            return buffer.removeFirst()
        }
    }

    /// Removes all queued frames without resetting `droppedCount`.
    public func clear() {
        lock.withLock {
            buffer.removeAll()
        }
    }

    /// Clears all queued frames and resets `droppedCount` to zero.
    public func reset() {
        lock.withLock {
            buffer.removeAll()
            _droppedCount = 0
        }
    }
}

/// Receives H.264 NAL frame packets over UDP from the Android companion app,
/// maintains a bounded 2-slot frame buffer, and publishes live stream telemetry.
@MainActor
public final class CameraStreamManager: ObservableObject {
    @Published public private(set) var state = CameraStreamState(
        isStreaming: false,
        lens: .rear,
        profile: .p1080x30,
        bitrateKbps: 4000,
        fps: 0,
        latencyMs: 0,
        droppedFrames: 0,
        batteryTempC: nil,
        cameraPermissionGranted: false,
        extensionStatus: .notInstalled,
        errorMessage: nil
    )

    public let frameQueue = BoundedFrameQueue(capacity: 2)

    private var listener: NWListener?
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private let networkQueue = DispatchQueue(label: "com.taildroid.camerastream.network")

    private var recentFrameTimestamps: [TimeInterval] = []
    private var lastSequenceNumber: UInt32?
    private var packetGapDrops: Int = 0
    private var relativeClockOffsetUs: Int64?

    public init() {}

    /// Starts a UDP `NWListener` on `port` (default `28767`) to receive `CameraFramePacketHeader` + H.264 NAL packets.
    public func startListening(port: UInt16 = 28767) {
        stopListening()

        guard port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else {
            state.isStreaming = false
            state.errorMessage = "Invalid UDP port \(port)."
            return
        }

        frameQueue.reset()
        recentFrameTimestamps.removeAll()
        lastSequenceNumber = nil
        packetGapDrops = 0
        relativeClockOffsetUs = nil
        state.fps = 0
        state.latencyMs = 0
        state.droppedFrames = 0
        state.errorMessage = nil

        let parameters = NWParameters.udp
        parameters.allowLocalEndpointReuse = true

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters, on: nwPort)
        } catch {
            state.isStreaming = false
            state.errorMessage = "Failed to start camera UDP listener on port \(port): \(error.localizedDescription)"
            return
        }

        newListener.stateUpdateHandler = { [weak self] listenerState in
            Task { @MainActor [weak self] in
                guard let self, self.listener === newListener else { return }
                switch listenerState {
                case .ready:
                    self.state.isStreaming = true
                    self.state.errorMessage = nil
                case .failed(let error):
                    self.state.isStreaming = false
                    self.state.errorMessage = "Camera listener failed: \(error.localizedDescription)"
                case .cancelled:
                    self.state.isStreaming = false
                default:
                    break
                }
            }
        }

        newListener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor [weak self] in
                self?.handleNewConnection(connection)
            }
        }

        listener = newListener
        state.isStreaming = true
        newListener.start(queue: networkQueue)
    }

    /// Stops the UDP listener, closes active connections, and clears queued frames.
    public func stopListening() {
        listener?.cancel()
        listener = nil

        for connection in activeConnections.values {
            connection.cancel()
        }
        activeConnections.removeAll()

        frameQueue.clear()
        recentFrameTimestamps.removeAll()
        lastSequenceNumber = nil
        relativeClockOffsetUs = nil

        state.isStreaming = false
        state.fps = 0
        state.latencyMs = 0
    }

    /// Updates the desired camera lens, encoding profile, and target bitrate.
    public func updateSettings(lens: CameraLens, profile: CameraProfile, bitrateKbps: Int) {
        state.lens = lens
        state.profile = profile
        state.bitrateKbps = max(0, bitrateKbps)
    }

    /// Updates the reported Android battery temperature in degrees Celsius.
    public func updateBatteryTemp(_ tempC: Double?) {
        state.batteryTempC = tempC
    }

    /// Updates the mirrored extension status from `VirtualCameraManager`.
    public func updateExtensionStatus(_ status: CameraExtensionStatus) {
        state.extensionStatus = status
    }

    /// Pops the next encoded frame from the bounded 2-slot queue.
    public func popFrame() -> CameraEncodedFrame? {
        frameQueue.pop()
    }

    private func handleNewConnection(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        activeConnections[id] = connection

        connection.stateUpdateHandler = { [weak self] connState in
            switch connState {
            case .ready:
                self?.receiveNextDatagram(on: connection)
            case .failed, .cancelled:
                Task { @MainActor [weak self] in
                    self?.activeConnections.removeValue(forKey: id)
                }
            default:
                break
            }
        }

        connection.start(queue: networkQueue)
    }

    private nonisolated func receiveNextDatagram(on connection: NWConnection) {
        connection.receiveMessage { [weak self] content, _, _, error in
            guard let self else { return }

            if let data = content, !data.isEmpty {
                let receivedAt = Date()
                if let frame = Self.parsePacket(data, receivedAt: receivedAt) {
                    _ = self.frameQueue.push(frame)
                    Task { @MainActor [weak self] in
                        self?.recordFrameTelemetry(header: frame.header, receivedAt: receivedAt)
                    }
                }
            }

            if error == nil {
                self.receiveNextDatagram(on: connection)
            }
        }
    }

    private nonisolated static func parsePacket(_ data: Data, receivedAt: Date) -> CameraEncodedFrame? {
        guard let header = CameraFramePacketHeader.decode(from: data) else {
            return nil
        }

        let headerSize = CameraFramePacketHeader.encodedSize
        let declaredLength = Int(header.payloadLength)
        let availableLength = data.count - headerSize
        guard declaredLength > 0, availableLength >= declaredLength else {
            return nil
        }

        let start = data.startIndex + headerSize
        let payload = data.subdata(in: start..<(start + declaredLength))
        return CameraEncodedFrame(header: header, nalPayload: payload, receivedAt: receivedAt)
    }

    private func recordFrameTelemetry(header: CameraFramePacketHeader, receivedAt: Date) {
        state.cameraPermissionGranted = true

        if let previous = lastSequenceNumber, header.sequenceNumber > previous + 1 {
            packetGapDrops += Int(header.sequenceNumber - previous - 1)
        }
        lastSequenceNumber = header.sequenceNumber
        state.droppedFrames = frameQueue.droppedCount + packetGapDrops

        let now = receivedAt.timeIntervalSince1970
        recentFrameTimestamps.append(now)
        let cutoff = now - 1.0
        recentFrameTimestamps.removeAll { $0 < cutoff }
        state.fps = Double(recentFrameTimestamps.count)

        state.latencyMs = computeLatencyMs(timestampUs: header.timestampUs, receivedAt: receivedAt)
    }

    private func computeLatencyMs(timestampUs: UInt64, receivedAt: Date) -> Int {
        let nowUs = Int64(receivedAt.timeIntervalSince1970 * 1_000_000)
        let senderUs = Int64(clamping: timestampUs)

        // Distinguish Unix epoch timestamps (>= ~2001 in microseconds) from monotonic device timestamps.
        if senderUs >= 1_000_000_000_000_000 {
            return max(0, Int((nowUs - senderUs) / 1000))
        }

        let sampleOffset = nowUs - senderUs
        if let baseline = relativeClockOffsetUs {
            if sampleOffset < baseline {
                relativeClockOffsetUs = sampleOffset
                return 0
            }
            return max(0, Int((sampleOffset - baseline) / 1000))
        } else {
            relativeClockOffsetUs = sampleOffset
            return 0
        }
    }
}
