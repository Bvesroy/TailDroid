import Carbon
import Combine
import Foundation

/// Manages global hotkeys for TailDroid (`⌘⇧P` screen toggle, `⌘⇧C` phone dialer) using Carbon's EventHotKey API.
@MainActor
public final class GlobalHotkeyManager: ObservableObject {
    @Published public private(set) var isRegistered: Bool = false

    public var onTrigger: (@MainActor () -> Void)?
    public var onDialerTrigger: (@MainActor () -> Void)?

    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var dialerHotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?

    private nonisolated static let hotKeySignature: OSType = 0x5444_5244 // "TDRD"
    private nonisolated static let screenHotKeyID: UInt32 = 1
    private nonisolated static let dialerHotKeyID: UInt32 = 2

    public init(
        onTrigger: (@MainActor () -> Void)? = nil,
        onDialerTrigger: (@MainActor () -> Void)? = nil
    ) {
        self.onTrigger = onTrigger
        self.onDialerTrigger = onDialerTrigger
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let dialerHotKeyRef {
            UnregisterEventHotKey(dialerHotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    /// Registers global hotkeys (`⌘⇧P` and `⌘⇧C`) with the application event target.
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

        let screenID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.screenHotKeyID)
        var registeredScreen: EventHotKeyRef?
        let screenStatus = RegisterEventHotKey(
            UInt32(kVK_ANSI_P),
            UInt32(cmdKey | shiftKey),
            screenID,
            GetApplicationEventTarget(),
            0,
            &registeredScreen
        )

        guard screenStatus == noErr, let registeredScreen else {
            RemoveEventHandler(installedHandler)
            return false
        }

        let dialerID = EventHotKeyID(signature: Self.hotKeySignature, id: Self.dialerHotKeyID)
        var registeredDialer: EventHotKeyRef?
        _ = RegisterEventHotKey(
            UInt32(kVK_ANSI_C),
            UInt32(cmdKey | shiftKey),
            dialerID,
            GetApplicationEventTarget(),
            0,
            &registeredDialer
        )

        self.eventHandlerRef = installedHandler
        self.hotKeyRef = registeredScreen
        self.dialerHotKeyRef = registeredDialer
        self.isRegistered = true
        return true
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
            if triggeredID == GlobalHotkeyManager.dialerHotKeyID {
                manager.onDialerTrigger?()
            } else {
                manager.onTrigger?()
            }
        }
        return noErr
    }
}
