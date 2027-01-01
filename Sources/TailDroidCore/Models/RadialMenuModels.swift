import Foundation

// MARK: - Context Requirements & Snapshot

/// Runtime context condition required for a radial menu segment to be active or highlighted.
public enum RadialContextRequirement: String, Codable, Sendable, CaseIterable, Identifiable {
    case always
    case connected
    case disconnected
    case mirroringActive
    case callActive
    case bubbleActive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .always:
            return "Always"
        case .connected:
            return "Device Connected"
        case .disconnected:
            return "Device Disconnected"
        case .mirroringActive:
            return "Mirroring Active"
        case .callActive:
            return "Call Active"
        case .bubbleActive:
            return "App Bubble Active"
        }
    }

    /// Evaluates whether the requirement is satisfied by the given runtime snapshot.
    public func isSatisfied(by snapshot: RadialContextSnapshot) -> Bool {
        switch self {
        case .always:
            return true
        case .connected:
            return snapshot.isConnected
        case .disconnected:
            return !snapshot.isConnected
        case .mirroringActive:
            return snapshot.isMirroringActive
        case .callActive:
            return snapshot.isCallActive || snapshot.isRinging
        case .bubbleActive:
            return snapshot.isBubbleActive
        }
    }
}

/// Point-in-time snapshot of TailDroid's connection, mirroring, call, and bubble state.
public struct RadialContextSnapshot: Sendable, Equatable {
    public var isConnected: Bool
    public var isMirroringActive: Bool
    public var isCallActive: Bool
    public var isRinging: Bool
    public var isBubbleActive: Bool
    public var activeDeviceID: UUID?
    public var activeDeviceName: String?

    public static let empty = RadialContextSnapshot()

    public init(
        isConnected: Bool = false,
        isMirroringActive: Bool = false,
        isCallActive: Bool = false,
        isRinging: Bool = false,
        isBubbleActive: Bool = false,
        activeDeviceID: UUID? = nil,
        activeDeviceName: String? = nil
    ) {
        self.isConnected = isConnected
        self.isMirroringActive = isMirroringActive
        self.isCallActive = isCallActive
        self.isRinging = isRinging
        self.isBubbleActive = isBubbleActive
        self.activeDeviceID = activeDeviceID
        self.activeDeviceName = activeDeviceName
    }
}

// MARK: - Actions

/// Action executed when a radial menu segment is triggered.
public enum RadialActionType: Codable, Sendable, Equatable, Hashable {
    // Device Control
    case home
    case back
    case recents
    case lockScreen
    case wakeDevice
    case powerMenu
    case rotateScreen
    case refreshConnection
    case openScreen
    case closeScreen

    // Communication
    case openDialer
    case makeCall(number: String)
    case answerCall
    case endCall
    case toggleMacMic
    case audioRouting

    // Applications
    case launchApp(packageName: String)
    case launchBubble(packageName: String)
    case switchApps
    case openTools

    // Media
    case volumeUp
    case volumeDown
    case volumeMute
    case screenshot
    case screenRecord
    case mediaPlayPause
    case mediaNext
    case mediaPrev

    // Connectivity
    case toggleWifiSettings
    case toggleBluetoothSettings
    case networkStatus
    case tailscaleStatus
    case wakeCompanionADB
    case urlHandoff
    case pushClipboard
    case pullClipboard

    // Custom
    case runMacro(macroID: UUID)
    case customADBCommand(command: String, requiresConfirmation: Bool)
    case openMacApp(target: String)
    case shellScript(script: String, requiresConfirmation: Bool)
    case none

    /// Human-readable title for menus, editors, and confirmation prompts.
    public var displayName: String {
        switch self {
        case .home:
            return "Home"
        case .back:
            return "Back"
        case .recents:
            return "Recents"
        case .lockScreen:
            return "Lock Screen"
        case .wakeDevice:
            return "Wake Device"
        case .powerMenu:
            return "Power Menu"
        case .rotateScreen:
            return "Rotate Screen"
        case .refreshConnection:
            return "Refresh Connection"
        case .openScreen:
            return "Open Screen"
        case .closeScreen:
            return "Close Screen"
        case .openDialer:
            return "Open Dialer"
        case .makeCall(let number):
            return number.isEmpty ? "Make Call" : "Call \(number)"
        case .answerCall:
            return "Answer Call"
        case .endCall:
            return "End Call"
        case .toggleMacMic:
            return "Toggle Mac Mic"
        case .audioRouting:
            return "Audio Routing"
        case .launchApp(let packageName):
            return "Launch \(packageName)"
        case .launchBubble(let packageName):
            return "Bubble \(packageName)"
        case .switchApps:
            return "Switch Apps"
        case .openTools:
            return "Open Tools"
        case .volumeUp:
            return "Volume Up"
        case .volumeDown:
            return "Volume Down"
        case .volumeMute:
            return "Mute Volume"
        case .screenshot:
            return "Screenshot"
        case .screenRecord:
            return "Screen Record"
        case .mediaPlayPause:
            return "Play / Pause"
        case .mediaNext:
            return "Next Track"
        case .mediaPrev:
            return "Previous Track"
        case .toggleWifiSettings:
            return "Wi-Fi Settings"
        case .toggleBluetoothSettings:
            return "Bluetooth Settings"
        case .networkStatus:
            return "Network Status"
        case .tailscaleStatus:
            return "Tailscale Status"
        case .wakeCompanionADB:
            return "Wake Companion ADB"
        case .urlHandoff:
            return "URL Handoff"
        case .pushClipboard:
            return "Push Clipboard"
        case .pullClipboard:
            return "Pull Clipboard"
        case .runMacro:
            return "Run Macro"
        case .customADBCommand(let command, _):
            return command.isEmpty ? "Custom ADB Command" : "ADB: \(command)"
        case .openMacApp(let target):
            return target.isEmpty ? "Open Mac App" : "Open \(target)"
        case .shellScript:
            return "Shell Script"
        case .none:
            return "None"
        }
    }

    /// Indicates whether invoking this action can disrupt state or requires user confirmation.
    public var isDestructive: Bool {
        switch self {
        case .powerMenu, .endCall:
            return true
        case .customADBCommand(_, let requiresConfirmation):
            return requiresConfirmation
        case .shellScript(_, let requiresConfirmation):
            return requiresConfirmation
        default:
            return false
        }
    }
}

// MARK: - Segments

/// Single wedge or submenu hub inside a radial menu ring.
public struct RadialSegment: Identifiable, Codable, Sendable, Equatable, Hashable {
    public static let weightRange: ClosedRange<Double> = 0.25...4.0

    public var id: UUID
    public var label: String
    public var sfSymbol: String
    public var action: RadialActionType
    public var submenu: [RadialSegment]?
    public var weight: Double {
        didSet { weight = Self.clampWeight(weight) }
    }
    public var ringIndex: Int {
        didSet { ringIndex = Self.clampRingIndex(ringIndex) }
    }
    public var isSeparator: Bool
    public var isEnabled: Bool
    public var requiredContext: RadialContextRequirement

    public var hasSubmenu: Bool {
        !(submenu?.isEmpty ?? true)
    }

    public init(
        id: UUID = UUID(),
        label: String,
        sfSymbol: String,
        action: RadialActionType = .none,
        submenu: [RadialSegment]? = nil,
        weight: Double = 1.0,
        ringIndex: Int = 0,
        isSeparator: Bool = false,
        isEnabled: Bool = true,
        requiredContext: RadialContextRequirement = .always
    ) {
        self.id = id
        self.label = label
        self.sfSymbol = sfSymbol
        self.action = action
        self.submenu = submenu
        self.weight = Self.clampWeight(weight)
        self.ringIndex = Self.clampRingIndex(ringIndex)
        self.isSeparator = isSeparator
        self.isEnabled = isEnabled
        self.requiredContext = requiredContext
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.label = try container.decode(String.self, forKey: .label)
        self.sfSymbol = try container.decodeIfPresent(String.self, forKey: .sfSymbol) ?? "circle"
        self.action = try container.decodeIfPresent(RadialActionType.self, forKey: .action) ?? .none
        self.submenu = try container.decodeIfPresent([RadialSegment].self, forKey: .submenu)
        let rawWeight = try container.decodeIfPresent(Double.self, forKey: .weight) ?? 1.0
        self.weight = Self.clampWeight(rawWeight)
        let rawRing = try container.decodeIfPresent(Int.self, forKey: .ringIndex) ?? 0
        self.ringIndex = Self.clampRingIndex(rawRing)
        self.isSeparator = try container.decodeIfPresent(Bool.self, forKey: .isSeparator) ?? false
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.requiredContext = try container.decodeIfPresent(RadialContextRequirement.self, forKey: .requiredContext) ?? .always
    }

    private static func clampWeight(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(max(value, weightRange.lowerBound), weightRange.upperBound)
    }

    private static func clampRingIndex(_ value: Int) -> Int {
        min(max(value, 0), 1)
    }
}

// MARK: - Positioning & Appearance

/// Placement strategy for presenting the radial menu on screen.
public enum RadialMenuPositionMode: Codable, Sendable, Equatable, Hashable {
    case mouseCursor
    case mirrorWindowCenter
    case screenCenter
    case customPoint(x: Double, y: Double)
    case floatingLauncher

    public var displayName: String {
        switch self {
        case .mouseCursor:
            return "Mouse Cursor"
        case .mirrorWindowCenter:
            return "Mirror Window Center"
        case .screenCenter:
            return "Screen Center"
        case .customPoint:
            return "Custom Point"
        case .floatingLauncher:
            return "Floating Launcher"
        }
    }
}

/// Visual theme for the radial menu surface and highlights.
public enum RadialTheme: String, Codable, Sendable, CaseIterable, Identifiable {
    case macosGlass
    case obsidianTeal
    case graphite

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .macosGlass:
            return "macOS Glass"
        case .obsidianTeal:
            return "Obsidian Teal"
        case .graphite:
            return "Graphite"
        }
    }
}

/// Geometry, translucency, animation timing, and theme configuration for a radial menu.
public struct RadialMenuAppearance: Codable, Sendable, Equatable, Hashable {
    public static let outerRadiusRange: ClosedRange<Double> = 100...260
    public static let innerRadiusRange: ClosedRange<Double> = 28...90
    public static let opacityRange: ClosedRange<Double> = 0.4...1.0
    public static let animationSpeedRange: ClosedRange<Double> = 0.4...2.0

    public var outerRadius: Double {
        didSet { outerRadius = Self.clamp(outerRadius, to: Self.outerRadiusRange, fallback: 155) }
    }
    public var innerRadius: Double {
        didSet { innerRadius = Self.clamp(innerRadius, to: Self.innerRadiusRange, fallback: 44) }
    }
    public var opacity: Double {
        didSet { opacity = Self.clamp(opacity, to: Self.opacityRange, fallback: 0.92) }
    }
    public var animationSpeed: Double {
        didSet { animationSpeed = Self.clamp(animationSpeed, to: Self.animationSpeedRange, fallback: 1.0) }
    }
    public var theme: RadialTheme

    public init(
        outerRadius: Double = 155,
        innerRadius: Double = 44,
        opacity: Double = 0.92,
        animationSpeed: Double = 1.0,
        theme: RadialTheme = .macosGlass
    ) {
        self.outerRadius = Self.clamp(outerRadius, to: Self.outerRadiusRange, fallback: 155)
        self.innerRadius = Self.clamp(innerRadius, to: Self.innerRadiusRange, fallback: 44)
        self.opacity = Self.clamp(opacity, to: Self.opacityRange, fallback: 0.92)
        self.animationSpeed = Self.clamp(animationSpeed, to: Self.animationSpeedRange, fallback: 1.0)
        self.theme = theme
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawOuter = try container.decodeIfPresent(Double.self, forKey: .outerRadius) ?? 155
        let rawInner = try container.decodeIfPresent(Double.self, forKey: .innerRadius) ?? 44
        let rawOpacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.92
        let rawSpeed = try container.decodeIfPresent(Double.self, forKey: .animationSpeed) ?? 1.0
        self.outerRadius = Self.clamp(rawOuter, to: Self.outerRadiusRange, fallback: 155)
        self.innerRadius = Self.clamp(rawInner, to: Self.innerRadiusRange, fallback: 44)
        self.opacity = Self.clamp(rawOpacity, to: Self.opacityRange, fallback: 0.92)
        self.animationSpeed = Self.clamp(rawSpeed, to: Self.animationSpeedRange, fallback: 1.0)
        self.theme = try container.decodeIfPresent(RadialTheme.self, forKey: .theme) ?? .macosGlass
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

// MARK: - Menu Definition

/// Complete definition of a configurable radial menu, optionally scoped to a specific device.
public struct RadialMenuDefinition: Identifiable, Codable, Sendable, Equatable, Hashable {
    public static let currentVersion: Int = 1
    public static let defaultMenuID = UUID(uuidString: "A7B2C3D4-E5F6-4789-ABCD-0123456789AB")!

    public var id: UUID
    public var name: String
    public var hotkeyLabel: String
    public var positionMode: RadialMenuPositionMode
    public var appearance: RadialMenuAppearance
    public var segments: [RadialSegment]
    public var deviceID: UUID?
    public var version: Int

    public init(
        id: UUID = UUID(),
        name: String,
        hotkeyLabel: String = "⌥Space",
        positionMode: RadialMenuPositionMode = .mouseCursor,
        appearance: RadialMenuAppearance = RadialMenuAppearance(),
        segments: [RadialSegment],
        deviceID: UUID? = nil,
        version: Int = RadialMenuDefinition.currentVersion
    ) {
        self.id = id
        self.name = name
        self.hotkeyLabel = hotkeyLabel
        self.positionMode = positionMode
        self.appearance = appearance
        self.segments = segments
        self.deviceID = deviceID
        self.version = version
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decode(String.self, forKey: .name)
        self.hotkeyLabel = try container.decodeIfPresent(String.self, forKey: .hotkeyLabel) ?? "⌥Space"
        self.positionMode = try container.decodeIfPresent(RadialMenuPositionMode.self, forKey: .positionMode) ?? .mouseCursor
        self.appearance = try container.decodeIfPresent(RadialMenuAppearance.self, forKey: .appearance) ?? RadialMenuAppearance()
        self.segments = try container.decodeIfPresent([RadialSegment].self, forKey: .segments) ?? []
        self.deviceID = try container.decodeIfPresent(UUID.self, forKey: .deviceID)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
    }

    /// Builds the default TailDroid radial menu with nested submenus across all six action categories
    /// plus outer-ring quick actions.
    public static func defaultTailDroidMenu() -> RadialMenuDefinition {
        let deviceControlSubmenu: [RadialSegment] = [
            RadialSegment(label: "Home", sfSymbol: "house.fill", action: .home, requiredContext: .connected),
            RadialSegment(label: "Back", sfSymbol: "chevron.backward.circle.fill", action: .back, requiredContext: .connected),
            RadialSegment(label: "Recents", sfSymbol: "square.stack.fill", action: .recents, requiredContext: .connected),
            RadialSegment(label: "Wake Device", sfSymbol: "sun.max.fill", action: .wakeDevice, requiredContext: .connected),
            RadialSegment(label: "Lock Screen", sfSymbol: "lock.fill", action: .lockScreen, requiredContext: .connected),
            RadialSegment(label: "Rotate Screen", sfSymbol: "rotate.right.fill", action: .rotateScreen, requiredContext: .connected),
            RadialSegment(label: "Open Screen", sfSymbol: "rectangle.inset.filled.and.person.filled", action: .openScreen, requiredContext: .connected),
            RadialSegment(label: "Close Screen", sfSymbol: "xmark.rectangle.fill", action: .closeScreen, requiredContext: .mirroringActive),
            RadialSegment(label: "Power Menu", sfSymbol: "power", action: .powerMenu, requiredContext: .connected),
            RadialSegment(label: "Refresh", sfSymbol: "arrow.clockwise.circle.fill", action: .refreshConnection, requiredContext: .always)
        ]

        let communicationSubmenu: [RadialSegment] = [
            RadialSegment(label: "Open Dialer", sfSymbol: "phone.circle.fill", action: .openDialer, requiredContext: .connected),
            RadialSegment(label: "Answer Call", sfSymbol: "phone.arrow.down.left.fill", action: .answerCall, requiredContext: .callActive),
            RadialSegment(label: "End Call", sfSymbol: "phone.down.fill", action: .endCall, requiredContext: .callActive),
            RadialSegment(label: "Toggle Mac Mic", sfSymbol: "mic.fill", action: .toggleMacMic, requiredContext: .connected),
            RadialSegment(label: "Audio Routing", sfSymbol: "speaker.wave.2.circle.fill", action: .audioRouting, requiredContext: .connected)
        ]

        let applicationsSubmenu: [RadialSegment] = [
            RadialSegment(label: "Switch Apps", sfSymbol: "rectangle.2.swap", action: .switchApps, requiredContext: .connected),
            RadialSegment(label: "Open Tools", sfSymbol: "wrench.and.screwdriver.fill", action: .openTools, requiredContext: .always),
            RadialSegment(label: "Settings", sfSymbol: "gearshape.fill", action: .launchApp(packageName: "com.android.settings"), requiredContext: .connected),
            RadialSegment(label: "Messages", sfSymbol: "message.fill", action: .launchBubble(packageName: "com.google.android.apps.messaging"), requiredContext: .connected),
            RadialSegment(label: "Chrome", sfSymbol: "globe", action: .launchApp(packageName: "com.android.chrome"), requiredContext: .connected),
            RadialSegment(label: "Camera", sfSymbol: "camera.fill", action: .launchApp(packageName: "com.android.camera2"), requiredContext: .connected)
        ]

        let mediaSubmenu: [RadialSegment] = [
            RadialSegment(label: "Play / Pause", sfSymbol: "playpause.fill", action: .mediaPlayPause, requiredContext: .connected),
            RadialSegment(label: "Next Track", sfSymbol: "forward.fill", action: .mediaNext, requiredContext: .connected),
            RadialSegment(label: "Prev Track", sfSymbol: "backward.fill", action: .mediaPrev, requiredContext: .connected),
            RadialSegment(label: "Volume Up", sfSymbol: "speaker.plus.fill", action: .volumeUp, requiredContext: .connected),
            RadialSegment(label: "Volume Down", sfSymbol: "speaker.minus.fill", action: .volumeDown, requiredContext: .connected),
            RadialSegment(label: "Mute", sfSymbol: "speaker.slash.fill", action: .volumeMute, requiredContext: .connected),
            RadialSegment(label: "Screenshot", sfSymbol: "camera.viewfinder", action: .screenshot, requiredContext: .connected),
            RadialSegment(label: "Screen Record", sfSymbol: "record.circle", action: .screenRecord, requiredContext: .connected)
        ]

        let connectivitySubmenu: [RadialSegment] = [
            RadialSegment(label: "Wi-Fi Settings", sfSymbol: "wifi", action: .toggleWifiSettings, requiredContext: .connected),
            RadialSegment(label: "Bluetooth", sfSymbol: "antenna.radiowaves.left.and.right", action: .toggleBluetoothSettings, requiredContext: .connected),
            RadialSegment(label: "Network Status", sfSymbol: "chart.bar.fill", action: .networkStatus, requiredContext: .always),
            RadialSegment(label: "Tailscale Status", sfSymbol: "shield.lefthalf.filled", action: .tailscaleStatus, requiredContext: .always),
            RadialSegment(label: "Wake ADB", sfSymbol: "bolt.horizontal.fill", action: .wakeCompanionADB, requiredContext: .always),
            RadialSegment(label: "URL Handoff", sfSymbol: "safari.fill", action: .urlHandoff, requiredContext: .connected),
            RadialSegment(label: "Push Clipboard", sfSymbol: "arrow.up.doc.on.clipboard", action: .pushClipboard, requiredContext: .connected),
            RadialSegment(label: "Pull Clipboard", sfSymbol: "arrow.down.doc.fill", action: .pullClipboard, requiredContext: .connected)
        ]

        let customActionsSubmenu: [RadialSegment] = [
            RadialSegment(label: "Open Terminal", sfSymbol: "terminal.fill", action: .openMacApp(target: "Terminal"), requiredContext: .always),
            RadialSegment(label: "ADB Devices", sfSymbol: "list.bullet.rectangle.portrait", action: .customADBCommand(command: "devices -l", requiresConfirmation: false), requiredContext: .always),
            RadialSegment(label: "Reboot Device", sfSymbol: "arrow.triangle.2.circlepath.circle.fill", action: .customADBCommand(command: "reboot", requiresConfirmation: true), requiredContext: .connected),
            RadialSegment(label: "Quick Script", sfSymbol: "applescript.fill", action: .shellScript(script: "echo 'TailDroid Ready'", requiresConfirmation: false), requiredContext: .always)
        ]

        let topLevelSegments: [RadialSegment] = [
            // Inner ring (ring 0): 6 category hubs
            RadialSegment(
                label: "Device Control",
                sfSymbol: "iphone.gen3",
                action: .none,
                submenu: deviceControlSubmenu,
                ringIndex: 0
            ),
            RadialSegment(
                label: "Communication",
                sfSymbol: "phone.fill",
                action: .none,
                submenu: communicationSubmenu,
                ringIndex: 0
            ),
            RadialSegment(
                label: "Applications",
                sfSymbol: "square.grid.2x2.fill",
                action: .none,
                submenu: applicationsSubmenu,
                ringIndex: 0
            ),
            RadialSegment(
                label: "Media",
                sfSymbol: "play.circle.fill",
                action: .none,
                submenu: mediaSubmenu,
                ringIndex: 0
            ),
            RadialSegment(
                label: "Connectivity",
                sfSymbol: "network",
                action: .none,
                submenu: connectivitySubmenu,
                ringIndex: 0
            ),
            RadialSegment(
                label: "Custom Actions",
                sfSymbol: "sparkles",
                action: .none,
                submenu: customActionsSubmenu,
                ringIndex: 0
            ),
            // Outer ring (ring 1): 4 direct quick actions (10 total top-level segments)
            RadialSegment(
                label: "Home",
                sfSymbol: "house.fill",
                action: .home,
                ringIndex: 1,
                requiredContext: .connected
            ),
            RadialSegment(
                label: "Back",
                sfSymbol: "chevron.backward",
                action: .back,
                ringIndex: 1,
                requiredContext: .connected
            ),
            RadialSegment(
                label: "Screenshot",
                sfSymbol: "camera.viewfinder",
                action: .screenshot,
                ringIndex: 1,
                requiredContext: .connected
            ),
            RadialSegment(
                label: "Refresh",
                sfSymbol: "arrow.clockwise",
                action: .refreshConnection,
                ringIndex: 1,
                requiredContext: .always
            )
        ]

        return RadialMenuDefinition(
            id: defaultMenuID,
            name: "TailDroid Default",
            hotkeyLabel: "⌥Space",
            positionMode: .mouseCursor,
            appearance: RadialMenuAppearance(),
            segments: topLevelSegments,
            deviceID: nil,
            version: currentVersion
        )
    }
}

// MARK: - Persistence & Versioning

/// Serialized store payload containing all configured radial menus and the active selection.
public struct RadialMenuConfigurationPayload: Codable, Sendable, Equatable {
    public var version: Int
    public var activeMenuID: UUID
    public var menus: [RadialMenuDefinition]

    public init(
        version: Int = RadialMenuDefinition.currentVersion,
        activeMenuID: UUID,
        menus: [RadialMenuDefinition]
    ) {
        self.version = version
        self.activeMenuID = activeMenuID
        self.menus = menus
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 0
        let decodedMenus = try container.decodeIfPresent([RadialMenuDefinition].self, forKey: .menus) ?? []
        self.menus = decodedMenus
        self.activeMenuID = try container.decodeIfPresent(UUID.self, forKey: .activeMenuID)
            ?? decodedMenus.first?.id
            ?? RadialMenuDefinition.defaultMenuID
    }
}

/// Errors thrown during radial menu JSON import or persistence operations.
public enum RadialMenuStoreError: Error, LocalizedError, Sendable {
    case invalidImportData

    public var errorDescription: String? {
        switch self {
        case .invalidImportData:
            return "The provided JSON data is not a valid radial menu configuration."
        }
    }
}

/// Thread-safe JSON persistence store for radial menu configurations.
public final class RadialMenuConfigurationStore: @unchecked Sendable {
    private let lock = NSLock()
    public let fileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Default persisted configuration location:
    /// `~/Library/Application Support/TailDroid/radial_menus.json`.
    public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("TailDroid", isDirectory: true)
            .appendingPathComponent("radial_menus.json", isDirectory: false)
    }

    public init(
        fileURL: URL = RadialMenuConfigurationStore.defaultStorageURL,
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder
        self.decoder = JSONDecoder()
    }

    /// Loads the persisted radial menu configuration, migrating legacy schemas (`version < 1`)
    /// or falling back to defaults when no file exists.
    public func load() -> RadialMenuConfigurationPayload {
        lock.lock()
        defer { lock.unlock() }
        return loadLocked()
    }

    /// Persists the full configuration payload atomically.
    public func save(_ payload: RadialMenuConfigurationPayload) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveLocked(migrateIfNeeded(payload))
    }

    /// Persists a list of radial menu definitions, preserving or updating the active menu ID.
    public func save(_ menus: [RadialMenuDefinition], activeMenuID: UUID? = nil) throws {
        lock.lock()
        defer { lock.unlock() }

        let resolvedMenus = menus.isEmpty ? [RadialMenuDefinition.defaultTailDroidMenu()] : menus
        let currentActiveID: UUID
        if let activeMenuID, resolvedMenus.contains(where: { $0.id == activeMenuID }) {
            currentActiveID = activeMenuID
        } else {
            let existingActiveID = loadLocked().activeMenuID
            if resolvedMenus.contains(where: { $0.id == existingActiveID }) {
                currentActiveID = existingActiveID
            } else {
                currentActiveID = resolvedMenus[0].id
            }
        }

        let payload = RadialMenuConfigurationPayload(
            version: RadialMenuDefinition.currentVersion,
            activeMenuID: currentActiveID,
            menus: resolvedMenus
        )
        try saveLocked(migrateIfNeeded(payload))
    }

    /// Encodes the given menu definitions into pretty-printed JSON data.
    public func exportJSON(_ menus: [RadialMenuDefinition]) throws -> Data {
        let resolvedMenus = menus.map(migrateMenuIfNeeded)
        let activeID = resolvedMenus.first?.id ?? RadialMenuDefinition.defaultMenuID
        let payload = RadialMenuConfigurationPayload(
            version: RadialMenuDefinition.currentVersion,
            activeMenuID: activeID,
            menus: resolvedMenus
        )
        return try encoder.encode(payload)
    }

    /// Encodes a full configuration payload into pretty-printed JSON data.
    public func exportJSON(_ payload: RadialMenuConfigurationPayload) throws -> Data {
        try encoder.encode(migrateIfNeeded(payload))
    }

    /// Decodes radial menu definitions from JSON data, supporting both payload-wrapped and array formats
    /// and migrating any legacy (`version < 1`) entries.
    public func importJSON(_ data: Data) throws -> [RadialMenuDefinition] {
        if let payload = try? decoder.decode(RadialMenuConfigurationPayload.self, from: data),
           !payload.menus.isEmpty {
            return payload.menus.map(migrateMenuIfNeeded)
        }
        if let menus = try? decoder.decode([RadialMenuDefinition].self, from: data),
           !menus.isEmpty {
            return menus.map(migrateMenuIfNeeded)
        }
        if let single = try? decoder.decode(RadialMenuDefinition.self, from: data) {
            return [migrateMenuIfNeeded(single)]
        }
        throw RadialMenuStoreError.invalidImportData
    }

    /// Resets stored menus to the built-in TailDroid default menu and persists the reset state.
    @discardableResult
    public func restoreDefaults() -> [RadialMenuDefinition] {
        lock.lock()
        defer { lock.unlock() }

        let defaultMenu = RadialMenuDefinition.defaultTailDroidMenu()
        let payload = RadialMenuConfigurationPayload(
            version: RadialMenuDefinition.currentVersion,
            activeMenuID: defaultMenu.id,
            menus: [defaultMenu]
        )
        try? saveLocked(payload)
        return payload.menus
    }

    // MARK: - Private Helpers

    private func loadLocked() -> RadialMenuConfigurationPayload {
        guard fileManager.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            return defaultPayload()
        }

        if let payload = try? decoder.decode(RadialMenuConfigurationPayload.self, from: data) {
            let migrated = migrateIfNeeded(payload)
            if migrated != payload {
                try? saveLocked(migrated)
            }
            return migrated
        }

        if let legacyMenus = try? decoder.decode([RadialMenuDefinition].self, from: data),
           !legacyMenus.isEmpty {
            let migratedMenus = legacyMenus.map(migrateMenuIfNeeded)
            let payload = RadialMenuConfigurationPayload(
                version: RadialMenuDefinition.currentVersion,
                activeMenuID: migratedMenus[0].id,
                menus: migratedMenus
            )
            try? saveLocked(payload)
            return payload
        }

        return defaultPayload()
    }

    private func saveLocked(_ payload: RadialMenuConfigurationPayload) throws {
        let directory = fileURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let data = try encoder.encode(payload)
        try data.write(to: fileURL, options: .atomic)
    }

    private func defaultPayload() -> RadialMenuConfigurationPayload {
        let defaultMenu = RadialMenuDefinition.defaultTailDroidMenu()
        return RadialMenuConfigurationPayload(
            version: RadialMenuDefinition.currentVersion,
            activeMenuID: defaultMenu.id,
            menus: [defaultMenu]
        )
    }

    private func migrateIfNeeded(_ payload: RadialMenuConfigurationPayload) -> RadialMenuConfigurationPayload {
        var menus = payload.menus.map(migrateMenuIfNeeded)
        if menus.isEmpty {
            menus = [RadialMenuDefinition.defaultTailDroidMenu()]
        }
        let activeID = menus.contains(where: { $0.id == payload.activeMenuID })
            ? payload.activeMenuID
            : menus[0].id

        return RadialMenuConfigurationPayload(
            version: max(payload.version, RadialMenuDefinition.currentVersion),
            activeMenuID: activeID,
            menus: menus
        )
    }

    private func migrateMenuIfNeeded(_ menu: RadialMenuDefinition) -> RadialMenuDefinition {
        guard menu.version < 1 else { return menu }
        var updated = menu
        updated.version = 1
        if updated.hotkeyLabel.isEmpty {
            updated.hotkeyLabel = "⌥Space"
        }
        return updated
    }
}
