import Foundation

/// Transport mode currently used (or previously used) to reach an Android device.
public enum ConnectionMode: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case usb
    case localWiFi
    case tailscale
    case disconnected

    public var displayName: String {
        switch self {
        case .usb:
            return "USB"
        case .localWiFi:
            return "Local Wi-Fi"
        case .tailscale:
            return "Tailscale"
        case .disconnected:
            return "Disconnected"
        }
    }
}

/// Lifecycle state of a paired Android device connection.
public enum DeviceConnectionState: Sendable, Codable, Equatable, Hashable {
    case disconnected
    case discovering
    case connecting
    case connected(mode: ConnectionMode, target: String)
    case reconnecting(attempt: Int, nextRetryAt: Date)
    case rebootDetected(recoveryRequired: Bool)
    case debuggingDisabled(instructions: String)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self {
            return true
        }
        return false
    }

    public var activeTarget: String? {
        if case let .connected(_, target) = self {
            return target
        }
        return nil
    }

    public var statusDescription: String {
        switch self {
        case .disconnected:
            return "Disconnected"
        case .discovering:
            return "Discovering..."
        case .connecting:
            return "Connecting..."
        case let .connected(mode, target):
            return "Connected via \(mode.displayName) (\(target))"
        case let .reconnecting(attempt, _):
            return "Reconnecting (attempt \(attempt))..."
        case let .rebootDetected(recoveryRequired):
            return recoveryRequired
                ? "Device rebooted — wireless debugging recovery required"
                : "Device rebooted — reconnecting"
        case .debuggingDisabled:
            return "Wireless debugging is disabled on device"
        case let .error(message):
            return "Error: \(message)"
        }
    }
}

/// ADB authorization state reported by `adb devices` or `adb get-state`.
public enum ADBAuthState: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case authorized
    case unauthorized
    case offline
    case notFound
}

/// Lightweight descriptor for an ADB device entry returned by `adb devices -l`.
public struct ADBDeviceInfo: Sendable, Codable, Equatable, Hashable, Identifiable {
    public var id: String { serial }
    public let serial: String
    public let authState: ADBAuthState
    public let product: String?
    public let model: String?
    public let device: String?
    public let transportID: String?

    public var isWireless: Bool {
        serial.contains(":")
    }

    public init(
        serial: String,
        authState: ADBAuthState,
        product: String? = nil,
        model: String? = nil,
        device: String? = nil,
        transportID: String? = nil
    ) {
        self.serial = serial
        self.authState = authState
        self.product = product
        self.model = model
        self.device = device
        self.transportID = transportID
    }
}

/// Discovered mDNS ADB service entry reported by `adb mdns services`.
public struct ADBMdnsService: Sendable, Codable, Equatable, Hashable {
    public let serviceName: String
    public let serviceType: String
    public let host: String
    public let port: Int

    public var isTLSConnect: Bool { serviceType.contains("adb-tls-connect") }
    public var isTLSPairing: Bool { serviceType.contains("adb-tls-pairing") }

    public init(serviceName: String, serviceType: String, host: String, port: Int) {
        self.serviceName = serviceName
        self.serviceType = serviceType
        self.host = host
        self.port = port
    }
}

/// QR code payload for Android Wireless Debugging pairing (`WIFI:T:ADB;S:...;P:...;;`).
public struct ADBWirelessQRPayload: Sendable, Equatable {
    public let serviceName: String
    public let password: String

    public var qrString: String { "WIFI:T:ADB;S:\(serviceName);P:\(password);;" }

    public init(serviceName: String, password: String) {
        self.serviceName = serviceName
        self.password = password
    }

    public static func random(prefix: String = "studio") -> ADBWirelessQRPayload {
        let filteredPrefix = String(prefix.filter {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        })
        let safePrefix = filteredPrefix.isEmpty ? "studio" : filteredPrefix
        let shortHex = String(format: "%06x", UInt32.random(in: 0...0xFFFFFF))
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let password = String((0..<8).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
        return ADBWirelessQRPayload(
            serviceName: "\(safePrefix)-\(shortHex)",
            password: password
        )
    }
}

/// Hardware video codec used by `scrcpy`.
public enum VideoCodec: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case h264
    case h265

    public var displayName: String {
        switch self {
        case .h264:
            return "H.264"
        case .h265:
            return "H.265 (HEVC)"
        }
    }
}

/// One-click smoothness and bandwidth presets for `scrcpy`.
public enum PerformanceProfile: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case ultraSmooth
    case balanced
    case sharp
    case tailscaleSaver

    public var displayName: String {
        switch self {
        case .ultraSmooth:
            return "Ultra Smooth"
        case .balanced:
            return "Balanced"
        case .sharp:
            return "Sharp"
        case .tailscaleSaver:
            return "Tailscale Saver"
        }
    }
}

/// Stream mode used when launching `scrcpy`.
public enum StreamMode: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case mirror
    case audioOnly
    case camera

    public var displayName: String {
        switch self {
        case .mirror:
            return "Mirror"
        case .audioOnly:
            return "Audio Only"
        case .camera:
            return "Camera"
        }
    }
}

/// Input injection mode used by `scrcpy`.
public enum ScrcpyInputMode: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case sdk
    case uhid

    public var displayName: String {
        switch self {
        case .sdk: return "Standard (SDK)"
        case .uhid: return "Hardware (UHID)"
        }
    }
}

/// Recent call record queried from Android `content://call_log/calls`.
public struct CallLogEntry: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: String
    public let number: String
    public let name: String?
    public let callType: Int
    public let dateMs: Int64?

    public init(id: String, number: String, name: String? = nil, callType: Int = 1, dateMs: Int64? = nil) {
        self.id = id
        self.number = number
        self.name = name
        self.callType = callType
        self.dateMs = dateMs
    }
}

/// Contact phone entry queried from `content://com.android.contacts/data/phones`.
public struct AndroidContact: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let number: String

    public init(id: String, name: String, number: String) {
        self.id = id
        self.name = name
        self.number = number
    }
}

/// Telephony call state reported by `dumpsys telephony.registry`.
public enum IncomingCallState: Sendable, Equatable, Hashable {
    case idle
    case ringing(number: String?)
    case offhook
}

/// Lifecycle status of a queued/scheduled outbound call.
public enum ScheduledCallStatus: Sendable, Codable, Equatable, Hashable {
    case pending
    case waitingForTime
    case dialing
    case inCall
    case completed
    case failed(String)
    case cancelled

    public var displayName: String {
        switch self {
        case .pending: return "Queued"
        case .waitingForTime: return "Scheduled"
        case .dialing: return "Dialing"
        case .inCall: return "In Call"
        case .completed: return "Done"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

/// Outbound call item in the automated call queue.
public struct ScheduledCallItem: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var phoneNumber: String
    public var label: String?
    public var scheduledAt: Date?
    public var status: ScheduledCallStatus

    public init(
        id: UUID = UUID(),
        phoneNumber: String,
        label: String? = nil,
        scheduledAt: Date? = nil,
        status: ScheduledCallStatus = .pending
    ) {
        self.id = id
        self.phoneNumber = phoneNumber
        self.label = label
        self.scheduledAt = scheduledAt
        self.status = status
    }
}

/// Android audio capture source passed to `scrcpy --audio-source=...`.
public enum ScrcpyAudioSource: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case output = "output"
    case playback = "playback"
    case mic = "mic"
    case micUnprocessed = "mic-unprocessed"
    case micCamcorder = "mic-camcorder"
    case micVoiceRecognition = "mic-voice-recognition"
    case micVoiceCommunication = "mic-voice-communication"
    case voiceCall = "voice-call"
    case voiceCallUplink = "voice-call-uplink"
    case voiceCallDownlink = "voice-call-downlink"
    case voicePerformance = "voice-performance"

    public var displayName: String {
        switch self {
        case .output:
            return "Device Output"
        case .playback:
            return "App Playback"
        case .mic:
            return "Phone Mic"
        case .micUnprocessed:
            return "Phone Mic (Raw)"
        case .micCamcorder:
            return "Phone Mic (Camcorder)"
        case .micVoiceRecognition:
            return "Phone Mic (Voice Rec)"
        case .micVoiceCommunication:
            return "Phone Mic (Comms)"
        case .voiceCall:
            return "Voice Call"
        case .voiceCallUplink:
            return "Voice Call (Uplink)"
        case .voiceCallDownlink:
            return "Voice Call (Downlink)"
        case .voicePerformance:
            return "Voice Performance"
        }
    }
}

/// Audio codec used by `scrcpy` audio forwarding.
public enum ScrcpyAudioCodec: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case opus
    case aac
    case flac
    case raw

    public var displayName: String {
        switch self {
        case .opus: return "Opus"
        case .aac: return "AAC"
        case .flac: return "FLAC"
        case .raw: return "Raw PCM"
        }
    }
}

/// CoreAudio device descriptor on macOS for audio routing selection.
public struct MacAudioDevice: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let isInput: Bool
    public let isOutput: Bool
    public let isDefault: Bool

    public init(
        id: String,
        name: String,
        isInput: Bool,
        isOutput: Bool,
        isDefault: Bool
    ) {
        self.id = id
        self.name = name
        self.isInput = isInput
        self.isOutput = isOutput
        self.isDefault = isDefault
    }
}

/// Standard Android `KEYCODE_*` values for `adb shell input keyevent`.
public enum AndroidKeyEvent: Int, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case power = 26
    case wakeUp = 224
    case sleep = 223
    case volumeUp = 24
    case volumeDown = 25
    case volumeMute = 164
    case back = 4
    case home = 3
    case appSwitch = 187

    public var displayName: String {
        switch self {
        case .power:
            return "Power"
        case .wakeUp:
            return "Wake Up"
        case .sleep:
            return "Sleep"
        case .volumeUp:
            return "Volume Up"
        case .volumeDown:
            return "Volume Down"
        case .volumeMute:
            return "Mute"
        case .back:
            return "Back"
        case .home:
            return "Home"
        case .appSwitch:
            return "App Switch"
        }
    }
}

/// Per-device scrcpy display, input, and audio preferences.
public struct DisplayPreferences: Sendable, Codable, Equatable, Hashable {
    public var maxSize: Int?
    public var maxFPS: Int
    public var videoBitRateMbps: Int
    public var videoCodec: VideoCodec
    public var lowLatencyMode: Bool
    public var alwaysOnTop: Bool
    public var virtualDisplayEnabled: Bool
    public var hidInputMode: ScrcpyInputMode
    public var gamepadEnabled: Bool
    public var stayAwake: Bool
    public var turnScreenOff: Bool
    public var showTouches: Bool
    public var clipboardSync: Bool
    public var keyboardInput: Bool
    public var mouseInput: Bool
    public var audioEnabled: Bool
    public var streamMode: StreamMode
    public var notificationMirroring: Bool
    public var audioSource: ScrcpyAudioSource
    public var audioCodec: ScrcpyAudioCodec
    public var audioBitRateKbps: Int
    public var audioBufferMs: Int
    public var audioDup: Bool
    public var preferredMacOutputUID: String?
    public var preferredMacInputUID: String?

    public static let `default` = DisplayPreferences()

    public init(
        maxSize: Int? = 1600,
        maxFPS: Int = 60,
        videoBitRateMbps: Int = 6,
        videoCodec: VideoCodec = .h265,
        lowLatencyMode: Bool = true,
        alwaysOnTop: Bool = false,
        virtualDisplayEnabled: Bool = false,
        hidInputMode: ScrcpyInputMode = .sdk,
        gamepadEnabled: Bool = false,
        stayAwake: Bool = true,
        turnScreenOff: Bool = false,
        showTouches: Bool = false,
        clipboardSync: Bool = true,
        keyboardInput: Bool = true,
        mouseInput: Bool = true,
        audioEnabled: Bool = true,
        streamMode: StreamMode = .mirror,
        notificationMirroring: Bool = false,
        audioSource: ScrcpyAudioSource = .output,
        audioCodec: ScrcpyAudioCodec = .opus,
        audioBitRateKbps: Int = 128,
        audioBufferMs: Int = 120,
        audioDup: Bool = false,
        preferredMacOutputUID: String? = nil,
        preferredMacInputUID: String? = nil
    ) {
        self.maxSize = maxSize
        self.maxFPS = maxFPS
        self.videoBitRateMbps = videoBitRateMbps
        self.videoCodec = videoCodec
        self.lowLatencyMode = lowLatencyMode
        self.alwaysOnTop = alwaysOnTop
        self.virtualDisplayEnabled = virtualDisplayEnabled
        self.hidInputMode = hidInputMode
        self.gamepadEnabled = gamepadEnabled
        self.stayAwake = stayAwake
        self.turnScreenOff = turnScreenOff
        self.showTouches = showTouches
        self.clipboardSync = clipboardSync
        self.keyboardInput = keyboardInput
        self.mouseInput = mouseInput
        self.audioEnabled = audioEnabled
        self.streamMode = streamMode
        self.notificationMirroring = notificationMirroring
        self.audioSource = audioSource
        self.audioCodec = audioCodec
        self.audioBitRateKbps = audioBitRateKbps
        self.audioBufferMs = audioBufferMs
        self.audioDup = audioDup
        self.preferredMacOutputUID = preferredMacOutputUID
        self.preferredMacInputUID = preferredMacInputUID
    }

    public mutating func apply(profile: PerformanceProfile) {
        lowLatencyMode = true
        switch profile {
        case .ultraSmooth:
            maxSize = 1280
            maxFPS = 90
            videoBitRateMbps = 6
            videoCodec = .h265
        case .balanced:
            maxSize = 1600
            maxFPS = 60
            videoBitRateMbps = 8
            videoCodec = .h265
        case .sharp:
            maxSize = 1920
            maxFPS = 60
            videoBitRateMbps = 14
            videoCodec = .h264
        case .tailscaleSaver:
            maxSize = 1080
            maxFPS = 60
            videoBitRateMbps = 3
            videoCodec = .h264
            audioBitRateKbps = 64
            audioBufferMs = 120
        }
    }

    private enum CodingKeys: String, CodingKey {
        case maxSize, maxFPS, videoBitRateMbps, videoCodec, lowLatencyMode, alwaysOnTop
        case virtualDisplayEnabled, hidInputMode, gamepadEnabled
        case stayAwake, turnScreenOff, showTouches, clipboardSync
        case keyboardInput, mouseInput, audioEnabled, streamMode, notificationMirroring
        case audioSource, audioCodec, audioBitRateKbps, audioBufferMs, audioDup
        case preferredMacOutputUID, preferredMacInputUID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.maxSize = try c.decodeIfPresent(Int.self, forKey: .maxSize)
        self.maxFPS = try c.decodeIfPresent(Int.self, forKey: .maxFPS) ?? 60
        self.videoBitRateMbps = try c.decodeIfPresent(Int.self, forKey: .videoBitRateMbps) ?? 6
        self.videoCodec = try c.decodeIfPresent(VideoCodec.self, forKey: .videoCodec) ?? .h265
        self.lowLatencyMode = try c.decodeIfPresent(Bool.self, forKey: .lowLatencyMode) ?? true
        self.alwaysOnTop = try c.decodeIfPresent(Bool.self, forKey: .alwaysOnTop) ?? false
        self.virtualDisplayEnabled = try c.decodeIfPresent(Bool.self, forKey: .virtualDisplayEnabled) ?? false
        self.hidInputMode = try c.decodeIfPresent(ScrcpyInputMode.self, forKey: .hidInputMode) ?? .sdk
        self.gamepadEnabled = try c.decodeIfPresent(Bool.self, forKey: .gamepadEnabled) ?? false
        self.stayAwake = try c.decodeIfPresent(Bool.self, forKey: .stayAwake) ?? true
        self.turnScreenOff = try c.decodeIfPresent(Bool.self, forKey: .turnScreenOff) ?? false
        self.showTouches = try c.decodeIfPresent(Bool.self, forKey: .showTouches) ?? false
        self.clipboardSync = try c.decodeIfPresent(Bool.self, forKey: .clipboardSync) ?? true
        self.keyboardInput = try c.decodeIfPresent(Bool.self, forKey: .keyboardInput) ?? true
        self.mouseInput = try c.decodeIfPresent(Bool.self, forKey: .mouseInput) ?? true
        self.audioEnabled = try c.decodeIfPresent(Bool.self, forKey: .audioEnabled) ?? true
        self.streamMode = try c.decodeIfPresent(StreamMode.self, forKey: .streamMode) ?? .mirror
        self.notificationMirroring = try c.decodeIfPresent(Bool.self, forKey: .notificationMirroring) ?? false
        self.audioSource = try c.decodeIfPresent(ScrcpyAudioSource.self, forKey: .audioSource) ?? .output
        self.audioCodec = try c.decodeIfPresent(ScrcpyAudioCodec.self, forKey: .audioCodec) ?? .opus
        self.audioBitRateKbps = try c.decodeIfPresent(Int.self, forKey: .audioBitRateKbps) ?? 128
        self.audioBufferMs = try c.decodeIfPresent(Int.self, forKey: .audioBufferMs) ?? 120
        self.audioDup = try c.decodeIfPresent(Bool.self, forKey: .audioDup) ?? false
        self.preferredMacOutputUID = try c.decodeIfPresent(String.self, forKey: .preferredMacOutputUID)
        self.preferredMacInputUID = try c.decodeIfPresent(String.self, forKey: .preferredMacInputUID)
    }
}

/// Notification mirrored from an Android device via `dumpsys notification`.
public struct AndroidNotification: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: String
    public let packageName: String
    public let title: String
    public let text: String
    public let postTime: Date?

    public init(
        id: String,
        packageName: String,
        title: String,
        text: String,
        postTime: Date? = nil
    ) {
        self.id = id
        self.packageName = packageName
        self.title = title
        self.text = text
        self.postTime = postTime
    }
}

/// User-pinned Android app shortcut for one-click launch from TailDroid.
public struct PinnedApp: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var name: String
    public var packageName: String

    public init(
        id: UUID = UUID(),
        name: String,
        packageName: String
    ) {
        self.id = id
        self.name = name
        self.packageName = packageName
    }
}

/// Persisted configuration for a paired Android device.
public struct PairedDevice: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public var serial: String
    public var hardwareSerial: String?
    public var name: String
    public var model: String
    public var tailscaleHostname: String?
    public var tailscaleIP: String?
    public var localWiFiIP: String?
    public var adbPort: Int
    public var isPaired: Bool
    public var autoConnect: Bool
    public var pairedAt: Date
    public var lastConnectedAt: Date?
    public var lastBootID: String?
    public var preferences: DisplayPreferences
    public var pinnedApps: [PinnedApp]

    public init(
        id: UUID = UUID(),
        serial: String,
        hardwareSerial: String? = nil,
        name: String,
        model: String,
        tailscaleHostname: String? = nil,
        tailscaleIP: String? = nil,
        localWiFiIP: String? = nil,
        adbPort: Int = 5555,
        isPaired: Bool = false,
        autoConnect: Bool = true,
        pairedAt: Date = Date(),
        lastConnectedAt: Date? = nil,
        lastBootID: String? = nil,
        preferences: DisplayPreferences = .default,
        pinnedApps: [PinnedApp] = []
    ) {
        self.id = id
        self.serial = serial
        self.hardwareSerial = hardwareSerial
        self.name = name
        self.model = model
        self.tailscaleHostname = tailscaleHostname
        self.tailscaleIP = tailscaleIP
        self.localWiFiIP = localWiFiIP
        self.adbPort = adbPort
        self.isPaired = isPaired
        self.autoConnect = autoConnect
        self.pairedAt = pairedAt
        self.lastConnectedAt = lastConnectedAt
        self.lastBootID = lastBootID
        self.preferences = preferences
        self.pinnedApps = pinnedApps
    }

    private enum CodingKeys: String, CodingKey {
        case id, serial, hardwareSerial, name, model
        case tailscaleHostname, tailscaleIP, localWiFiIP, adbPort
        case isPaired, autoConnect, pairedAt, lastConnectedAt, lastBootID
        case preferences, pinnedApps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.serial = try c.decode(String.self, forKey: .serial)
        self.hardwareSerial = try c.decodeIfPresent(String.self, forKey: .hardwareSerial)
        self.name = try c.decode(String.self, forKey: .name)
        self.model = try c.decode(String.self, forKey: .model)
        self.tailscaleHostname = try c.decodeIfPresent(String.self, forKey: .tailscaleHostname)
        self.tailscaleIP = try c.decodeIfPresent(String.self, forKey: .tailscaleIP)
        self.localWiFiIP = try c.decodeIfPresent(String.self, forKey: .localWiFiIP)
        self.adbPort = try c.decodeIfPresent(Int.self, forKey: .adbPort) ?? 5555
        self.isPaired = try c.decodeIfPresent(Bool.self, forKey: .isPaired) ?? false
        self.autoConnect = try c.decodeIfPresent(Bool.self, forKey: .autoConnect) ?? true
        self.pairedAt = try c.decodeIfPresent(Date.self, forKey: .pairedAt) ?? Date()
        self.lastConnectedAt = try c.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
        self.lastBootID = try c.decodeIfPresent(String.self, forKey: .lastBootID)
        self.preferences = try c.decodeIfPresent(DisplayPreferences.self, forKey: .preferences) ?? .default
        self.pinnedApps = try c.decodeIfPresent([PinnedApp].self, forKey: .pinnedApps) ?? []
    }
}

/// Tailscale transport path type between the Mac and a peer.
public enum TailscalePathType: Sendable, Codable, Equatable, Hashable {
    case direct(endpoint: String)
    case derpRelay(region: String)
    case unknown

    public var displayName: String {
        switch self {
        case .direct:
            return "Direct P2P"
        case let .derpRelay(region):
            return "Relay (\(region))"
        case .unknown:
            return "Tailscale"
        }
    }

    public var isRelayed: Bool {
        if case .derpRelay = self {
            return true
        }
        return false
    }
}

/// Detailed result from `tailscale ping` including RTT and path type.
public struct TailscalePingResult: Sendable, Codable, Equatable, Hashable {
    public let rttMs: Double
    public let pathType: TailscalePathType

    public init(rttMs: Double, pathType: TailscalePathType) {
        self.rttMs = rttMs
        self.pathType = pathType
    }
}

/// Battery and thermal telemetry reported by `dumpsys battery`.
public struct DeviceBatteryInfo: Sendable, Codable, Equatable, Hashable {
    public let level: Int
    public let isCharging: Bool
    public let temperatureC: Double?

    public var isOverheating: Bool {
        (temperatureC ?? 0) >= 42.0
    }

    public init(level: Int, isCharging: Bool, temperatureC: Double? = nil) {
        self.level = level
        self.isCharging = isCharging
        self.temperatureC = temperatureC
    }
}

/// A Tailscale peer node parsed from `tailscale status --json`.
public struct TailscalePeer: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let id: String
    public let hostName: String
    public let dnsName: String
    public let tailscaleIPs: [String]
    public let online: Bool
    public let os: String?
    public let curAddr: String?
    public let relay: String?

    public init(
        id: String,
        hostName: String,
        dnsName: String,
        tailscaleIPs: [String],
        online: Bool,
        os: String? = nil,
        curAddr: String? = nil,
        relay: String? = nil
    ) {
        self.id = id
        self.hostName = hostName
        self.dnsName = dnsName
        self.tailscaleIPs = tailscaleIPs
        self.online = online
        self.os = os
        self.curAddr = curAddr
        self.relay = relay
    }
}

/// Snapshot of the local Tailscale daemon state and visible peers.
public struct TailscaleStatus: Sendable, Codable, Equatable, Hashable {
    public let backendState: String
    public let selfPeer: TailscalePeer?
    public let peers: [TailscalePeer]

    public var isRunning: Bool {
        backendState == "Running"
    }

    public init(
        backendState: String,
        selfPeer: TailscalePeer? = nil,
        peers: [TailscalePeer] = []
    ) {
        self.backendState = backendState
        self.selfPeer = selfPeer
        self.peers = peers
    }
}

/// Point-in-time diagnostic telemetry for a paired device.
public struct DiagnosticSnapshot: Sendable, Codable, Equatable, Hashable {
    public let deviceID: UUID
    public let mode: ConnectionMode
    public let tailscaleOnline: Bool
    public let tailscaleLatencyMs: Double?
    public let adbReachable: Bool
    public let scrcpyRunning: Bool
    public let scrcpyPID: Int32?
    public let lastHealthCheck: Date
    public let lastError: String?
    public let reconnectAttempts: Int
    public let uptimeSeconds: TimeInterval?
    public let tailscalePath: TailscalePathType?
    public let battery: DeviceBatteryInfo?

    public init(
        deviceID: UUID,
        mode: ConnectionMode,
        tailscaleOnline: Bool,
        tailscaleLatencyMs: Double? = nil,
        adbReachable: Bool,
        scrcpyRunning: Bool,
        scrcpyPID: Int32? = nil,
        lastHealthCheck: Date = Date(),
        lastError: String? = nil,
        reconnectAttempts: Int = 0,
        uptimeSeconds: TimeInterval? = nil,
        tailscalePath: TailscalePathType? = nil,
        battery: DeviceBatteryInfo? = nil
    ) {
        self.deviceID = deviceID
        self.mode = mode
        self.tailscaleOnline = tailscaleOnline
        self.tailscaleLatencyMs = tailscaleLatencyMs
        self.adbReachable = adbReachable
        self.scrcpyRunning = scrcpyRunning
        self.scrcpyPID = scrcpyPID
        self.lastHealthCheck = lastHealthCheck
        self.lastError = lastError
        self.reconnectAttempts = reconnectAttempts
        self.uptimeSeconds = uptimeSeconds
        self.tailscalePath = tailscalePath
        self.battery = battery
    }
}

/// Guided onboarding steps for pairing an Android device over USB -> Wireless ADB -> Tailscale.
public enum SetupWizardStep: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case detectUSB
    case verifyAuthorization
    case verifyTailscale
    case wirelessPairing
    case configureWirelessADB
    case saveConfiguration
    case verifyScrcpy
    case verifyWirelessWithoutUSB
    case complete
}

/// Domain errors surfaced across TailDroid services, engine, and UI.
public enum TailDroidError: Error, LocalizedError, Equatable, Sendable, Codable, Hashable {
    case toolNotFound(name: String, searchedPaths: [String])
    case processTimedOut(executable: String, timeout: TimeInterval)
    case processFailed(executable: String, exitCode: Int32, stderr: String)
    case adbNotAvailable
    case adbUnauthorized(serial: String)
    case adbDeviceOffline(serial: String)
    case adbDeviceNotFound(target: String)
    case adbPairingFailed(reason: String)
    case adbConnectionFailed(target: String, reason: String)
    case adbCommandFailed(command: String, stderr: String)
    case tailscaleNotRunning(state: String)
    case tailscalePeerNotFound(query: String)
    case tailscalePeerOffline(hostname: String)
    case tailscalePingFailed(ip: String, reason: String)
    case scrcpyLaunchFailed(reason: String)
    case scrcpyAlreadyRunning(target: String, pid: Int32)
    case scrcpyNotRunning(target: String)
    case deviceRebootDetected(serial: String)
    case wirelessDebuggingDisabled(instructions: String)
    case storageReadFailed(reason: String)
    case storageWriteFailed(reason: String)
    case deviceNotFound(id: UUID)
    case invalidInput(field: String, reason: String)
    case networkUnavailable
    case cancelled
    case unknown(String)

    public var errorDescription: String? {
        switch self {
        case let .toolNotFound(name, searchedPaths):
            return "Required tool '\(name)' was not found. Searched: \(searchedPaths.joined(separator: ", "))."
        case let .processTimedOut(executable, timeout):
            return "Process '\(executable)' timed out after \(Int(timeout))s."
        case let .processFailed(executable, exitCode, stderr):
            let detail = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return detail.isEmpty
                ? "Process '\(executable)' exited with status \(exitCode)."
                : "Process '\(executable)' exited with status \(exitCode): \(detail)"
        case .adbNotAvailable:
            return "ADB server is not available."
        case let .adbUnauthorized(serial):
            return "ADB device '\(serial)' is unauthorized. Accept the USB/wireless debugging prompt on your phone."
        case let .adbDeviceOffline(serial):
            return "ADB device '\(serial)' is offline."
        case let .adbDeviceNotFound(target):
            return "ADB target '\(target)' was not found."
        case let .adbPairingFailed(reason):
            return "ADB wireless pairing failed: \(reason)"
        case let .adbConnectionFailed(target, reason):
            return "Failed to connect to ADB target '\(target)': \(reason)"
        case let .adbCommandFailed(command, stderr):
            return "ADB command '\(command)' failed: \(stderr)"
        case let .tailscaleNotRunning(state):
            return "Tailscale is not running (state: \(state))."
        case let .tailscalePeerNotFound(query):
            return "No Tailscale peer found matching '\(query)'."
        case let .tailscalePeerOffline(hostname):
            return "Tailscale peer '\(hostname)' is currently offline."
        case let .tailscalePingFailed(ip, reason):
            return "Tailscale ping to \(ip) failed: \(reason)"
        case let .scrcpyLaunchFailed(reason):
            return "Failed to launch scrcpy: \(reason)"
        case let .scrcpyAlreadyRunning(target, pid):
            return "scrcpy is already running for '\(target)' (PID \(pid))."
        case let .scrcpyNotRunning(target):
            return "scrcpy is not running for '\(target)'."
        case let .deviceRebootDetected(serial):
            return "Device '\(serial)' rebooted; wireless ADB recovery may be required."
        case let .wirelessDebuggingDisabled(instructions):
            return "Wireless debugging is disabled. \(instructions)"
        case let .storageReadFailed(reason):
            return "Failed to read device configuration: \(reason)"
        case let .storageWriteFailed(reason):
            return "Failed to save device configuration: \(reason)"
        case let .deviceNotFound(id):
            return "Device with ID \(id.uuidString) was not found."
        case let .invalidInput(field, reason):
            return "Invalid \(field): \(reason)"
        case .networkUnavailable:
            return "Network connection is unavailable."
        case .cancelled:
            return "Operation was cancelled."
        case let .unknown(message):
            return message
        }
    }
}
