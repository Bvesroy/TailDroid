import Foundation

// MARK: - App Bubbles

/// Preset dimensions and DPI for floating Android app bubble windows.
public enum BubbleWindowPreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case compact
    case wide
    case mini

    public var id: String { rawValue }

    /// Virtual display resolution and density for the Android display.
    public var resolution: (width: Int, height: Int, dpi: Int) {
        switch self {
        case .compact:
            return (width: 1080, height: 1920, dpi: 420)
        case .wide:
            return (width: 1440, height: 1920, dpi: 400)
        case .mini:
            return (width: 720, height: 1280, dpi: 320)
        }
    }

    /// Default macOS window size in points.
    public var windowSize: (width: Int, height: Int) {
        switch self {
        case .compact:
            return (width: 420, height: 760)
        case .wide:
            return (width: 560, height: 760)
        case .mini:
            return (width: 320, height: 560)
        }
    }
}

/// Corner/screen snap target for floating Android app bubble windows.
public enum BubbleCornerSnap: String, Codable, Sendable, CaseIterable, Identifiable {
    case free
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight
    case center

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .free:
            return "Free"
        case .topLeft:
            return "Top Left"
        case .topRight:
            return "Top Right"
        case .bottomLeft:
            return "Bottom Left"
        case .bottomRight:
            return "Bottom Right"
        case .center:
            return "Center"
        }
    }

    public var systemImage: String {
        switch self {
        case .free:
            return "arrow.up.and.down.and.arrow.left.and.right"
        case .topLeft:
            return "rectangle.inset.topleft.filled"
        case .topRight:
            return "rectangle.inset.topright.filled"
        case .bottomLeft:
            return "rectangle.inset.bottomleft.filled"
        case .bottomRight:
            return "rectangle.inset.bottomright.filled"
        case .center:
            return "rectangle.center.inset.filled"
        }
    }
}

/// Configuration for a virtual display and its floating macOS bubble window.
public struct VirtualDisplayConfiguration: Codable, Sendable, Equatable, Hashable {
    public var width: Int
    public var height: Int
    public var dpi: Int
    public var fps: Int
    public var alwaysOnTop: Bool
    public var borderless: Bool
    public var windowX: Int?
    public var windowY: Int?
    public var windowWidth: Int?
    public var windowHeight: Int?
    public var cornerSnap: BubbleCornerSnap
    public var audioEnabled: Bool

    public init(
        width: Int = 1080,
        height: Int = 1920,
        dpi: Int = 420,
        fps: Int = 60,
        alwaysOnTop: Bool = true,
        borderless: Bool = false,
        windowX: Int? = nil,
        windowY: Int? = nil,
        windowWidth: Int? = nil,
        windowHeight: Int? = nil,
        cornerSnap: BubbleCornerSnap = .free,
        audioEnabled: Bool = false
    ) {
        self.width = width
        self.height = height
        self.dpi = dpi
        self.fps = fps
        self.alwaysOnTop = alwaysOnTop
        self.borderless = borderless
        self.windowX = windowX
        self.windowY = windowY
        self.windowWidth = windowWidth
        self.windowHeight = windowHeight
        self.cornerSnap = cornerSnap
        self.audioEnabled = audioEnabled
    }

    public init(
        preset: BubbleWindowPreset,
        fps: Int = 60,
        alwaysOnTop: Bool = true,
        borderless: Bool = false,
        cornerSnap: BubbleCornerSnap = .free,
        audioEnabled: Bool = false
    ) {
        let res = preset.resolution
        let win = preset.windowSize
        self.init(
            width: res.width,
            height: res.height,
            dpi: res.dpi,
            fps: fps,
            alwaysOnTop: alwaysOnTop,
            borderless: borderless,
            windowWidth: win.width,
            windowHeight: win.height,
            cornerSnap: cornerSnap,
            audioEnabled: audioEnabled
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.width = try container.decode(Int.self, forKey: .width)
        self.height = try container.decode(Int.self, forKey: .height)
        self.dpi = try container.decode(Int.self, forKey: .dpi)
        self.fps = try container.decode(Int.self, forKey: .fps)
        self.alwaysOnTop = try container.decode(Bool.self, forKey: .alwaysOnTop)
        self.borderless = try container.decode(Bool.self, forKey: .borderless)
        self.windowX = try container.decodeIfPresent(Int.self, forKey: .windowX)
        self.windowY = try container.decodeIfPresent(Int.self, forKey: .windowY)
        self.windowWidth = try container.decodeIfPresent(Int.self, forKey: .windowWidth)
        self.windowHeight = try container.decodeIfPresent(Int.self, forKey: .windowHeight)
        self.cornerSnap = try container.decodeIfPresent(BubbleCornerSnap.self, forKey: .cornerSnap) ?? .free
        self.audioEnabled = try container.decodeIfPresent(Bool.self, forKey: .audioEnabled) ?? false
    }
}

/// Lifecycle state of an active floating app bubble session.
public enum AppBubbleState: String, Codable, Sendable, Equatable, Hashable {
    case starting
    case running
    case disconnected
    case stopped
    case unsupported
    case failed
}

/// Persisted user preferences for launching an Android app as a bubble.
public struct AppBubblePreferences: Codable, Sendable, Equatable, Hashable {
    public var packageName: String
    public var displayName: String
    public var preset: BubbleWindowPreset
    public var displayConfig: VirtualDisplayConfiguration
    public var isFavorite: Bool

    public init(
        packageName: String,
        displayName: String,
        preset: BubbleWindowPreset = .compact,
        displayConfig: VirtualDisplayConfiguration? = nil,
        isFavorite: Bool = false
    ) {
        self.packageName = packageName
        self.displayName = displayName
        self.preset = preset
        self.displayConfig = displayConfig ?? VirtualDisplayConfiguration(preset: preset)
        self.isFavorite = isFavorite
    }
}

/// Runtime state of a floating Android app bubble session.
public struct FloatingAppSession: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public let deviceID: UUID
    public let packageName: String
    public let displayName: String
    public var virtualDisplayID: String
    public var pid: Int32?
    public var configuration: VirtualDisplayConfiguration
    public var state: AppBubbleState
    public let createdAt: Date
    public var lastActiveAt: Date
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        deviceID: UUID,
        packageName: String,
        displayName: String,
        virtualDisplayID: String = "",
        pid: Int32? = nil,
        configuration: VirtualDisplayConfiguration = VirtualDisplayConfiguration(),
        state: AppBubbleState = .starting,
        createdAt: Date = Date(),
        lastActiveAt: Date = Date(),
        errorMessage: String? = nil
    ) {
        self.id = id
        self.deviceID = deviceID
        self.packageName = packageName
        self.displayName = displayName
        self.virtualDisplayID = virtualDisplayID
        self.pid = pid
        self.configuration = configuration
        self.state = state
        self.createdAt = createdAt
        self.lastActiveAt = lastActiveAt
        self.errorMessage = errorMessage
    }
}

// MARK: - Macros

/// Supported action primitives in a recorded or authored Android macro.
public enum MacroActionKind: String, Codable, Sendable, CaseIterable {
    case launchApp
    case tap
    case swipe
    case longPress
    case inputText
    case keyEvent
    case wait
    case screenshot
    case waitForFocus
}

/// Resolution-independent coordinate normalized to `[0, 1]` on both axes.
public struct NormalizedPoint: Codable, Sendable, Equatable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = Self.clamp(x)
        self.y = Self.clamp(y)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawX = try container.decode(Double.self, forKey: .x)
        let rawY = try container.decode(Double.self, forKey: .y)
        self.x = Self.clamp(rawX)
        self.y = Self.clamp(rawY)
    }

    public func toPixelCoordinates(width: Int, height: Int) -> (x: Int, y: Int) {
        let clampedWidth = max(0, width)
        let clampedHeight = max(0, height)
        let pixelX = Int((Self.clamp(x) * Double(clampedWidth)).rounded())
        let pixelY = Int((Self.clamp(y) * Double(clampedHeight)).rounded())
        return (x: min(pixelX, max(0, clampedWidth - 1)), y: min(pixelY, max(0, clampedHeight - 1)))
    }

    public static func fromPixel(x: Double, y: Double, width: Double, height: Double) -> NormalizedPoint {
        let normX = width > 0 ? x / width : 0
        let normY = height > 0 ? y / height : 0
        return NormalizedPoint(x: normX, y: normY)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
}

/// A single step within a `MacroDefinition`.
public struct MacroStep: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var kind: MacroActionKind
    public var packageName: String?
    public var startPoint: NormalizedPoint?
    public var endPoint: NormalizedPoint?
    public var durationMs: Int?
    public var text: String?
    public var keyEvent: AndroidKeyEvent?
    public var waitMs: Int?
    public var expectedPackageOrFocus: String?

    public init(
        id: UUID = UUID(),
        kind: MacroActionKind,
        packageName: String? = nil,
        startPoint: NormalizedPoint? = nil,
        endPoint: NormalizedPoint? = nil,
        durationMs: Int? = nil,
        text: String? = nil,
        keyEvent: AndroidKeyEvent? = nil,
        waitMs: Int? = nil,
        expectedPackageOrFocus: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.packageName = packageName
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.durationMs = durationMs
        self.text = text
        self.keyEvent = keyEvent
        self.waitMs = waitMs
        self.expectedPackageOrFocus = expectedPackageOrFocus
    }
}

/// Saved automation macro consisting of ordered `MacroStep` items.
public struct MacroDefinition: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var deviceID: UUID?
    public var targetPackage: String?
    public var shortcutKey: String?
    public var steps: [MacroStep]
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        deviceID: UUID? = nil,
        targetPackage: String? = nil,
        shortcutKey: String? = nil,
        steps: [MacroStep] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.deviceID = deviceID
        self.targetPackage = targetPackage
        self.shortcutKey = shortcutKey
        self.steps = steps
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Live execution or recording status of the macro runner.
public enum MacroPlaybackState: Sendable, Equatable {
    case idle
    case recording(macroID: UUID)
    case running(macroID: UUID, stepIndex: Int, totalSteps: Int)
    case completed(macroID: UUID)
    case cancelled
    case failed(String)
}

// MARK: - Handoff & Hotspot

/// Direction of a URL or activity handoff between macOS and Android.
public enum HandoffDirection: String, Codable, Sendable {
    case macToAndroid
    case androidToMac
}

/// Payload transferred during a browser/app handoff event.
public struct HandoffPayload: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public let urlString: String
    public let title: String?
    public let direction: HandoffDirection
    public let sourceApp: String?
    public let deviceID: UUID?
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        urlString: String,
        title: String? = nil,
        direction: HandoffDirection,
        sourceApp: String? = nil,
        deviceID: UUID? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.urlString = urlString
        self.title = title
        self.direction = direction
        self.sourceApp = sourceApp
        self.deviceID = deviceID
        self.timestamp = timestamp
    }
}

/// User preferences controlling cross-device Handoff behavior.
public struct HandoffPreferences: Codable, Sendable, Equatable {
    public var autoOpenOnMac: Bool
    public var preferredBrowser: String
    public var shortcutEnabled: Bool

    public init(
        autoOpenOnMac: Bool = false,
        preferredBrowser: String = "Default",
        shortcutEnabled: Bool = true
    ) {
        self.autoOpenOnMac = autoOpenOnMac
        self.preferredBrowser = preferredBrowser
        self.shortcutEnabled = shortcutEnabled
    }
}

/// Reported tethering/hotspot state on the paired Android device.
public enum HotspotStatus: String, Codable, Sendable, Equatable {
    case enabled
    case disabled
    case unsupported
    case permissionRequired
    case unknown
}

/// Snapshot of the Android device's hotspot capability and current status.
public struct HotspotState: Codable, Sendable, Equatable {
    public var status: HotspotStatus
    public var capabilitySupported: Bool
    public var ssid: String?
    public var detailMessage: String
    public var lastCheckedAt: Date?

    public init(
        status: HotspotStatus = .unknown,
        capabilitySupported: Bool = false,
        ssid: String? = nil,
        detailMessage: String = "",
        lastCheckedAt: Date? = nil
    ) {
        self.status = status
        self.capabilitySupported = capabilitySupported
        self.ssid = ssid
        self.detailMessage = detailMessage
        self.lastCheckedAt = lastCheckedAt
    }
}

// MARK: - Camera / Virtual Webcam

/// Physical camera lens selection on the Android device.
public enum CameraLens: String, Codable, Sendable, CaseIterable {
    case rear
    case front
}

/// Video encoding profile for Android-to-Mac virtual webcam streaming.
public enum CameraProfile: String, Codable, Sendable, CaseIterable {
    case p720x30
    case p1080x30
}

/// Installation and activation state of the macOS Camera Extension (CMIO).
public enum CameraExtensionStatus: String, Codable, Sendable, Equatable {
    case notInstalled
    case awaitingUserApproval
    case active
    case blockedOrNeedsXcodeSigning
    case error
}

/// Live telemetry and status of the virtual webcam stream.
public struct CameraStreamState: Codable, Sendable, Equatable {
    public var isStreaming: Bool
    public var lens: CameraLens
    public var profile: CameraProfile
    public var bitrateKbps: Int
    public var fps: Double
    public var latencyMs: Int
    public var droppedFrames: Int
    public var batteryTempC: Double?
    public var cameraPermissionGranted: Bool
    public var extensionStatus: CameraExtensionStatus
    public var errorMessage: String?

    public init(
        isStreaming: Bool = false,
        lens: CameraLens = .rear,
        profile: CameraProfile = .p720x30,
        bitrateKbps: Int = 0,
        fps: Double = 0,
        latencyMs: Int = 0,
        droppedFrames: Int = 0,
        batteryTempC: Double? = nil,
        cameraPermissionGranted: Bool = false,
        extensionStatus: CameraExtensionStatus = .notInstalled,
        errorMessage: String? = nil
    ) {
        self.isStreaming = isStreaming
        self.lens = lens
        self.profile = profile
        self.bitrateKbps = bitrateKbps
        self.fps = fps
        self.latencyMs = latencyMs
        self.droppedFrames = droppedFrames
        self.batteryTempC = batteryTempC
        self.cameraPermissionGranted = cameraPermissionGranted
        self.extensionStatus = extensionStatus
        self.errorMessage = errorMessage
    }
}

/// Fixed 17-byte big-endian binary header preceding each encoded camera frame packet.
public struct CameraFramePacketHeader: Sendable, Equatable {
    public static let encodedSize = 17

    public let sequenceNumber: UInt32
    public let timestampUs: UInt64
    public let isKeyframe: Bool
    public let payloadLength: UInt32

    public init(
        sequenceNumber: UInt32,
        timestampUs: UInt64,
        isKeyframe: Bool,
        payloadLength: UInt32
    ) {
        self.sequenceNumber = sequenceNumber
        self.timestampUs = timestampUs
        self.isKeyframe = isKeyframe
        self.payloadLength = payloadLength
    }

    /// Encodes the header into a 17-byte big-endian `Data` buffer.
    public func encode() -> Data {
        var data = Data(capacity: Self.encodedSize)
        var seqBE = sequenceNumber.bigEndian
        var tsBE = timestampUs.bigEndian
        var keyByte: UInt8 = isKeyframe ? 1 : 0
        var lenBE = payloadLength.bigEndian

        withUnsafeBytes(of: &seqBE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &tsBE) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &keyByte) { data.append(contentsOf: $0) }
        withUnsafeBytes(of: &lenBE) { data.append(contentsOf: $0) }
        return data
    }

    /// Decodes a 17-byte big-endian `CameraFramePacketHeader` from the start of `data`.
    public static func decode(from data: Data) -> CameraFramePacketHeader? {
        guard data.count >= Self.encodedSize else { return nil }
        let start = data.startIndex

        let seq = readBigEndian(UInt32.self, from: data, at: start)
        let ts = readBigEndian(UInt64.self, from: data, at: start + 4)
        let keyByte = data[start + 12]
        let len = readBigEndian(UInt32.self, from: data, at: start + 13)

        return CameraFramePacketHeader(
            sequenceNumber: seq,
            timestampUs: ts,
            isKeyframe: keyByte != 0,
            payloadLength: len
        )
    }

    private static func readBigEndian<T: FixedWidthInteger>(_ type: T.Type, from data: Data, at offset: Data.Index) -> T {
        let size = MemoryLayout<T>.size
        var value: T = 0
        _ = withUnsafeMutableBytes(of: &value) { dest in
            data.copyBytes(to: dest, from: offset..<(offset + size))
        }
        return T(bigEndian: value)
    }
}
