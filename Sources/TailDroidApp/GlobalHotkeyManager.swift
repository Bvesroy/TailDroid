import Carbon
import Combine
import Foundation

/// Represents a configurable global hotkey binding.
public struct HotkeyBinding: Codable, Sendable, Equatable {
    public let id: UInt32
    public var keyCode: UInt32
    public var modifiers: UInt32
    public var label: String

    public init(id: UInt32, keyCode: UInt32, modifiers: UInt32, label: String) {
        self.id = id
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }
}

/// Manages global hotkeys for TailDroid (`⌘⇧P` screen toggle, `⌘⇧C` phone dialer, `⌘⇧L` handoff, `⌘⇧M` macro, `⌘⇧B` bubble launcher, `⌘⇧R` radial menu) using Carbon's EventHotKey API.
@MainActor
public final class GlobalHotkeyManager: ObservableObject {
    @Published public private(set) var isRegistered: Bool = false
    @Published public private(set) var bindings: [HotkeyBinding] = [
        HotkeyBinding(id: GlobalHotkeyManager.screenHotKeyID, keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧P"),
        HotkeyBinding(id: GlobalHotkeyManager.dialerHotKeyID, keyCode: UInt32(kVK_ANSI_C), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧C"),
        HotkeyBinding(id: GlobalHotkeyManager.handoffHotKeyID, keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧L"),
        HotkeyBinding(id: GlobalHotkeyManager.macroHotKeyID, keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧M"),
        HotkeyBinding(id: GlobalHotkeyManager.bubbleHotKeyID, keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧B"),
        HotkeyBinding(id: GlobalHotkeyManager.radialHotKeyID, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(cmdKey | shiftKey), label: "⌘⇧R"),
    ]

    public var onTrigger: (@MainActor () -> Void)?
    public var onDialerTrigger: (@MainActor () -> Void)?
    public var onHandoffTrigger: (@MainActor () -> Void)?
    public var onMacroTrigger: (@MainActor () -> Void)?
    public var onBubbleLauncherTrigger: (@MainActor () -> Void)?
    public var onRadialMenuTrigger: (@MainActor () -> Void)?

    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var dialerHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var handoffHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var macroHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var bubbleHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var radialHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?

    private nonisolated static let hotKeySignature: OSType = 0x5444_5244 // "TDRD"
    private nonisolated static let screenHotKeyID: UInt32 = 1
    private nonisolated static let dialerHotKeyID: UInt32 = 2
    private nonisolated static let handoffHotKeyID: UInt32 = 3
    private nonisolated static let macroHotKeyID: UInt32 = 4
    private nonisolated static let bubbleHotKeyID: UInt32 = 5
    public nonisolated static let radialHotKeyID: UInt32 = 6

    public init(
        onTrigger: (@MainActor () -> Void)? = nil,
        onDialerTrigger: (@MainActor () -> Void)? = nil,
        onHandoffTrigger: (@MainActor () -> Void)? = nil,
        onMacroTrigger: (@MainActor () -> Void)? = nil,
        onBubbleLauncherTrigger: (@MainActor () -> Void)? = nil,
        onRadialMenuTrigger: (@MainActor () -> Void)? = nil
    ) {
        self.onTrigger = onTrigger
        self.onDialerTrigger = onDialerTrigger
        self.onHandoffTrigger = onHandoffTrigger
        self.onMacroTrigger = onMacroTrigger
        self.onBubbleLauncherTrigger = onBubbleLauncherTrigger
        self.onRadialMenuTrigger = onRadialMenuTrigger
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let dialerHotKeyRef {
            UnregisterEventHotKey(dialerHotKeyRef)
        }
        if let handoffHotKeyRef {
            UnregisterEventHotKey(handoffHotKeyRef)
        }
        if let macroHotKeyRef {
            UnregisterEventHotKey(macroHotKeyRef)
        }
        if let bubbleHotKeyRef {
            UnregisterEventHotKey(bubbleHotKeyRef)
        }
        if let radialHotKeyRef {
            UnregisterEventHotKey(radialHotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    /// Checks if a key code and modifier combination conflicts with an existing binding.
    public func hasConflict(keyCode: UInt32, modifiers: UInt32, excludingID: UInt32? = nil) -> HotkeyBinding? {
        bindings.first { binding in
            binding.id != excludingID && binding.keyCode == keyCode && binding.modifiers == modifiers
        }
    }

    /// Updates a hotkey binding if it does not conflict with another binding, then re-registers hotkeys if active.
    @discardableResult
    public func updateBinding(id: UInt32, keyCode: UInt32, modifiers: UInt32, label: String) -> Bool {
        if hasConflict(keyCode: keyCode, modifiers: modifiers, excludingID: id) != nil {
            return false
        }
        guard let index = bindings.firstIndex(where: { $0.id == id }) else {
            return false
        }
        bindings[index] = HotkeyBinding(id: id, keyCode: keyCode, modifiers: modifiers, label: label)
        if isRegistered {
            unregister()
            return register()
        }
        return true
    }

    /// Registers global hotkeys (`⌘⇧P`, `⌘⇧C`, `⌘⇧L`, `⌘⇧M`) with the application event target.
    @discardableResult
    public func register() -> Bool {
        if isRegistered {
            return true
        }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        var installedHandler: EventHandlerRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.hotKeyEventHandler,
            1,
            &eventType,
            userData,
            &installedHandler
        )

        guard handlerStatus == noErr, let installedHandler else {
            return false
        }

        let screenBinding = binding(for: Self.screenHotKeyID, defaultKeyCode: UInt32(kVK_ANSI_P))
        let screenID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.screenHotKeyID)
        var registeredScreen: EventHotKeyRef?
        let screenStatus = RegisterEventHotKey(
            screenBinding.keyCode,
            screenBinding.modifiers,
            screenID,
            GetApplicationEventTarget(),
            0,
            &registeredScreen
        )

        guard screenStatus == noErr, let registeredScreen else {
            RemoveEventHandler(installedHandler)
            return false
        }

        let dialerBinding = binding(for: Self.dialerHotKeyID, defaultKeyCode: UInt32(kVK_ANSI_C))
        let dialerID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.dialerHotKeyID)
        var registeredDialer: EventHotKeyRef?
        _ = RegisterEventHotKey(
            dialerBinding.keyCode,
            dialerBinding.modifiers,
            dialerID,
            GetApplicationEventTarget(),
            0,
            &registeredDialer
        )

        let handoffBinding = binding(for: Self.handoffHotKeyID, defaultKeyCode: UInt32(kVK_ANSI_L))
        let handoffID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.handoffHotKeyID)
        var registeredHandoff: EventHotKeyRef?
        _ = RegisterEventHotKey(
            handoffBinding.keyCode,
            handoffBinding.modifiers,
            handoffID,
            GetApplicationEventTarget(),
            0,
            &registeredHandoff
        )

        let macroBinding = binding(for: Self.macroHotKeyID, defaultKeyCode: UInt32(kVK_ANSI_M))
        let macroID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.macroHotKeyID)
        var registeredMacro: EventHotKeyRef?
        _ = RegisterEventHotKey(
            macroBinding.keyCode,
            macroBinding.modifiers,
            macroID,
            GetApplicationEventTarget(),
            0,
            &registeredMacro
        )

        let bubbleBinding = binding(for: Self.bubbleHotKeyID, defaultKeyCode: UInt32(kVK_ANSI_B))
        let bubbleID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.bubbleHotKeyID)
        var registeredBubble: EventHotKeyRef?
        _ = RegisterEventHotKey(
            bubbleBinding.keyCode,
            bubbleBinding.modifiers,
            bubbleID,
            GetApplicationEventTarget(),
            0,
            &registeredBubble
        )

        let radialBinding = binding(for: Self.radialHotKeyID, defaultKeyCode: UInt32(kVK_ANSI_R))
        let radialID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.radialHotKeyID)
        var registeredRadial: EventHotKeyRef?
        _ = RegisterEventHotKey(
            radialBinding.keyCode,
            radialBinding.modifiers,
            radialID,
            GetApplicationEventTarget(),
            0,
            &registeredRadial
        )

        self.eventHandlerRef = installedHandler
        self.hotKeyRef = registeredScreen
        self.dialerHotKeyRef = registeredDialer
        self.handoffHotKeyRef = registeredHandoff
        self.macroHotKeyRef = registeredMacro
        self.bubbleHotKeyRef = registeredBubble
        self.radialHotKeyRef = registeredRadial
        self.isRegistered = true
        return true
    }

    private func binding(for id: UInt32, defaultKeyCode: UInt32) -> (keyCode: UInt32, modifiers: UInt32) {
        if let existing = bindings.first(where: { $0.id == id }) {
            return (existing.keyCode, existing.modifiers)
        }
        return (defaultKeyCode, UInt32(cmdKey | shiftKey))
    }

    /// Unregisters all global hotkeys and removes the Carbon event handler.
    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let dialerHotKeyRef {
            UnregisterEventHotKey(dialerHotKeyRef)
            self.dialerHotKeyRef = nil
        }
        if let handoffHotKeyRef {
            UnregisterEventHotKey(handoffHotKeyRef)
            self.handoffHotKeyRef = nil
        }
        if let macroHotKeyRef {
            UnregisterEventHotKey(macroHotKeyRef)
            self.macroHotKeyRef = nil
        }
        if let bubbleHotKeyRef {
            UnregisterEventHotKey(bubbleHotKeyRef)
            self.bubbleHotKeyRef = nil
        }
        if let radialHotKeyRef {
            UnregisterEventHotKey(radialHotKeyRef)
            self.radialHotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        isRegistered = false
    }

    private nonisolated static let hotKeyEventHandler: EventHandlerUPP = { _, event, userData in
        guard let userData, let event else {
            return OSStatus(eventNotHandledErr)
        }

        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )

        guard status == noErr, hotKeyID.signature == hotKeySignature else {
            return OSStatus(eventNotHandledErr)
        }

        let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
        let triggeredID = hotKeyID.id
        Task { @MainActor in
            switch triggeredID {
            case GlobalHotkeyManager.dialerHotKeyID:
                manager.onDialerTrigger?()
            case GlobalHotkeyManager.handoffHotKeyID:
                manager.onHandoffTrigger?()
            case GlobalHotkeyManager.macroHotKeyID:
                manager.onMacroTrigger?()
            case GlobalHotkeyManager.bubbleHotKeyID:
                manager.onBubbleLauncherTrigger?()
            case GlobalHotkeyManager.radialHotKeyID:
                manager.onRadialMenuTrigger?()
            default:
                manager.onTrigger?()
            }
        }
        return noErr
    }
}
