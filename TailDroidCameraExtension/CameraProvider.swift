import Foundation
import CoreMediaIO
import CoreMedia
import CoreVideo
import IOKit.audio

// MARK: - Constants

private enum CameraExtensionConfig {
    static let deviceName = "TailDroid Camera"
    static let streamName = "TailDroid Camera Stream"
    static let modelName = "TailDroid Virtual Camera"
    static let manufacturer = "TailDroid"
    static let appGroupIdentifier = "group.com.taildroid.app"
    static let socketFileName = "taildroid-camera.sock"
    static let udpFallbackPort: UInt16 = 28766
    static let frameRate: Int32 = 30
    static let frameIntervalNs: UInt64 = 1_000_000_000 / 30
    static let staleFrameTimeoutNs: UInt64 = 2_000_000_000
    static let packetMagic: UInt32 = 0x5444434D // "TDCM"
}

// MARK: - Supported Video Formats

private struct VideoFormatSpec {
    let width: Int32
    let height: Int32
    let pixelFormat: OSType
    let fps: Int32

    func makeCMIOFormat() -> CMIOExtensionStreamFormat? {
        var formatDescription: CMFormatDescription?
        let status = CMVideoFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            codecType: pixelFormat,
            width: width,
            height: height,
            extensions: nil,
            formatDescriptionOut: &formatDescription
        )
        guard status == noErr, let desc = formatDescription else {
            return nil
        }
        let frameDuration = CMTime(value: 1, timescale: fps)
        return CMIOExtensionStreamFormat(
            formatDescription: desc,
            maxFrameDuration: frameDuration,
            minFrameDuration: frameDuration,
            validFrameDurations: nil
        )
    }
}

private let supportedFormatSpecs: [VideoFormatSpec] = [
    VideoFormatSpec(width: 1920, height: 1080, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, fps: 30),
    VideoFormatSpec(width: 1920, height: 1080, pixelFormat: kCVPixelFormatType_32BGRA, fps: 30),
    VideoFormatSpec(width: 1280, height: 720, pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, fps: 30),
    VideoFormatSpec(width: 1280, height: 720, pixelFormat: kCVPixelFormatType_32BGRA, fps: 30),
]

// MARK: - Host App Frame Receiver Hook

/// Receives decoded video frames from the TailDroid host app via the shared
/// App Group container (`group.com.taildroid.app`) Unix domain socket or local UDP port.
///
/// Wire packet format (big-endian):
/// - `magic`: UInt32 (`0x5444434D` = `"TDCM"`)
/// - `width`: UInt32
/// - `height`: UInt32
/// - `pixelFormat`: UInt32 (`kCVPixelFormatType_32BGRA` or `kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange`)
/// - `timestampUs`: UInt64
/// - `payloadLength`: UInt32
/// - `payload`: Raw pixel bytes (tightly packed BGRA or NV12 Y+UV planes)
final class CameraFrameReceiver: @unchecked Sendable {
    private struct ReceivedFrame {
        let pixelBuffer: CVPixelBuffer
        let hostTimeNs: UInt64
    }

    private let lock = NSLock()
    private var currentFrame: ReceivedFrame?
    private let receiverQueue = DispatchQueue(label: "com.taildroid.camera-extension.receiver", qos: .userInteractive)
    private var unixSocketFD: Int32 = -1
    private var udpSocketFD: Int32 = -1
    private var unixReadSource: DispatchSourceRead?
    private var udpReadSource: DispatchSourceRead?

    func start() {
        receiverQueue.async { [weak self] in
            self?.setupUnixSocket()
            self?.setupUDPFallbackSocket()
        }
    }

    func stop() {
        receiverQueue.async { [weak self] in
            self?.unixReadSource?.cancel()
            self?.unixReadSource = nil
            if let fd = self?.unixSocketFD, fd >= 0 {
                close(fd)
                self?.unixSocketFD = -1
            }
            self?.udpReadSource?.cancel()
            self?.udpReadSource = nil
            if let fd = self?.udpSocketFD, fd >= 0 {
                close(fd)
                self?.udpSocketFD = -1
            }
        }
    }

    /// Directly injects a `CVPixelBuffer` (useful for testing or XPC/Mach bridges).
    func ingestPixelBuffer(_ pixelBuffer: CVPixelBuffer) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        lock.lock()
        currentFrame = ReceivedFrame(pixelBuffer: pixelBuffer, hostTimeNs: now)
        lock.unlock()
    }

    /// Returns the most recently received frame if it is within `maxAgeNs`.
    func latestFrame(maxAgeNs: UInt64) -> CVPixelBuffer? {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        lock.lock()
        defer { lock.unlock() }
        guard let current = currentFrame else { return nil }
        if now >= current.hostTimeNs && (now - current.hostTimeNs) <= maxAgeNs {
            return current.pixelBuffer
        }
        return nil
    }

    /// Returns the last received frame regardless of age (for freeze-frame underrun fallback).
    func lastReceivedFrame() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return currentFrame?.pixelBuffer
    }

    // MARK: - Socket Setup

    private func setupUnixSocket() {
        guard let groupURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: CameraExtensionConfig.appGroupIdentifier
        ) else {
            return
        }

        let socketURL = groupURL.appendingPathComponent(CameraExtensionConfig.socketFileName)
        let socketPath = socketURL.path
        unlink(socketPath)

        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = socketPath.utf8CString
        guard pathBytes.count <= maxLen else {
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (idx, byte) in pathBytes.enumerated() {
                    dst[idx] = byte
                }
            }
        }

        var rcvBuf: Int32 = 8 * 1024 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            return
        }

        unixSocketFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: receiverQueue)
        source.setEventHandler { [weak self] in
            self?.drainSocket(fd: fd)
        }
        source.resume()
        unixReadSource = source
    }

    private func setupUDPFallbackSocket() {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var rcvBuf: Int32 = 8 * 1024 * 1024
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvBuf, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = CameraExtensionConfig.udpFallbackPort.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            return
        }

        udpSocketFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: receiverQueue)
        source.setEventHandler { [weak self] in
            self?.drainSocket(fd: fd)
        }
        source.resume()
        udpReadSource = source
    }

    private func drainSocket(fd: Int32) {
        let maxPacketSize = 1920 * 1080 * 4 + 64
        var buffer = [UInt8](repeating: 0, count: maxPacketSize)
        let bytesRead = recv(fd, &buffer, buffer.count, MSG_DONTWAIT)
        guard bytesRead >= 24 else { return }

        let data = Data(bytes: buffer, count: bytesRead)
        parseAndStoreFrame(from: data)
    }

    private func parseAndStoreFrame(from data: Data) {
        let headerSize = 24
        guard data.count >= headerSize else { return }

        let magic = data.readUInt32BE(at: 0)
        guard magic == CameraExtensionConfig.packetMagic else { return }

        let width = Int(data.readUInt32BE(at: 4))
        let height = Int(data.readUInt32BE(at: 8))
        let pixelFormat = OSType(data.readUInt32BE(at: 12))
        let _ = data.readUInt64BE(at: 16) // timestampUs (host clock used for CMIO presentation)

        guard width > 0, height > 0, width <= 3840, height <= 2160 else { return }

        let payload = data.subdata(in: headerSize..<data.count)
        guard let pixelBuffer = makePixelBuffer(
            width: width,
            height: height,
            pixelFormat: pixelFormat,
            payload: payload
        ) else {
            return
        }

        ingestPixelBuffer(pixelBuffer)
    }

    private func makePixelBuffer(
        width: Int,
        height: Int,
        pixelFormat: OSType,
        payload: Data
    ) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
        ]
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            pixelFormat,
            attrs as CFDictionary,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else {
            return nil
        }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        if pixelFormat == kCVPixelFormatType_32BGRA {
            let expectedBytes = width * height * 4
            guard payload.count >= expectedBytes,
                  let dstBase = CVPixelBufferGetBaseAddress(pb) else {
                return nil
            }
            let dstBytesPerRow = CVPixelBufferGetBytesPerRow(pb)
            let srcBytesPerRow = width * 4
            payload.withUnsafeBytes { rawBuf in
                guard let srcBase = rawBuf.baseAddress else { return }
                for row in 0..<height {
                    memcpy(
                        dstBase.advanced(by: row * dstBytesPerRow),
                        srcBase.advanced(by: row * srcBytesPerRow),
                        srcBytesPerRow
                    )
                }
            }
            return pb
        } else if pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
            let ySize = width * height
            let uvHeight = height / 2
            let uvSize = width * uvHeight
            guard payload.count >= ySize + uvSize,
                  let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0),
                  let uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else {
                return nil
            }
            let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            payload.withUnsafeBytes { rawBuf in
                guard let srcBase = rawBuf.baseAddress else { return }
                for row in 0..<height {
                    memcpy(
                        yBase.advanced(by: row * yStride),
                        srcBase.advanced(by: row * width),
                        width
                    )
                }
                let uvSrc = srcBase.advanced(by: ySize)
                for row in 0..<uvHeight {
                    memcpy(
                        uvBase.advanced(by: row * uvStride),
                        uvSrc.advanced(by: row * width),
                        width
                    )
                }
            }
            return pb
        }

        return nil
    }
}

// MARK: - CMIOExtensionProviderSource

final class TailDroidProviderSource: NSObject, CMIOExtensionProviderSource {
    private(set) var provider: CMIOExtensionProvider!
    private var deviceSource: TailDroidDeviceSource!
    private let frameReceiver = CameraFrameReceiver()

    init(clientQueue: DispatchQueue?) {
        super.init()
        provider = CMIOExtensionProvider(source: self, clientQueue: clientQueue)
        deviceSource = TailDroidDeviceSource(
            localizedName: CameraExtensionConfig.deviceName,
            frameReceiver: frameReceiver
        )

        do {
            try provider.addDevice(deviceSource.device)
        } catch {
            fatalError("TailDroidCameraExtension: failed to add device: \(error.localizedDescription)")
        }

        frameReceiver.start()
    }

    deinit {
        frameReceiver.stop()
    }

    func connect(to client: CMIOExtensionClient) throws {
        // Accept all local CoreMediaIO clients (QuickTime, FaceTime, Zoom, Chrome, etc.)
    }

    func disconnect(from client: CMIOExtensionClient) {
        // No per-client state to clean up.
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.providerManufacturer]
    }

    func providerProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionProviderProperties {
        let providerProperties = CMIOExtensionProviderProperties(dictionary: [:])
        if properties.contains(.providerManufacturer) {
            providerProperties.manufacturer = CameraExtensionConfig.manufacturer
        }
        return providerProperties
    }

    func setProviderProperties(_ providerProperties: CMIOExtensionProviderProperties) throws {
        // Read-only provider properties.
    }
}

// MARK: - CMIOExtensionDeviceSource

final class TailDroidDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!
    private var streamSource: TailDroidStreamSource!

    init(localizedName: String, frameReceiver: CameraFrameReceiver) {
        super.init()
        let deviceID = UUID(uuidString: "A4B7C2D1-8E3F-4A91-9B5E-1D2C3F4A5B6C") ?? UUID()
        device = CMIOExtensionDevice(
            localizedName: localizedName,
            deviceID: deviceID,
            legacyDeviceID: nil,
            source: self
        )

        streamSource = TailDroidStreamSource(
            localizedName: CameraExtensionConfig.streamName,
            frameReceiver: frameReceiver
        )

        do {
            try device.addStream(streamSource.stream)
        } catch {
            fatalError("TailDroidCameraExtension: failed to add stream: \(error.localizedDescription)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.deviceTransportType, .deviceModel]
    }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let deviceProperties = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) {
            deviceProperties.transportType = Int(kIOAudioDeviceTransportTypeVirtual)
        }
        if properties.contains(.deviceModel) {
            deviceProperties.model = CameraExtensionConfig.modelName
        }
        return deviceProperties
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {
        // Read-only device properties.
    }
}

// MARK: - CMIOExtensionStreamSource

final class TailDroidStreamSource: NSObject, CMIOExtensionStreamSource, @unchecked Sendable {
    private(set) var stream: CMIOExtensionStream!
    private let frameReceiver: CameraFrameReceiver
    private let streamFormats: [CMIOExtensionStreamFormat]
    private var activeFormatIndex: Int = 0

    private let streamQueue = DispatchQueue(label: "com.taildroid.camera-extension.stream", qos: .userInteractive)
    private var frameTimer: DispatchSourceTimer?
    private var pixelBufferPool: CVPixelBufferPool?
    private var sequenceNumber: UInt64 = 0
    private var streamingClientCount: Int = 0

    init(localizedName: String, frameReceiver: CameraFrameReceiver) {
        self.frameReceiver = frameReceiver
        self.streamFormats = supportedFormatSpecs.compactMap { $0.makeCMIOFormat() }
        super.init()

        let streamID = UUID(uuidString: "B5C8D3E2-9F4A-4B02-8C6F-2E3D4A5B6C7D") ?? UUID()
        stream = CMIOExtensionStream(
            localizedName: localizedName,
            streamID: streamID,
            direction: .source,
            clockType: .hostTime,
            source: self
        )
    }

    var formats: [CMIOExtensionStreamFormat] {
        streamFormats
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let streamProperties = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) {
            streamProperties.activeFormatIndex = activeFormatIndex
        }
        if properties.contains(.streamFrameDuration) {
            streamProperties.frameDuration = CMTime(value: 1, timescale: CameraExtensionConfig.frameRate)
        }
        return streamProperties
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
        if let newIndex = streamProperties.activeFormatIndex,
           newIndex >= 0,
           newIndex < supportedFormatSpecs.count {
            streamQueue.async { [weak self] in
                guard let self else { return }
                if self.activeFormatIndex != newIndex {
                    self.activeFormatIndex = newIndex
                    self.pixelBufferPool = nil
                }
            }
        }
    }

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        true
    }

    func startStream() throws {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.streamingClientCount += 1
            if self.streamingClientCount == 1 {
                self.startFrameTimer()
            }
        }
    }

    func stopStream() throws {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.streamingClientCount = max(0, self.streamingClientCount - 1)
            if self.streamingClientCount == 0 {
                self.stopFrameTimer()
            }
        }
    }

    // MARK: - Frame Generation & Delivery

    private func startFrameTimer() {
        stopFrameTimer()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: streamQueue)
        timer.schedule(
            deadline: .now(),
            repeating: .nanoseconds(Int(CameraExtensionConfig.frameIntervalNs)),
            leeway: .nanoseconds(1_000_000)
        )
        timer.setEventHandler { [weak self] in
            self?.emitNextFrame()
        }
        timer.resume()
        frameTimer = timer
    }

    private func stopFrameTimer() {
        frameTimer?.cancel()
        frameTimer = nil
        pixelBufferPool = nil
    }

    private func emitNextFrame() {
        let spec = supportedFormatSpecs[activeFormatIndex]
        let hostTimeNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let presentationTime = CMClockGetTime(CMClockGetHostTimeClock())

        let pixelBuffer: CVPixelBuffer?
        if let liveFrame = frameReceiver.latestFrame(maxAgeNs: CameraExtensionConfig.staleFrameTimeoutNs),
           matchesSpec(liveFrame, spec: spec) {
            pixelBuffer = liveFrame
        } else if let repeatedFrame = frameReceiver.lastReceivedFrame(),
                  matchesSpec(repeatedFrame, spec: spec),
                  sequenceNumber % 60 != 0 {
            // Buffer underrun fallback: hold last valid frame briefly, or fall back to color bars
            pixelBuffer = repeatedFrame
        } else {
            pixelBuffer = makeColorBarsPixelBuffer(spec: spec)
        }

        guard let bufferToSend = pixelBuffer else { return }

        var sampleBuffer: CMSampleBuffer?
        var timingInfo = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: spec.fps),
            presentationTimeStamp: presentationTime,
            decodeTimeStamp: .invalid
        )

        var formatDesc: CMFormatDescription?
        let descStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: bufferToSend,
            formatDescriptionOut: &formatDesc
        )
        guard descStatus == noErr, let videoFormatDesc = formatDesc else { return }

        let sbStatus = CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: bufferToSend,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: videoFormatDesc,
            sampleTiming: &timingInfo,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let readySampleBuffer = sampleBuffer else { return }

        sequenceNumber += 1
        stream.send(
            readySampleBuffer,
            discontinuity: [],
            hostTimeInNanoseconds: hostTimeNs
        )
    }

    private func matchesSpec(_ pixelBuffer: CVPixelBuffer, spec: VideoFormatSpec) -> Bool {
        CVPixelBufferGetWidth(pixelBuffer) == Int(spec.width) &&
        CVPixelBufferGetHeight(pixelBuffer) == Int(spec.height) &&
        CVPixelBufferGetPixelFormatType(pixelBuffer) == spec.pixelFormat
    }

    private func ensurePixelBufferPool(for spec: VideoFormatSpec) -> CVPixelBufferPool? {
        if let pool = pixelBufferPool {
            return pool
        }
        let poolAttrs: [CFString: Any] = [
            kCVPixelBufferPoolMinimumBufferCountKey: 4
        ]
        let bufferAttrs: [CFString: Any] = [
            kCVPixelBufferWidthKey: spec.width,
            kCVPixelBufferHeightKey: spec.height,
            kCVPixelBufferPixelFormatTypeKey: spec.pixelFormat,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]
        ]
        var pool: CVPixelBufferPool?
        let status = CVPixelBufferPoolCreate(
            kCFAllocatorDefault,
            poolAttrs as CFDictionary,
            bufferAttrs as CFDictionary,
            &pool
        )
        guard status == kCVReturnSuccess else { return nil }
        pixelBufferPool = pool
        return pool
    }

    /// Generates SMPTE-style idle color bars when no frames are arriving from TailDroidApp.
    private func makeColorBarsPixelBuffer(spec: VideoFormatSpec) -> CVPixelBuffer? {
        guard let pool = ensurePixelBufferPool(for: spec) else { return nil }
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        guard status == kCVReturnSuccess, let pb = pixelBuffer else { return nil }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        let width = Int(spec.width)
        let height = Int(spec.height)

        // 7 standard SMPTE-like bars: White, Yellow, Cyan, Green, Magenta, Red, Blue
        let bgraBars: [(UInt8, UInt8, UInt8)] = [
            (235, 235, 235), // White
            (0,   235, 235), // Yellow (B, G, R)
            (235, 235, 0),   // Cyan
            (0,   235, 0),   // Green
            (235, 0,   235), // Magenta
            (0,   0,   235), // Red
            (235, 0,   0),   // Blue
        ]

        // YCbCr (BT.601 video range) equivalents for 420v
        let yuvBars: [(UInt8, UInt8, UInt8)] = [
            (235, 128, 128), // White
            (210, 16,  146), // Yellow
            (170, 166, 16),  // Cyan
            (145, 54,  34),  // Green
            (106, 202, 222), // Magenta
            (81,  90,  240), // Red
            (41,  240, 110), // Blue
        ]

        if spec.pixelFormat == kCVPixelFormatType_32BGRA {
            guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
            let stride = CVPixelBufferGetBytesPerRow(pb)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                let row = ptr.advanced(by: y * stride)
                for x in 0..<width {
                    let barIdx = min((x * bgraBars.count) / width, bgraBars.count - 1)
                    let (b, g, r) = bgraBars[barIdx]
                    let offset = x * 4
                    row[offset] = b
                    row[offset + 1] = g
                    row[offset + 2] = r
                    row[offset + 3] = 255
                }
            }
        } else if spec.pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange {
            guard let yBase = CVPixelBufferGetBaseAddressOfPlane(pb, 0),
                  let uvBase = CVPixelBufferGetBaseAddressOfPlane(pb, 1) else {
                return nil
            }
            let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
            let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
            let yPtr = yBase.assumingMemoryBound(to: UInt8.self)
            let uvPtr = uvBase.assumingMemoryBound(to: UInt8.self)

            for y in 0..<height {
                let row = yPtr.advanced(by: y * yStride)
                for x in 0..<width {
                    let barIdx = min((x * yuvBars.count) / width, yuvBars.count - 1)
                    row[x] = yuvBars[barIdx].0
                }
            }

            for y in 0..<(height / 2) {
                let row = uvPtr.advanced(by: y * uvStride)
                for x in stride(from: 0, to: width, by: 2) {
                    let barIdx = min((x * yuvBars.count) / width, yuvBars.count - 1)
                    row[x] = yuvBars[barIdx].1
                    row[x + 1] = yuvBars[barIdx].2
                }
            }
        }

        return pb
    }
}

// MARK: - Data Big-Endian Helpers

private extension Data {
    func readUInt32BE(at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        _ = Swift.withUnsafeMutableBytes(of: &value) { dst in
            copyBytes(to: dst, from: offset..<(offset + 4))
        }
        return UInt32(bigEndian: value)
    }

    func readUInt64BE(at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        _ = Swift.withUnsafeMutableBytes(of: &value) { dst in
            copyBytes(to: dst, from: offset..<(offset + 8))
        }
        return UInt64(bigEndian: value)
    }
}
