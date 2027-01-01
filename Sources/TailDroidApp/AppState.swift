import AppKit
import Combine
import Foundation
import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

public struct ActiveCallSession: Equatable {
    public let deviceID: UUID
    public var primaryNumber: String
    public var secondaryNumber: String?
    public let startedAt: Date
    public var isMuted: Bool = false
    public var isOnHold: Bool = false
    public var isVideoEnabled: Bool = false
    public var notes: String = ""
}

@MainActor
public final class AppState: ObservableObject {
    public let processRunner: ProcessRunner
    public let adbClient: ADBClient
    public let tailscaleClient: TailscaleClient
    public let scrcpyManager: ScrcpyManager
    public let configStore: EncryptedConfigStore
    public let networkMonitor: NetworkMonitor
    public let launchAgentManager: LaunchAgentManager
    public let connectionManager: ConnectionManager
    public let setupWizardCoordinator: SetupWizardCoordinator
    public let hotkeyManager: GlobalHotkeyManager
    public let notificationMirrorService: NotificationMirrorService
    public let clipboardSyncWatcher: ClipboardSyncWatcher
    public let macMicStreamer = MacMicStreamer()
    public let callScheduler = CallSchedulerEngine()
    public let appBubbleManager = AppBubbleManager()
    public let macroRecorder = MacroRecorder()
    public let macroRunner = MacroRunner()
    public let handoffService = HandoffService()
    public let hotspotController = HotspotController()
    public let cameraStreamManager = CameraStreamManager()
    public let virtualCameraManager = VirtualCameraManager()
    public let anywhereService = TailDroidAnywhereService()
    public let adbBeaconService = ADBBeaconService()
    public let companionBridgeService = CompanionBridgeService()
    public let radialMenuStore = RadialMenuConfigurationStore()
    public let radialActionDispatcher = RadialActionDispatcher()

    @Published public var selectedDeviceID: UUID?
    @Published public var recoveryDeviceID: UUID?
    @Published public var lockedScreenDeviceID: UUID?
    @Published public var isWaitingForUnlockToDarken: Bool = false
    @Published public var isLaunchAgentInstalled: Bool = false
    @Published public var isLaunchAgentRunning: Bool = false
    @Published public var isGlobalHotkeyEnabled: Bool = true
    @Published public var isAutoClipboardSyncEnabled: Bool = false
    @Published public var autoClipboardSyncEnabled: Bool = false
    @Published public var isCompanionBridgeOnline: Bool = false
    @Published public var autoOpenDroppedFiles: Bool = true
    @Published public var isScreenAuthRequired: Bool = false
    @Published public var isDialerAlwaysOnTop: Bool = true
    @Published public private(set) var isMacMicForwarding: Bool = false
    @Published public private(set) var macOutputDevices: [MacAudioDevice] = []
    @Published public private(set) var macInputDevices: [MacAudioDevice] = []
    @Published public var isRecordingByDevice: [UUID: URL] = [:]
    @Published public var activeCall: ActiveCallSession?
    @Published public var incomingCallState: IncomingCallState = .idle
    @Published public var callLogEntries: [CallLogEntry] = []
    @Published public var contacts: [AndroidContact] = []
    @Published public var googleOAuthConfig: GoogleOAuthConfig = GoogleOAuthService.loadConfig()
    @Published public var isGoogleSignedIn: Bool = GoogleOAuthService.loadTokens() != nil
    @Published public var logcatText: String = ""
    @Published public var dialerTriggerNonce: Int = 0
    @Published public var macros: [MacroDefinition] = MacroRepository.loadMacros()
    @Published public var continuityTriggerNonce: Int = 0
    @Published public var continuitySelectedTab: String = "bubbles"
    @Published public var radialMenus: [RadialMenuDefinition] = []
    @Published public var activeRadialMenuID: UUID = RadialMenuDefinition.defaultMenuID
    @Published public var statusMessage: String?
    @Published public var errorMessage: String?
    @Published public var isPerformingAction: Bool = false
    @Published public var fileTransferProgress: Double?
    @Published public var fileTransferLabel: String?

    private let screenLockAuth = ScreenLockAuthService()
    private var micInjectorPID: Int32?
    private var seenMissedCallIDs: Set<String> = []
    private var didSeedMissedCalls: Bool = false
    private var cancellables: Set<AnyCancellable> = []
    nonisolated(unsafe) private var notificationPollingTask: Task<Void, Never>?
    nonisolated(unsafe) private var callPollingTask: Task<Void, Never>?
    nonisolated(unsafe) private var googleSyncTask: Task<Void, Never>?
    nonisolated(unsafe) private var clipboardSyncTask: Task<Void, Never>?
    nonisolated(unsafe) private var unlockWatchTask: Task<Void, Never>?
    private var lastSyncedClipboardText: String = ""
    private var lastPasteboardChangeCount: Int = NSPasteboard.general.changeCount
    private var preCallPreferencesByDevice: [UUID: DisplayPreferences] = [:]
    private var fileTransferResetTask: Task<Void, Never>?
    private static let globalHotkeyDefaultsKey = "com.taildroid.globalHotkeyEnabled"
    private static let autoClipboardDefaultsKey = "com.taildroid.autoClipboardSyncEnabled"
    private static let autoClipboardSyncKey = "TailDroid.AutoClipboardSync"
    private static let autoOpenDroppedFilesKey = "TailDroid.AutoOpenDroppedFiles"
    private static let requireScreenAuthDefaultsKey = "com.taildroid.requireScreenAuth"
    private static let dialerAlwaysOnTopDefaultsKey = "com.taildroid.dialerAlwaysOnTop"

    public init() {
        let runner = ProcessRunner()
        let adb = ADBClient(processRunner: runner)
        let tailscale = TailscaleClient(processRunner: runner)
        let scrcpy = ScrcpyManager(processRunner: runner)
        let store = EncryptedConfigStore()
        let monitor = NetworkMonitor()
        let launchAgent = LaunchAgentManager()

        let manager = ConnectionManager(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            networkMonitor: monitor,
            beaconService: adbBeaconService,
            companionBridge: companionBridgeService
        )
        let wizard = SetupWizardCoordinator(
            adb: adb,
            tailscale: tailscale,
            scrcpy: scrcpy,
            store: store,
            connectionManager: manager
        )

        self.processRunner = runner
        self.adbClient = adb
        self.tailscaleClient = tailscale
        self.scrcpyManager = scrcpy
        self.configStore = store
        self.networkMonitor = monitor
        self.launchAgentManager = launchAgent
        self.connectionManager = manager
        self.setupWizardCoordinator = wizard
        self.hotkeyManager = GlobalHotkeyManager()
        self.notificationMirrorService = NotificationMirrorService()
        self.clipboardSyncWatcher = ClipboardSyncWatcher()

        let savedHotkeyEnabled = UserDefaults.standard.object(forKey: Self.globalHotkeyDefaultsKey) as? Bool ?? true
        let savedAutoClipboard = UserDefaults.standard.bool(forKey: Self.autoClipboardDefaultsKey)
        let savedScreenAuth = UserDefaults.standard.bool(forKey: Self.requireScreenAuthDefaultsKey)
        let savedDialerOnTop = UserDefaults.standard.object(forKey: Self.dialerAlwaysOnTopDefaultsKey) as? Bool ?? true
        self.isGlobalHotkeyEnabled = savedHotkeyEnabled
        self.isAutoClipboardSyncEnabled = savedAutoClipboard
        self.autoClipboardSyncEnabled = UserDefaults.standard.object(forKey: Self.autoClipboardSyncKey) as? Bool ?? false
        self.autoOpenDroppedFiles = UserDefaults.standard.object(forKey: Self.autoOpenDroppedFilesKey) as? Bool ?? true
        self.isScreenAuthRequired = savedScreenAuth
        self.isDialerAlwaysOnTop = savedDialerOnTop
        self.selectedDeviceID = manager.devices.first?.id

        let radialPayload = self.radialMenuStore.load()
        self.radialMenus = radialPayload.menus
        self.activeRadialMenuID = radialPayload.activeMenuID

        self.hotkeyManager.onTrigger = { [weak self] in
            Task { @MainActor [weak self] in
                await self?.handleGlobalHotkey()
            }
        }
        if savedHotkeyEnabled {
            _ = self.hotkeyManager.register()
        }
        self.hotkeyManager.onDialerTrigger = { [weak self] in
            self?.showDialer()
        }
        self.hotkeyManager.onHandoffTrigger = { [weak self] in
            self?.openContinuity(tab: "handoff")
            Task { @MainActor [weak self] in
                await self?.sendActiveTabToPhone()
            }
        }
        self.hotkeyManager.onMacroTrigger = { [weak self] in
            self?.openContinuity(tab: "macros")
        }
        self.hotkeyManager.onBubbleLauncherTrigger = { [weak self] in
            self?.showBubbleLauncher()
        }
        self.hotkeyManager.onRadialMenuTrigger = { [weak self] in
            self?.toggleRadialMenu()
        }

        self.notificationMirrorService.onNotificationClicked = { [weak self] deviceID in
            Task { @MainActor [weak self] in
                await self?.openScreen(deviceID: deviceID)
            }
        }

        notificationMirrorService.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        manager.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
                self?.syncSelectedDevice()
                self?.syncContinuityServices()
            }
            .store(in: &cancellables)

        wizard.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        refreshLaunchAgentStatus()
        refreshAudioDevices()
        manager.startMonitoring()
        Task { [weak self, adbBeaconService, companionBridgeService] in
            await adbBeaconService.start()
            await companionBridgeService.setCallbacks(
                onBeaconUpdate: { [weak self] announcement in
                    await adbBeaconService.ingestForTesting(announcement)
                    await MainActor.run {
                        self?.isCompanionBridgeOnline = true
                    }
                },
                onClipboard: { [weak self] text in
                    await MainActor.run {
                        self?.clipboardSyncWatcher.applyRemoteClipboard(text)
                        self?.isCompanionBridgeOnline = true
                    }
                },
                onURL: { [weak self] urlString in
                    await MainActor.run {
                        self?.isCompanionBridgeOnline = true
                        guard let url = HandoffService.validateURL(urlString) else { return }
                        NSWorkspace.shared.open(url)
                        self?.statusMessage = "Opened \(url.host ?? url.absoluteString) from Companion."
                    }
                }
            )
            await companionBridgeService.start()
        }
        syncContinuityServices()
        CallNotificationService.shared.requestAuthorizationIfNeeded()
        startIncomingCallPolling()
        contacts = ContactsImportService.loadSavedContacts()
        startGoogleContactsAutoSyncLoop()
        startClipboardSyncLoop()

        callScheduler.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        let continuityPublishers: [AnyPublisher<Void, Never>] = [
            appBubbleManager.objectWillChange.eraseToAnyPublisher(),
            macroRecorder.objectWillChange.eraseToAnyPublisher(),
            macroRunner.objectWillChange.eraseToAnyPublisher(),
            handoffService.objectWillChange.eraseToAnyPublisher(),
            hotspotController.objectWillChange.eraseToAnyPublisher(),
            cameraStreamManager.objectWillChange.eraseToAnyPublisher(),
            virtualCameraManager.objectWillChange.eraseToAnyPublisher(),
            anywhereService.objectWillChange.eraseToAnyPublisher()
        ]
        for publisher in continuityPublishers {
            publisher
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.objectWillChange.send()
                }
                .store(in: &cancellables)
        }

        virtualCameraManager.$extensionStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] status in
                self?.cameraStreamManager.updateExtensionStatus(status)
            }
            .store(in: &cancellables)

        handoffService.startAuthenticatedListener(
            sharedSecretProvider: { [store] in
                guard let devices = try? store.loadDevices(),
                      let device = devices.first(where: { $0.isPaired }) ?? devices.first else {
                    return nil
                }
                if let hardwareSerial = device.hardwareSerial?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !hardwareSerial.isEmpty {
                    return hardwareSerial
                }
                let serial = device.serial.trimmingCharacters(in: .whitespacesAndNewlines)
                return serial.isEmpty ? device.id.uuidString : serial
            },
            onReceive: { [weak self] payload in
                guard let self else { return }
                self.handoffService.recordIncoming(payload)
                self.postHandoffNotification(for: payload)
                if self.handoffService.preferences.autoOpenOnMac {
                    self.openHandoffOnMac(payload)
                }
            }
        )
    }

    deinit {
        notificationPollingTask?.cancel()
        callPollingTask?.cancel()
        googleSyncTask?.cancel()
        clipboardSyncTask?.cancel()
        unlockWatchTask?.cancel()
    }

    // MARK: - Derived State

    public var devices: [PairedDevice] {
        connectionManager.devices
    }

    public var selectedDevice: PairedDevice? {
        if let selectedDeviceID, let match = devices.first(where: { $0.id == selectedDeviceID }) {
            return match
        }
        return devices.first
    }

    public var selectedState: DeviceConnectionState {
        guard let id = selectedDevice?.id else { return .disconnected }
        return connectionManager.states[id] ?? .disconnected
    }

    public var selectedDiagnostic: DiagnosticSnapshot? {
        guard let id = selectedDevice?.id else { return nil }
        return connectionManager.diagnostics[id]
    }

    public var activeParallelPathsSummary: String {
        switch (selectedState, isCompanionBridgeOnline) {
        case (.connected, true):
            return "ADB + Companion Bridge"
        case (.connected(let mode, _), false):
            return mode.displayName
        case (_, true):
            return "Companion Bridge (Fallback)"
        case (_, false):
            return ConnectionMode.disconnected.displayName
        }
    }

    public var recoveryDevice: PairedDevice? {
        if let recoveryDeviceID, let match = devices.first(where: { $0.id == recoveryDeviceID }) {
            return match
        }
        return selectedDevice
    }

    public var recoveryDeviceState: DeviceConnectionState {
        guard let id = recoveryDevice?.id else { return .disconnected }
        return connectionManager.states[id] ?? .disconnected
    }

    public var menuBarIconName: String {
        if connectionManager.states.values.contains(where: \.isConnected) {
            return "iphone.radiowaves.left.and.right"
        }
        return "iphone"
    }

    // MARK: - Window & Recovery Coordination

    public func prepareSetupWizard() {
        setupWizardCoordinator.reset()
        setupWizardCoordinator.startUSBPolling()
    }

    public func openSetupWizard() {
        prepareSetupWizard()
        SetupWizardPanelController.shared.show(appState: self)
    }

    public func prepareRecoveryGuide(for deviceID: UUID) {
        recoveryDeviceID = deviceID
    }

    public func reconnectViaUSB(deviceID: UUID) async {
        clearFeedback()
        await connectionManager.connect(deviceID: deviceID, launchScrcpy: false)
    }

    // MARK: - LaunchAgent

    public func refreshLaunchAgentStatus() {
        let status = launchAgentManager.status()
        isLaunchAgentInstalled = status.isInstalled
        isLaunchAgentRunning = status.isRunning
    }

    public func refreshAudioDevices() {
        macOutputDevices = MacAudioRouter.listOutputDevices()
        macInputDevices = MacAudioRouter.listInputDevices()
    }

    public func stopMicInjectorIfNeeded(for deviceID: UUID) async {
        if isMacMicForwarding {
            await toggleMacMicForwarding(for: deviceID)
        }
    }

    public func showDialer() {
        dialerTriggerNonce += 1
        DialerPanelController.shared.show(appState: self, alwaysOnTop: isDialerAlwaysOnTop)
        if let device = selectedDevice, selectedState.isConnected {
            Task { await refreshCallDirectory(for: device.id) }
        }
    }

    public func showBubbleLauncher() {
        BubbleLauncherPanelController.shared.show(appState: self)
    }

    public func currentRadialContext() -> RadialContextSnapshot {
        let device = selectedDevice
        let state = selectedState
        let isConnected = state.isConnected
        let isMirroringActive = state.activeTarget.flatMap { scrcpyManager.isRunning(for: $0) } != nil
        let isCallActive = activeCall != nil
        let isRinging: Bool = {
            if case .ringing = incomingCallState {
                return true
            }
            return false
        }()
        let isBubbleActive = appBubbleManager.sessions.contains { session in
            session.state == .running && (device == nil || session.deviceID == device?.id)
        }
        return RadialContextSnapshot(
            isConnected: isConnected,
            isMirroringActive: isMirroringActive,
            isCallActive: isCallActive,
            isRinging: isRinging,
            isBubbleActive: isBubbleActive,
            activeDeviceID: device?.id,
            activeDeviceName: device?.name
        )
    }

    public func activeRadialMenu() -> RadialMenuDefinition {
        if let deviceID = selectedDevice?.id,
           let deviceMenu = radialMenus.first(where: { $0.deviceID == deviceID }) {
            return deviceMenu
        }
        if let active = radialMenus.first(where: { $0.id == activeRadialMenuID }) {
            return active
        }
        return radialMenus.first ?? .defaultTailDroidMenu()
    }

    public func toggleRadialMenu() {
        if RadialMenuPanelController.shared.isVisible {
            dismissRadialMenu()
        } else {
            openRadialMenu()
        }
    }

    public func openRadialMenu() {
        let menu = activeRadialMenu()
        let context = currentRadialContext()
        RadialMenuPanelController.shared.show(
            menu: menu,
            context: context,
            onSelectSegment: { [weak self] segment in
                guard let self else { return }
                Task { @MainActor in
                    await self.radialActionDispatcher.execute(segment, appState: self)
                }
            }
        )
    }

    public func dismissRadialMenu() {
        RadialMenuPanelController.shared.dismiss()
    }

    public func saveRadialMenus() {
        do {
            try radialMenuStore.save(radialMenus, activeMenuID: activeRadialMenuID)
        } catch {
            errorMessage = "Failed to save radial menus: \(error.localizedDescription)"
        }
    }

    public func setDialerAlwaysOnTop(_ enabled: Bool) {
        isDialerAlwaysOnTop = enabled
        UserDefaults.standard.set(enabled, forKey: Self.dialerAlwaysOnTopDefaultsKey)
        DialerPanelController.shared.updateAlwaysOnTop(enabled)
    }

    public func startPhoneCall(for deviceID: UUID, phoneNumber: String, useMacAudioAndMic: Bool) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            if useMacAudioAndMic {
                if !isMacMicForwarding {
                    await toggleMacMicForwarding(for: deviceID)
                }
                if let device = devices.first(where: { $0.id == deviceID }) {
                    if let outUID = device.preferences.preferredMacOutputUID, !outUID.isEmpty {
                        try? MacAudioRouter.setDefaultOutputDevice(uid: outUID)
                    }
                    if device.preferences.streamMode != .audioOnly && preCallPreferencesByDevice[deviceID] == nil {
                        preCallPreferencesByDevice[deviceID] = device.preferences
                    }
                    var audioOnlyPrefs = device.preferences
                    audioOnlyPrefs.streamMode = .audioOnly
                    audioOnlyPrefs.audioEnabled = true
                    audioOnlyPrefs.audioSource = .voiceCallDownlink
                    await scrcpyManager.stopAll()
                    await connectionManager.updatePreferences(deviceID: deviceID, preferences: audioOnlyPrefs)
                    try? await connectionManager.openScreen(deviceID: deviceID, recordURL: nil)
                }
            }
            try await connectionManager.placeCall(deviceID: deviceID, phoneNumber: phoneNumber)
            macMicStreamer.isMuted = false
            activeCall = ActiveCallSession(
                deviceID: deviceID,
                primaryNumber: phoneNumber,
                startedAt: Date(),
                isVideoEnabled: !useMacAudioAndMic
            )
            statusMessage = useMacAudioAndMic
                ? "Calling \(phoneNumber) (call audio -> Mac headphones, Mac Mic active)."
                : "Calling \(phoneNumber)..."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleCallMute() {
        guard var call = activeCall else { return }
        call.isMuted.toggle()
        macMicStreamer.isMuted = call.isMuted || call.isOnHold
        activeCall = call
        statusMessage = call.isMuted ? "Mac Mic muted." : "Mac Mic unmuted."
    }

    public func toggleCallHold() async {
        guard var call = activeCall else { return }
        call.isOnHold.toggle()
        macMicStreamer.isMuted = call.isMuted || call.isOnHold
        activeCall = call
        if call.isOnHold {
            try? await connectionManager.sendKeyEvent(deviceID: call.deviceID, keyEvent: .volumeMute)
        }
        statusMessage = call.isOnHold ? "Call placed on hold (mic muted)." : "Call resumed."
    }

    public func toggleCallVideo() async {
        guard var call = activeCall,
              let device = devices.first(where: { $0.id == call.deviceID }) else { return }
        call.isVideoEnabled.toggle()
        activeCall = call
        var prefs = device.preferences
        prefs.streamMode = call.isVideoEnabled ? .mirror : .audioOnly
        prefs.audioEnabled = true
        await connectionManager.updatePreferences(deviceID: call.deviceID, preferences: prefs)
        try? await connectionManager.openScreen(deviceID: call.deviceID, recordURL: nil)
        statusMessage = call.isVideoEnabled ? "Switched to Video Call mirror." : "Switched to Audio-Only call."
    }

    public func addCall(number: String) async {
        guard var call = activeCall else { return }
        let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try await connectionManager.placeCall(deviceID: call.deviceID, phoneNumber: trimmed)
            call.secondaryNumber = trimmed
            activeCall = call
            statusMessage = "Dialing second call: \(trimmed)..."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func saveCallNote(_ text: String, number: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("TailDroid/CallNotes", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("TailDroidCallNotes", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let safeNum = number.replacingOccurrences(of: "[^0-9+]", with: "", options: .regularExpression)
            let fileURL = folder.appendingPathComponent("call_\(safeNum)_\(stamp).txt")
            let body = "Call with \(number)\nDate: \(Date())\n\n\(trimmed)\n"
            try body.write(to: fileURL, atomically: true, encoding: .utf8)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(trimmed, forType: .string)
            statusMessage = "Saved note to Documents/TailDroid/CallNotes (and copied)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func exportCallQueueReport() {
        clearFeedback()
        let csv = callScheduler.exportReportCSV()
        let markdown = callScheduler.exportReportMarkdown()

        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("TailDroid/CallReports", isDirectory: true)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("TailDroidCallReports", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let csvURL = folder.appendingPathComponent("call_queue_\(stamp).csv")
            let mdURL = folder.appendingPathComponent("call_queue_\(stamp).md")
            try csv.write(to: csvURL, atomically: true, encoding: .utf8)
            try markdown.write(to: mdURL, atomically: true, encoding: .utf8)

            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(markdown, forType: .string)
            statusMessage = "Exported call queue report to Documents/TailDroid/CallReports (Markdown copied)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func endPhoneCall(for deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await connectionManager.endCall(deviceID: deviceID)
            if isRecordingByDevice[deviceID] != nil {
                await toggleRecording(deviceID: deviceID)
            }
            if isMacMicForwarding {
                await toggleMacMicForwarding(for: deviceID)
            }
            await restorePreCallStreamPreferences(for: deviceID)
            macMicStreamer.isMuted = false
            activeCall = nil
            incomingCallState = .idle
            callScheduler.notifyLocalHangup()
            statusMessage = "Call ended."
        } catch {
            activeCall = nil
            errorMessage = error.localizedDescription
        }
    }

    public func answerIncomingCall(for deviceID: UUID, useMacAudio: Bool) async {
        clearFeedback()
        do {
            // Answer the ringing call IMMEDIATELY before tearing down/restarting scrcpy or mic forwarding
            // so the call is not missed while audio pipelines initialize.
            try await connectionManager.answerCall(deviceID: deviceID)
            let caller: String
            if case let .ringing(num) = incomingCallState, let num, !num.isEmpty {
                caller = num
            } else {
                caller = "Incoming Call"
            }
            incomingCallState = .offhook
            activeCall = ActiveCallSession(
                deviceID: deviceID,
                primaryNumber: caller,
                startedAt: Date(),
                isVideoEnabled: false
            )

            if useMacAudio {
                if !isMacMicForwarding {
                    await toggleMacMicForwarding(for: deviceID)
                }
                if let device = devices.first(where: { $0.id == deviceID }) {
                    if let outUID = device.preferences.preferredMacOutputUID, !outUID.isEmpty {
                        try? MacAudioRouter.setDefaultOutputDevice(uid: outUID)
                    }
                    if device.preferences.streamMode != .audioOnly && preCallPreferencesByDevice[deviceID] == nil {
                        preCallPreferencesByDevice[deviceID] = device.preferences
                    }
                    var audioOnlyPrefs = device.preferences
                    audioOnlyPrefs.streamMode = .audioOnly
                    audioOnlyPrefs.audioEnabled = true
                    audioOnlyPrefs.audioSource = .voiceCallDownlink
                    await scrcpyManager.stopAll()
                    await connectionManager.updatePreferences(deviceID: deviceID, preferences: audioOnlyPrefs)
                    try? await connectionManager.openScreen(deviceID: deviceID, recordURL: nil)
                }
            }
            statusMessage = useMacAudio ? "Answered call with Mac Audio." : "Answered call."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func rejectIncomingCall(for deviceID: UUID) async {
        clearFeedback()
        do {
            try await connectionManager.endCall(deviceID: deviceID)
            incomingCallState = .idle
            statusMessage = "Rejected incoming call."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendDTMF(_ digit: String, for deviceID: UUID) async {
        try? await connectionManager.sendDTMF(deviceID: deviceID, digit: digit)
    }

    public func refreshCallDirectory(for deviceID: UUID) async {
        async let logs = try? connectionManager.fetchCallLog(deviceID: deviceID, limit: 15)
        async let people = try? connectionManager.fetchContacts(deviceID: deviceID, limit: 40)
        let fetchedLogs = await logs
        let savedContacts = ContactsImportService.loadSavedContacts()
        if let fetchedContacts = await people {
            contacts = ContactsImportService.mergeContacts(existing: savedContacts, incoming: fetchedContacts)
        } else if contacts.isEmpty && !savedContacts.isEmpty {
            contacts = savedContacts
        }
        if let fetchedLogs {
            callLogEntries = fetchedLogs
            if !didSeedMissedCalls {
                for entry in fetchedLogs where entry.callType == 3 {
                    seenMissedCallIDs.insert(entry.id)
                }
                didSeedMissedCalls = true
            } else {
                for entry in fetchedLogs where entry.callType == 3 {
                    if seenMissedCallIDs.insert(entry.id).inserted {
                        let displayName = resolvedDisplayName(for: entry)
                        CallNotificationService.shared.postMissedCall(entry: entry, displayName: displayName)
                    }
                }
            }
        }
    }

    private func resolvedDisplayName(for entry: CallLogEntry) -> String? {
        if let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let normalized = CallRecommendationEngine.normalizePhone(entry.number)
        guard !normalized.isEmpty else { return nil }
        return contacts.first { CallRecommendationEngine.normalizePhone($0.number) == normalized }?.name
    }

    public func importContactsFromFilePanel() async {
        clearFeedback()
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [UTType(filenameExtension: "vcf") ?? .vCard, .commaSeparatedText]
        panel.prompt = "Import Contacts"

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }

        do {
            var importedAll: [AndroidContact] = []
            for url in panel.urls {
                let parsed = try ContactsImportService.importFile(at: url)
                importedAll.append(contentsOf: parsed)
            }
            guard !importedAll.isEmpty else {
                errorMessage = "No valid contacts found in selected file(s)."
                return
            }
            let saved = ContactsImportService.loadSavedContacts()
            let mergedSaved = ContactsImportService.mergeContacts(existing: saved, incoming: importedAll)
            try ContactsImportService.saveContacts(mergedSaved)
            contacts = ContactsImportService.mergeContacts(existing: contacts, incoming: importedAll)
            statusMessage = "Imported \(importedAll.count) contact(s)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importContactsFromMac() async {
        clearFeedback()
        do {
            let imported = try await ContactsImportService.importFromMacContacts()
            guard !imported.isEmpty else {
                errorMessage = "No contacts with phone numbers found in macOS Contacts."
                return
            }
            let saved = ContactsImportService.loadSavedContacts()
            let mergedSaved = ContactsImportService.mergeContacts(existing: saved, incoming: imported)
            try ContactsImportService.saveContacts(mergedSaved)
            contacts = ContactsImportService.mergeContacts(existing: contacts, incoming: imported)
            statusMessage = "Imported \(imported.count) contact(s) from macOS Contacts."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func syncGoogleContacts(accessToken: String) async {
        clearFeedback()
        do {
            let imported = try await ContactsImportService.fetchGoogleContacts(accessToken: accessToken)
            guard !imported.isEmpty else {
                errorMessage = "No Google Contacts with phone numbers returned."
                return
            }
            let saved = ContactsImportService.loadSavedContacts()
            let mergedSaved = ContactsImportService.mergeContacts(existing: saved, incoming: imported)
            try ContactsImportService.saveContacts(mergedSaved)
            contacts = ContactsImportService.mergeContacts(existing: contacts, incoming: imported)
            statusMessage = "Synced \(imported.count) Google Contact(s)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func signInWithGoogle(clientID: String, clientSecret: String?) async {
        clearFeedback()
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else {
            errorMessage = "Google OAuth Client ID is required."
            return
        }
        let trimmedSecret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSecret = (trimmedSecret?.isEmpty == false) ? trimmedSecret : nil

        googleOAuthConfig.clientID = trimmedID
        googleOAuthConfig.clientSecret = normalizedSecret
        GoogleOAuthService.saveConfig(googleOAuthConfig)

        do {
            let verifier = GoogleOAuthService.generateCodeVerifier()
            let challenge = GoogleOAuthService.codeChallenge(for: verifier)
            let state = UUID().uuidString
            let scheme = GoogleOAuthService.callbackScheme(for: trimmedID)
            let redirectURI = GoogleOAuthService.redirectURI(for: trimmedID)

            let authURL = try GoogleOAuthService.buildAuthorizationURL(
                clientID: trimmedID,
                redirectURI: redirectURI,
                codeChallenge: challenge,
                state: state
            )
            let callbackURL = try await GoogleOAuthSignInCoordinator.shared.authenticate(
                authURL: authURL,
                callbackScheme: scheme
            )
            let code = try GoogleOAuthService.parseCallbackURL(callbackURL, expectedState: state)
            let tokens = try await GoogleOAuthService.exchangeCodeForTokens(
                code: code,
                clientID: trimmedID,
                clientSecret: normalizedSecret,
                redirectURI: redirectURI,
                codeVerifier: verifier
            )
            try GoogleOAuthService.saveTokens(tokens)
            isGoogleSignedIn = true
            await syncGoogleContactsWithSavedAccount(silent: false)
            startGoogleContactsAutoSyncLoop()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func syncGoogleContactsWithSavedAccount(silent: Bool = false) async {
        if !silent {
            clearFeedback()
        }
        do {
            let accessToken = try await GoogleOAuthService.validAccessToken(config: googleOAuthConfig)
            let imported = try await ContactsImportService.fetchGoogleContacts(accessToken: accessToken)
            if !imported.isEmpty {
                let saved = ContactsImportService.loadSavedContacts()
                let mergedSaved = ContactsImportService.mergeContacts(existing: saved, incoming: imported)
                try ContactsImportService.saveContacts(mergedSaved)
                contacts = ContactsImportService.mergeContacts(existing: contacts, incoming: imported)
            }
            googleOAuthConfig.lastSyncedAt = Date()
            GoogleOAuthService.saveConfig(googleOAuthConfig)
            if !silent {
                statusMessage = imported.isEmpty
                    ? "Google Contacts synced (0 contacts with phone numbers)."
                    : "Synced \(imported.count) Google Contact(s)."
            }
        } catch {
            if !silent {
                errorMessage = error.localizedDescription
            }
        }
    }

    public func setGoogleAutoSyncEnabled(_ enabled: Bool) {
        googleOAuthConfig.autoSyncEnabled = enabled
        GoogleOAuthService.saveConfig(googleOAuthConfig)
        startGoogleContactsAutoSyncLoop()
    }

    public func signOutGoogleContacts() {
        GoogleOAuthService.deleteTokens()
        isGoogleSignedIn = false
        googleSyncTask?.cancel()
        googleSyncTask = nil
        statusMessage = "Signed out of Google Contacts."
    }

    private func startGoogleContactsAutoSyncLoop() {
        googleSyncTask?.cancel()
        googleSyncTask = nil
        guard isGoogleSignedIn && googleOAuthConfig.autoSyncEnabled else { return }

        googleSyncTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                let intervalMinutes = max(5, self.googleOAuthConfig.syncIntervalMinutes)
                let intervalNanoseconds = UInt64(intervalMinutes) * 60 * 1_000_000_000
                try? await Task.sleep(nanoseconds: intervalNanoseconds)
                guard !Task.isCancelled else { break }
                guard self.isGoogleSignedIn && self.googleOAuthConfig.autoSyncEnabled else { break }
                await self.syncGoogleContactsWithSavedAccount(silent: true)
            }
        }
    }

    public func launchVirtualPinnedApp(_ app: PinnedApp, deviceID: UUID) async {
        clearFeedback()
        do {
            _ = try await connectionManager.launchVirtualApp(deviceID: deviceID, packageName: app.packageName)
            statusMessage = "Opened \(app.name) in Virtual Window."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func forceStopApp(packageName: String, deviceID: UUID) async {
        clearFeedback()
        do {
            try await connectionManager.forceStopPackage(deviceID: deviceID, packageName: packageName)
            statusMessage = "Force-stopped \(packageName)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func uninstallApp(packageName: String, deviceID: UUID) async {
        clearFeedback()
        do {
            try await connectionManager.uninstallPackage(deviceID: deviceID, packageName: packageName)
            statusMessage = "Uninstalled \(packageName)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func refreshLogcat(for deviceID: UUID) async {
        do {
            logcatText = try await connectionManager.fetchLogcat(deviceID: deviceID, lines: 60)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func startCallQueue(for deviceID: UUID, useMacAudio: Bool) {
        clearFeedback()
        callScheduler.start(
            deviceID: deviceID,
            useMacAudio: useMacAudio,
            placeCall: { [weak self] devID, number, macAudio in
                guard let self else { return }
                await self.startPhoneCall(for: devID, phoneNumber: number, useMacAudioAndMic: macAudio)
                if let err = self.errorMessage, self.activeCall == nil {
                    throw TailDroidError.adbCommandFailed(command: "placeCall", stderr: err)
                }
            },
            fetchCallState: { [weak self] devID in
                guard let self else { return .idle }
                return (try? await self.connectionManager.fetchCallState(deviceID: devID)) ?? .idle
            }
        )
        statusMessage = "Auto-dialer queue started."
    }

    public func stopCallQueue() {
        callScheduler.stop()
        statusMessage = "Auto-dialer queue stopped."
    }

    private func startIncomingCallPolling() {
        callPollingTask?.cancel()
        callPollingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard let self, let device = self.selectedDevice, self.selectedState.isConnected else {
                    continue
                }
                if let state = try? await self.connectionManager.fetchCallState(deviceID: device.id) {
                    let previousState = self.incomingCallState
                    if state != previousState {
                        self.incomingCallState = state
                        if case .ringing(let number) = state {
                            switch previousState {
                            case .ringing:
                                break
                            default:
                                self.showDialer()
                                CallNotificationService.shared.postIncomingCall(number: number)
                            }
                        }
                    }
                    if state == .idle,
                       let call = self.activeCall,
                       Date().timeIntervalSince(call.startedAt) > 8,
                       !self.callScheduler.isRunning {
                        self.activeCall = nil
                        if self.isMacMicForwarding {
                            await self.toggleMacMicForwarding(for: device.id)
                        }
                    }
                }
            }
        }
    }

    public func toggleMacMicForwarding(for deviceID: UUID) async {
        clearFeedback()
        if isMacMicForwarding {
            if let pid = micInjectorPID {
                connectionManager.stopMicInjector(pid: pid)
                micInjectorPID = nil
            }
            macMicStreamer.stop()
            try? await connectionManager.removeReversePort(deviceID: deviceID, remotePort: 28765)
            isMacMicForwarding = false
            statusMessage = "Stopped Mac Mic forwarding."
            return
        }

        let inputUID = devices.first(where: { $0.id == deviceID })?.preferences.preferredMacInputUID
        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            try await macMicStreamer.start(port: 28765, inputDeviceUID: inputUID)
            do {
                try await connectionManager.reversePort(deviceID: deviceID, remotePort: 28765, localPort: 28765)
                if let dexURL = locateMicHelperDEX() {
                    let pid = try await connectionManager.startMicInjector(
                        deviceID: deviceID,
                        dexURL: dexURL,
                        port: 28765
                    )
                    micInjectorPID = pid
                    statusMessage = "Mac Mic active for Voice Recorder & VoIP (AudioPolicy)."
                } else {
                    statusMessage = "Streaming Mac Mic PCM on tcp:28765 (taildroid-mic.dex not bundled)."
                }
            } catch {
                if let pid = micInjectorPID {
                    connectionManager.stopMicInjector(pid: pid)
                    micInjectorPID = nil
                }
                macMicStreamer.stop()
                try? await connectionManager.removeReversePort(deviceID: deviceID, remotePort: 28765)
                throw error
            }
            isMacMicForwarding = true
        } catch {
            isMacMicForwarding = false
            errorMessage = error.localizedDescription
        }
    }

    public func recoverAudioAndTunnel(for deviceID: UUID) async {
        clearFeedback()
        let wasMacMicForwarding = isMacMicForwarding
        isPerformingAction = true
        defer { isPerformingAction = false }

        if wasMacMicForwarding {
            await toggleMacMicForwarding(for: deviceID)
            isPerformingAction = true
            await toggleMacMicForwarding(for: deviceID)
            isPerformingAction = true
        } else {
            try? await connectionManager.removeReversePort(deviceID: deviceID, remotePort: 28765)
            try? await connectionManager.reversePort(deviceID: deviceID, remotePort: 28765, localPort: 28765)
        }

        refreshAudioDevices()

        let activeTarget: String? = {
            if case .connected(_, let target) = connectionManager.states[deviceID] {
                return target
            }
            return nil
        }()
        let wasStreaming = (connectionManager.diagnostics[deviceID]?.scrcpyRunning ?? false)
            || (activeTarget.flatMap { scrcpyManager.isRunning(for: $0) } != nil)

        if wasStreaming {
            if let activeTarget {
                await scrcpyManager.stop(for: activeTarget)
            }
            try? await connectionManager.openScreen(deviceID: deviceID, recordURL: nil)
        }

        statusMessage = "Recovered audio & ADB tunnel."
    }

    private func locateMicHelperDEX() -> URL? {
        if let bundled = Bundle.main.url(forResource: "taildroid-mic", withExtension: "dex"),
           FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        let devPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/taildroid-mic.dex")
        if FileManager.default.fileExists(atPath: devPath.path) {
            return devPath
        }
        let repoFallback = URL(fileURLWithPath: "/Users/bves/Developer/Projects/projects/TailDroid/Resources/taildroid-mic.dex")
        return FileManager.default.fileExists(atPath: repoFallback.path) ? repoFallback : nil
    }

    public func setLaunchAgentEnabled(_ enabled: Bool) {
        clearFeedback()
        do {
            if enabled {
                try launchAgentManager.install()
                statusMessage = "Background agent installed and started."
            } else {
                try launchAgentManager.uninstall()
                statusMessage = "Background agent uninstalled."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        refreshLaunchAgentStatus()
    }

    // MARK: - Global Hotkey

    public func setGlobalHotkeyEnabled(_ enabled: Bool) {
        clearFeedback()
        isGlobalHotkeyEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.globalHotkeyDefaultsKey)
        if enabled {
            if hotkeyManager.register() {
                statusMessage = "Global hotkey ⌘⇧P enabled."
            } else {
                errorMessage = "Could not register global hotkey ⌘⇧P."
            }
        } else {
            hotkeyManager.unregister()
            statusMessage = "Global hotkey ⌘⇧P disabled."
        }
    }

    public func setScreenAuthRequired(_ enabled: Bool) {
        clearFeedback()
        isScreenAuthRequired = enabled
        UserDefaults.standard.set(enabled, forKey: Self.requireScreenAuthDefaultsKey)
        statusMessage = enabled ? "Touch ID / Passcode gate enabled." : "Touch ID / Passcode gate disabled."
    }

    public func handleGlobalHotkey() async {
        guard let id = selectedDevice?.id else {
            statusMessage = "No paired device selected."
            return
        }
        if case let .connected(_, target) = selectedState {
            if scrcpyManager.isRunning(for: target) != nil {
                await scrcpyManager.stop(for: target)
                isRecordingByDevice.removeValue(forKey: id)
                statusMessage = "Closed phone screen."
            } else {
                await openScreen(deviceID: id)
            }
        } else {
            guard await authorizeScreenAccessIfRequired(for: id) else { return }
            await connect(deviceID: id, launchScrcpy: true)
        }
    }

    // MARK: - Connection Actions

    public func connect(deviceID: UUID, launchScrcpy: Bool = false) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        await connectionManager.connect(deviceID: deviceID, launchScrcpy: launchScrcpy)
    }

    public func disconnect(deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        isRecordingByDevice.removeValue(forKey: deviceID)
        await connectionManager.disconnect(deviceID: deviceID)
    }

    private func restorePreCallStreamPreferences(for deviceID: UUID) async {
        if let saved = preCallPreferencesByDevice.removeValue(forKey: deviceID) {
            await scrcpyManager.stopAll()
            await connectionManager.updatePreferences(deviceID: deviceID, preferences: saved)
        } else if let device = devices.first(where: { $0.id == deviceID }), device.preferences.streamMode == .audioOnly {
            var restored = device.preferences
            restored.streamMode = .mirror
            if restored.audioSource == .voiceCallDownlink {
                restored.audioSource = .playback
            }
            await scrcpyManager.stopAll()
            await connectionManager.updatePreferences(deviceID: deviceID, preferences: restored)
        }
    }

    public func openScreen(deviceID: UUID) async {
        clearFeedback()
        guard await authorizeScreenAccessIfRequired(for: deviceID) else { return }
        isPerformingAction = true
        defer { isPerformingAction = false }
        if let device = devices.first(where: { $0.id == deviceID }),
           device.preferences.streamMode == .audioOnly {
            await scrcpyManager.stopAll()
            var restored = preCallPreferencesByDevice.removeValue(forKey: deviceID) ?? device.preferences
            restored.streamMode = .mirror
            if restored.audioSource == .voiceCallDownlink {
                restored.audioSource = .playback
            }
            await connectionManager.updatePreferences(deviceID: deviceID, preferences: restored)
        }
        if let device = devices.first(where: { $0.id == deviceID }),
           device.preferences.turnScreenOff == true,
           device.preferences.streamMode == .mirror,
           let target = connectionManager.states[deviceID]?.activeTarget ?? selectedState.activeTarget {
            if (try? await adbClient.isDeviceLocked(target: target)) == true {
                try? await adbClient.setPhysicalScreenPower(target: target, on: true)
                var tempPrefs = device.preferences
                tempPrefs.turnScreenOff = false
                do {
                    _ = try await scrcpyManager.launch(target: target, preferences: tempPrefs, recordURL: nil)
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
                lockedScreenDeviceID = deviceID
                isWaitingForUnlockToDarken = true
                statusMessage = "Phone is locked — unlock once, then Screen Off will engage automatically."
                unlockWatchTask?.cancel()
                unlockWatchTask = Task { [weak self] in
                    guard let self else { return }
                    for _ in 0..<60 {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        if Task.isCancelled { return }
                        if (try? await self.adbClient.isDeviceLocked(target: target)) == false {
                            self.lockedScreenDeviceID = nil
                            self.isWaitingForUnlockToDarken = false
                            await self.scrcpyManager.stop(for: target)
                            try? await self.connectionManager.openScreen(deviceID: deviceID, recordURL: nil)
                            self.statusMessage = "Unlocked — Screen Off engaged."
                            return
                        }
                    }
                    self.isWaitingForUnlockToDarken = false
                }
                return
            }
        }
        do {
            try await connectionManager.openScreen(deviceID: deviceID, recordURL: nil)
            statusMessage = "Opened phone screen."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func submitOneTimeUnlockPIN(deviceID: UUID, pin: String) async {
        clearFeedback()
        guard let target = connectionManager.states[deviceID]?.activeTarget else {
            errorMessage = "Device is not connected."
            return
        }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await adbClient.unlockWithOneTimePIN(target: target, pin: pin)
            try? await Task.sleep(nanoseconds: 600_000_000)
            let stillLocked = (try? await adbClient.isDeviceLocked(target: target)) ?? true
            if !stillLocked {
                unlockWatchTask?.cancel()
                unlockWatchTask = nil
                lockedScreenDeviceID = nil
                isWaitingForUnlockToDarken = false
                if devices.first(where: { $0.id == deviceID })?.preferences.turnScreenOff == true {
                    await scrcpyManager.stop(for: target)
                    try? await connectionManager.openScreen(deviceID: deviceID, recordURL: nil)
                    statusMessage = "Unlocked — Screen Off engaged."
                } else {
                    statusMessage = "Device unlocked."
                }
            } else {
                errorMessage = "Unlock did not succeed — check PIN and try again."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func togglePhysicalScreenPower(for deviceID: UUID, on: Bool) async {
        clearFeedback()
        guard let target = connectionManager.states[deviceID]?.activeTarget else {
            errorMessage = "Device is not connected."
            return
        }
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await adbClient.setPhysicalScreenPower(target: target, on: on)
            statusMessage = on ? "Phone screen woken." : "Phone screen turned off."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func authorizeScreenAccessIfRequired(for deviceID: UUID) async -> Bool {
        guard isScreenAuthRequired else { return true }
        let deviceName = devices.first(where: { $0.id == deviceID })?.name ?? "Android Device"
        do {
            let granted = try await screenLockAuth.authenticateForScreenAccess(deviceName: deviceName)
            if !granted {
                errorMessage = "Authentication cancelled or failed."
            }
            return granted
        } catch {
            errorMessage = "Authentication cancelled or failed."
            return false
        }
    }

    public func toggleAutoConnect(deviceID: UUID) async {
        clearFeedback()
        await connectionManager.toggleAutoConnect(deviceID: deviceID)
    }

    public func updatePreferences(_ preferences: DisplayPreferences, for deviceID: UUID) async {
        await connectionManager.updatePreferences(deviceID: deviceID, preferences: preferences)
    }

    public func revokePairing(deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        isRecordingByDevice.removeValue(forKey: deviceID)
        do {
            try await connectionManager.revokePairing(deviceID: deviceID)
            syncSelectedDevice()
            statusMessage = "Device pairing revoked."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Clipboard, File Transfer, Screenshot & Recording

    public func pushMacClipboard(to deviceID: UUID) async {
        clearFeedback()
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            errorMessage = "Mac clipboard is empty or does not contain text."
            return
        }
        isPerformingAction = true
        defer { isPerformingAction = false }
        let result = await pushClipboardTextWithFallback(text, to: deviceID)
        if result.sent {
            statusMessage = result.viaCompanion
                ? "Pushed Mac clipboard to phone via Companion Bridge."
                : "Pushed Mac clipboard to phone."
        } else if let adbError = result.adbError {
            errorMessage = adbError.localizedDescription
        } else {
            errorMessage = "Device is not connected over ADB or Companion Bridge."
        }
    }

    private func pushClipboardTextWithFallback(
        _ text: String,
        to deviceID: UUID
    ) async -> (sent: Bool, viaCompanion: Bool, adbError: Error?) {
        var adbError: Error?
        if connectionManager.states[deviceID]?.isConnected == true {
            do {
                try await connectionManager.syncClipboardToDevice(deviceID: deviceID, text: text)
                return (true, false, nil)
            } catch {
                adbError = error
            }
        }

        if let device = devices.first(where: { $0.id == deviceID }),
           await companionBridgeService.sendClipboard(text, to: device) {
            isCompanionBridgeOnline = true
            return (true, true, nil)
        }

        return (false, false, adbError)
    }

    public func pullPhoneClipboard(from deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            if let text = try await connectionManager.pullClipboardFromDevice(deviceID: deviceID), !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                statusMessage = "Copied phone clipboard to Mac."
            } else {
                statusMessage = "Phone clipboard is empty."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func sendFileToPhone(deviceID: UUID) async {
        clearFeedback()
        let panel = NSOpenPanel()
        panel.title = "Send File to Phone"
        panel.message = "Choose a file to copy to /sdcard/Download/"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        guard panel.runModal() == .OK, let localURL = panel.url else { return }

        let remotePath = "/sdcard/Download/\(localURL.lastPathComponent)"
        isPerformingAction = true
        defer { isPerformingAction = false }
        fileTransferResetTask?.cancel()
        fileTransferLabel = "Sending \(localURL.lastPathComponent)..."
        fileTransferProgress = 0.0
        do {
            try await connectionManager.pushFile(deviceID: deviceID, localURL: localURL, remotePath: remotePath)
            fileTransferProgress = 1.0
            statusMessage = "Sent \(localURL.lastPathComponent) to \(remotePath)."
            scheduleFileTransferReset()
        } catch {
            fileTransferProgress = nil
            fileTransferLabel = nil
            errorMessage = error.localizedDescription
        }
    }

    public func pullFileFromPhone(deviceID: UUID, remotePath: String) async {
        clearFeedback()
        let trimmed = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Enter a remote file path on the phone (e.g. /sdcard/Download/file.txt)."
            return
        }

        let panel = NSSavePanel()
        panel.title = "Pull File from Phone"
        panel.nameFieldStringValue = URL(fileURLWithPath: trimmed).lastPathComponent

        guard panel.runModal() == .OK, let localURL = panel.url else { return }

        let filename = URL(fileURLWithPath: trimmed).lastPathComponent
        isPerformingAction = true
        defer { isPerformingAction = false }
        fileTransferResetTask?.cancel()
        fileTransferLabel = "Pulling \(filename)..."
        fileTransferProgress = 0.0
        do {
            try await connectionManager.pullFile(deviceID: deviceID, remotePath: trimmed, localURL: localURL)
            fileTransferProgress = 1.0
            statusMessage = "Saved file to \(localURL.lastPathComponent)."
            scheduleFileTransferReset()
        } catch {
            fileTransferProgress = nil
            fileTransferLabel = nil
            errorMessage = error.localizedDescription
        }
    }

    public func takeScreenshot(deviceID: UUID) async {
        clearFeedback()
        let timestamp = Self.filenameTimestampFormatter.string(from: Date())
        let panel = NSSavePanel()
        panel.title = "Save Phone Screenshot"
        panel.nameFieldStringValue = "TailDroid-Screenshot-\(timestamp).png"
        panel.allowedContentTypes = [.png]
        panel.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first

        guard panel.runModal() == .OK, let outputURL = panel.url else { return }

        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await connectionManager.captureScreenshot(deviceID: deviceID, outputURL: outputURL)
            statusMessage = "Saved screenshot to \(outputURL.lastPathComponent)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleRecording(deviceID: UUID) async {
        clearFeedback()
        let state = connectionManager.states[deviceID] ?? .disconnected
        guard case let .connected(_, target) = state else {
            errorMessage = "Connect the device before recording."
            return
        }

        if let existingURL = isRecordingByDevice[deviceID] {
            isPerformingAction = true
            defer { isPerformingAction = false }
            await scrcpyManager.stop(for: target)
            isRecordingByDevice.removeValue(forKey: deviceID)
            statusMessage = "Saved recording to \(existingURL.lastPathComponent)."
            return
        }

        let timestamp = Self.filenameTimestampFormatter.string(from: Date())
        let panel = NSSavePanel()
        panel.title = "Record Phone Screen"
        panel.nameFieldStringValue = "TailDroid-Recording-\(timestamp).mp4"
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first

        guard panel.runModal() == .OK, let recordURL = panel.url else { return }

        isPerformingAction = true
        defer { isPerformingAction = false }

        if scrcpyManager.isRunning(for: target) != nil {
            await scrcpyManager.stop(for: target)
        }

        do {
            try await connectionManager.openScreen(deviceID: deviceID, recordURL: recordURL)
            isRecordingByDevice[deviceID] = recordURL
            statusMessage = "Recording to \(recordURL.lastPathComponent)..."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Phase 1 Hardware Controls, APK Install & ADB Server

    public func sendKeyEvent(_ keyEvent: AndroidKeyEvent, to deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await connectionManager.sendKeyEvent(deviceID: deviceID, keyEvent: keyEvent)
            statusMessage = "Sent \(keyEvent.displayName)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func setAutoRotation(_ enabled: Bool, for deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await connectionManager.setAutoRotation(deviceID: deviceID, enabled: enabled)
            statusMessage = enabled ? "Auto-rotation enabled." : "Auto-rotation locked."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func installAPKWithPanel(for deviceID: UUID) async {
        clearFeedback()
        let panel = NSOpenPanel()
        panel.title = "Install Android APK"
        panel.message = "Choose an .apk file to install via adb install -r"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if let apkType = UTType(filenameExtension: "apk") {
            panel.allowedContentTypes = [apkType]
        }

        guard panel.runModal() == .OK, let apkURL = panel.url else { return }

        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await connectionManager.installAPK(deviceID: deviceID, apkURL: apkURL)
            statusMessage = "Installed \(apkURL.lastPathComponent)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func scheduleFileTransferReset() {
        fileTransferResetTask?.cancel()
        fileTransferResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            self?.fileTransferProgress = nil
            self?.fileTransferLabel = nil
        }
    }

    public func handleDroppedURLs(_ urls: [URL], for deviceID: UUID) async {
        guard !urls.isEmpty else { return }
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }

        fileTransferResetTask?.cancel()
        fileTransferProgress = 0.0

        var installedCount = 0
        var pushedCount = 0
        do {
            for (idx, url) in urls.enumerated() {
                let isAPK = url.pathExtension.lowercased() == "apk"
                let verb = isAPK ? "Installing" : "Sending"
                if urls.count > 1 {
                    fileTransferLabel = "\(verb) \(idx + 1)/\(urls.count): \(url.lastPathComponent)"
                } else {
                    fileTransferLabel = "\(verb) \(url.lastPathComponent)..."
                }
                if isAPK {
                    try await connectionManager.installAPK(deviceID: deviceID, apkURL: url)
                    installedCount += 1
                } else {
                    let remotePath = "/sdcard/Download/\(url.lastPathComponent)"
                    try await connectionManager.pushFile(deviceID: deviceID, localURL: url, remotePath: remotePath)
                    if autoOpenDroppedFiles {
                        try? await connectionManager.openRemoteFile(deviceID: deviceID, remotePath: remotePath)
                    }
                    pushedCount += 1
                }
                fileTransferProgress = Double(idx + 1) / Double(max(1, urls.count))
            }
            if installedCount > 0 && pushedCount > 0 {
                statusMessage = "Installed \(installedCount) APK(s) and sent \(pushedCount) file(s)."
            } else if installedCount > 0 {
                statusMessage = installedCount == 1
                    ? "Installed \(urls[0].lastPathComponent)."
                    : "Installed \(installedCount) APKs."
            } else if pushedCount > 0 {
                statusMessage = pushedCount == 1
                    ? "Sent \(urls[0].lastPathComponent) to /sdcard/Download/."
                    : "Sent \(pushedCount) files to /sdcard/Download/."
            }
            scheduleFileTransferReset()
        } catch {
            fileTransferProgress = nil
            fileTransferLabel = nil
            errorMessage = error.localizedDescription
        }
    }

    public func restartADBServer() async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        isRecordingByDevice.removeAll()
        do {
            try await connectionManager.restartADBServer()
            statusMessage = "ADB server restarted."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func enableZeroCableRebootReconnect() async {
        clearFeedback()
        guard let device = selectedDevice else {
            errorMessage = "No device selected."
            return
        }
        isPerformingAction = true
        defer { isPerformingAction = false }

        let granted = await connectionManager.grantCompanionAutoReconnect(deviceID: device.id)
        if granted {
            statusMessage = "Auto-Reconnect on Reboot enabled for \(device.name). Keep Companion Autostart enabled (e.g. on Vivo/Xiaomi)."
            return
        }

        // Failsafe: if Companion wasn't installed yet, try installing the bundled/downloaded APK
        // and granting permissions automatically over the active ADB connection.
        if let target = connectionManager.states[device.id]?.activeTarget,
           let apkURL = TailDroidAnywhereService.defaultCompanionAPKSearchPaths().first(where: {
               FileManager.default.fileExists(atPath: $0.path)
           }) {
            do {
                try await adbClient.installAPK(target: target, apkURL: apkURL)
                try await adbClient.grantAllCompanionPermissions(
                    target: target,
                    packageName: TailDroidAnywhereService.companionPackage
                )
                statusMessage = "Installed TailDroid Companion & enabled Auto-Reconnect on \(device.name)."
                return
            } catch {
                errorMessage = "Companion install/permission grant failed: \(error.localizedDescription)"
                return
            }
        }

        errorMessage = "Could not enable Auto-Reconnect on Reboot. Tap 'Update Companion' to push the Companion APK first."
    }

    public func refreshCompanionBridgeStatus() async {
        guard let device = selectedDevice else {
            isCompanionBridgeOnline = false
            return
        }
        isCompanionBridgeOnline = await companionBridgeService.activeSession(for: device) != nil
    }

    public func wakeWirelessADBViaCompanion() async {
        clearFeedback()
        guard let device = selectedDevice else {
            errorMessage = "No device selected."
            return
        }
        isPerformingAction = true
        defer { isPerformingAction = false }

        let sent = await companionBridgeService.sendEnableWirelessADB(to: device)
        if sent {
            statusMessage = "Sent Wireless ADB wake signal to \(device.name) via Companion Bridge."
        } else {
            errorMessage = "Could not reach \(device.name) over Companion Bridge. Ensure TailDroid Companion is running on the phone."
        }
    }

    // MARK: - Phase 3 Continuity & Pinned App Launcher

    public func setAutoClipboardSyncEnabled(_ enabled: Bool) {
        clearFeedback()
        autoClipboardSyncEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.autoClipboardSyncKey)
        startClipboardSyncLoop()
        statusMessage = enabled ? "Auto clipboard sync enabled." : "Auto clipboard sync disabled."
    }

    public func setAutoOpenDroppedFiles(_ enabled: Bool) {
        autoOpenDroppedFiles = enabled
        UserDefaults.standard.set(enabled, forKey: Self.autoOpenDroppedFilesKey)
    }

    private func startClipboardSyncLoop() {
        clipboardSyncTask?.cancel()
        clipboardSyncTask = nil
        guard autoClipboardSyncEnabled else { return }

        clipboardSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { break }
                if let device = self.selectedDevice,
                   self.selectedState.isConnected || self.isCompanionBridgeOnline {
                    let currentChangeCount = NSPasteboard.general.changeCount
                    if currentChangeCount != self.lastPasteboardChangeCount {
                        self.lastPasteboardChangeCount = currentChangeCount
                        if let text = NSPasteboard.general.string(forType: .string),
                           !text.isEmpty,
                           text != self.lastSyncedClipboardText {
                            self.lastSyncedClipboardText = text
                            _ = await self.pushClipboardTextWithFallback(text, to: device.id)
                        }
                    } else if self.selectedState.isConnected,
                              let remoteText = try? await self.connectionManager.pullClipboardFromDevice(deviceID: device.id),
                              !remoteText.isEmpty,
                              remoteText != self.lastSyncedClipboardText,
                              remoteText != NSPasteboard.general.string(forType: .string) {
                        self.lastSyncedClipboardText = remoteText
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(remoteText, forType: .string)
                        self.lastPasteboardChangeCount = NSPasteboard.general.changeCount
                    }
                }
            }
        }
    }

    public func setNotificationMirroringEnabled(_ enabled: Bool, for deviceID: UUID) async {
        clearFeedback()
        guard var device = devices.first(where: { $0.id == deviceID }) else { return }

        if enabled {
            let granted = await notificationMirrorService.requestAuthorization()
            if !granted && Bundle.main.bundleIdentifier != nil {
                errorMessage = "Enable notifications for TailDroid in System Settings."
            }
        }

        device.preferences.notificationMirroring = enabled
        await connectionManager.updatePreferences(deviceID: deviceID, preferences: device.preferences)
        syncContinuityServices()
        statusMessage = enabled ? "Notification mirroring enabled." : "Notification mirroring disabled."
    }

    public func launchPinnedApp(_ app: PinnedApp, deviceID: UUID) async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }
        do {
            try await connectionManager.launchApp(
                deviceID: deviceID,
                packageName: app.packageName,
                launchScrcpy: true
            )
            statusMessage = "Launched \(app.name)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func pinApp(name: String, packageName: String, deviceID: UUID) async {
        clearFeedback()
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPackage = packageName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedPackage.isEmpty else {
            errorMessage = "Enter both an app name and Android package name."
            return
        }
        guard let device = devices.first(where: { $0.id == deviceID }) else { return }

        var updated = device.pinnedApps
        if !updated.contains(where: { $0.packageName == trimmedPackage }) {
            updated.append(PinnedApp(name: trimmedName, packageName: trimmedPackage))
            await connectionManager.updatePinnedApps(deviceID: deviceID, pinnedApps: updated)
            statusMessage = "Pinned \(trimmedName)."
        }
    }

    public func unpinApp(id: UUID, deviceID: UUID) async {
        clearFeedback()
        guard let device = devices.first(where: { $0.id == deviceID }) else { return }
        let updated = device.pinnedApps.filter { $0.id != id }
        await connectionManager.updatePinnedApps(deviceID: deviceID, pinnedApps: updated)
    }

    public func loadInstalledPackages(for deviceID: UUID) async -> [String] {
        (try? await connectionManager.listInstalledPackages(deviceID: deviceID)) ?? []
    }

    private func syncContinuityServices() {
        let connectedDevices = devices.filter { connectionManager.states[$0.id]?.isConnected == true }

        if isAutoClipboardSyncEnabled,
           let activeDevice = selectedDevice,
           connectionManager.states[activeDevice.id]?.isConnected == true {
            if !clipboardSyncWatcher.isRunning {
                let targetID = activeDevice.id
                clipboardSyncWatcher.start(
                    interval: 2.0,
                    onMacClipboardChanged: { [weak self] text in
                        Task { @MainActor [weak self] in
                            _ = await self?.pushClipboardTextWithFallback(text, to: targetID)
                        }
                    },
                    pullDeviceClipboard: { [weak self] in
                        try? await self?.connectionManager.pullClipboardFromDevice(deviceID: targetID)
                    }
                )
            }
        } else if clipboardSyncWatcher.isRunning {
            clipboardSyncWatcher.stop()
        }

        let mirrorTargets = connectedDevices.filter { $0.preferences.notificationMirroring }
        if mirrorTargets.isEmpty {
            notificationPollingTask?.cancel()
            notificationPollingTask = nil
        } else if notificationPollingTask == nil {
            notificationPollingTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { break }
                    let targets = self.devices.filter {
                        self.connectionManager.states[$0.id]?.isConnected == true
                            && $0.preferences.notificationMirroring
                    }
                    if targets.isEmpty { break }

                    for device in targets {
                        if let items = try? await self.connectionManager.fetchNotifications(deviceID: device.id) {
                            self.notificationMirrorService.publishNewNotifications(
                                items,
                                deviceID: device.id,
                                deviceName: device.name
                            )
                        }
                    }

                    try? await Task.sleep(for: .seconds(8))
                }
            }
        }
    }

    public func clearFeedback() {
        statusMessage = nil
        errorMessage = nil
    }

    // MARK: - Helpers

    private func syncSelectedDevice() {
        if let selectedDeviceID, devices.contains(where: { $0.id == selectedDeviceID }) {
            return
        }
        selectedDeviceID = devices.first?.id
    }

    private static let filenameTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }()
}
