import AVFoundation
import Combine
import Foundation
import Network

/// Streams the Mac's selected microphone input as 48 kHz 16-bit mono PCM over a loopback TCP socket.
@MainActor
public final class MacMicStreamer: ObservableObject {
    @Published public private(set) var isStreaming: Bool = false
    @Published public private(set) var activePort: UInt16 = 28765
    @Published public private(set) var connectedClients: Int = 0
    @Published public private(set) var inputLevel: Float = 0
    @Published public var isMuted: Bool = false {
        didSet {
            clientHub?.setMuted(isMuted)
            if isMuted {
                inputLevel = 0
            }
        }
    }

    private var listener: NWListener?
    private var audioEngine: AVAudioEngine?
    private var clientHub: ClientBroadcastHub?
    private let networkQueue = DispatchQueue(label: "com.taildroid.macmicstreamer.network")

    public init() {}

    /// Requests microphone access, optionally switches the Mac default input device, and starts TCP PCM streaming.
    public func start(port: UInt16 = 28765, inputDeviceUID: String?) async throws {
        stop()

        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        guard granted else {
            throw TailDroidError.invalidInput(
                field: "microphone",
                reason: "Microphone access was denied. Enable it in System Settings > Privacy & Security > Microphone."
            )
        }

        if let uid = inputDeviceUID?.trimmingCharacters(in: .whitespacesAndNewlines), !uid.isEmpty {
            try? MacAudioRouter.setDefaultInputDevice(uid: uid)
        }

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw TailDroidError.invalidInput(field: "port", reason: "Invalid TCP port \(port).")
        }

        let hub = ClientBroadcastHub { [weak self] count in
            Task { @MainActor [weak self] in
                self?.connectedClients = count
            }
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: nwPort
        )

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw TailDroidError.unknown("Failed to create MacMicStreamer TCP listener on port \(port): \(error.localizedDescription)")
        }

        let queue = networkQueue
        listener.newConnectionHandler = { connection in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    hub.add(connection)
                case .failed, .cancelled:
                    hub.remove(connection)
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
        listener.start(queue: queue)

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            listener.cancel()
            hub.cancelAll()
            throw TailDroidError.unknown("No active macOS microphone input format is available.")
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 48_000,
            channels: 1,
            interleaved: true
        ) else {
            listener.cancel()
            hub.cancelAll()
            throw TailDroidError.unknown("Failed to construct 48 kHz Int16 mono PCM audio format.")
        }

        guard let processor = AudioTapProcessor(
            inputFormat: inputFormat,
            targetFormat: targetFormat,
            hub: hub,
            onLevelChange: { [weak self] level in
                Task { @MainActor [weak self] in
                    guard let self, self.isStreaming else { return }
                    self.inputLevel = self.isMuted ? 0 : level
                }
            }
        ) else {
            listener.cancel()
            hub.cancelAll()
            throw TailDroidError.unknown("Failed to initialize AVAudioConverter for MacMicStreamer.")
        }

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            processor.process(buffer)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            engine.stop()
            listener.cancel()
            hub.cancelAll()
            throw TailDroidError.unknown("Failed to start AVAudioEngine: \(error.localizedDescription)")
        }

        self.listener = listener
        self.audioEngine = engine
        self.clientHub = hub
        self.activePort = port
        self.connectedClients = 0
        self.isStreaming = true
    }

    /// Stops audio capture and closes the TCP listener and all connected clients.
    public func stop() {
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }

        listener?.cancel()
        listener = nil

        clientHub?.cancelAll()
        clientHub = nil

        isStreaming = false
        connectedClients = 0
        inputLevel = 0
    }
}

private final class ClientBroadcastHub: @unchecked Sendable {
    private let lock = NSLock()
    private var clients: [ObjectIdentifier: NWConnection] = [:]
    private var muted: Bool = false
    private let onCountChange: @Sendable (Int) -> Void

    init(onCountChange: @escaping @Sendable (Int) -> Void) {
        self.onCountChange = onCountChange
    }

    func setMuted(_ isMuted: Bool) {
        lock.withLock {
            muted = isMuted
        }
    }

    func add(_ connection: NWConnection) {
        let count: Int = lock.withLock {
            clients[ObjectIdentifier(connection)] = connection
            return clients.count
        }
        onCountChange(count)
    }

    func remove(_ connection: NWConnection) {
        let count: Int? = lock.withLock {
            guard clients.removeValue(forKey: ObjectIdentifier(connection)) != nil else {
                return nil
            }
            return clients.count
        }
        if let count {
            onCountChange(count)
        }
    }

    func broadcast(_ data: Data) {
        guard !data.isEmpty else { return }
        let (snapshot, isMuted): ([NWConnection], Bool) = lock.withLock {
            (Array(clients.values), muted)
        }
        let payload = isMuted ? Data(count: data.count) : data
        for connection in snapshot {
            connection.send(content: payload, completion: .contentProcessed { _ in })
        }
    }

    func cancelAll() {
        let snapshot: [NWConnection] = lock.withLock {
            let values = Array(clients.values)
            clients.removeAll()
            return values
        }
        for connection in snapshot {
            connection.cancel()
        }
        onCountChange(0)
    }
}

private final class AudioTapProcessor: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    private let ratio: Double
    private let hub: ClientBroadcastHub
    private let onLevelChange: @Sendable (Float) -> Void

    init?(
        inputFormat: AVAudioFormat,
        targetFormat: AVAudioFormat,
        hub: ClientBroadcastHub,
        onLevelChange: @escaping @Sendable (Float) -> Void
    ) {
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            return nil
        }
        self.converter = converter
        self.targetFormat = targetFormat
        self.ratio = targetFormat.sampleRate / inputFormat.sampleRate
        self.hub = hub
        self.onLevelChange = onLevelChange
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        let outputCapacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
        guard let convertedBuffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: outputCapacity
        ) else {
            return
        }

        var error: NSError?
        var providedInput = false
        let status = converter.convert(to: convertedBuffer, error: &error) { _, outStatus in
            if providedInput {
                outStatus.pointee = .noDataNow
                return nil
            }
            providedInput = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, error == nil, convertedBuffer.frameLength > 0,
              let channelData = convertedBuffer.int16ChannelData
        else {
            return
        }

        let frameCount = Int(convertedBuffer.frameLength)
        let samples = channelData[0]
        var sumSquares: Double = 0
        for index in 0..<frameCount {
            let normalized = Double(samples[index]) / 32768.0
            sumSquares += normalized * normalized
        }
        let rms = Float(sqrt(sumSquares / Double(frameCount)))
        let level = min(1.0, max(0.0, rms * 4.0))
        onLevelChange(level)

        let byteCount = frameCount * MemoryLayout<Int16>.size
        let data = Data(bytes: samples, count: byteCount)
        hub.broadcast(data)
    }
}
