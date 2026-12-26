import Foundation

/// Executes recorded or authored Android UI automation macros over ADB.
public protocol MacroExecuting: Sendable {
    func execute(
        macro: MacroDefinition,
        target: String,
        displayWidth: Int,
        displayHeight: Int,
        onProgress: (@Sendable (MacroPlaybackState) -> Void)?
    ) async throws
    func cancel() async
    func currentState() async -> MacroPlaybackState
}

public extension MacroExecuting {
    func execute(
        macro: MacroDefinition,
        target: String,
        displayWidth: Int,
        displayHeight: Int
    ) async throws {
        try await execute(
            macro: macro,
            target: target,
            displayWidth: displayWidth,
            displayHeight: displayHeight,
            onProgress: nil
        )
    }
}

/// Manages floating Android app bubble sessions on macOS.
public protocol AppBubbleManaging: Sendable {
    func launchBubble(
        deviceID: UUID,
        target: String,
        preferences: AppBubblePreferences
    ) async throws -> FloatingAppSession
    func stopBubble(sessionID: UUID) async
    func stopAllBubbles() async
    func activeSessions() async -> [FloatingAppSession]
    func session(id: UUID) async -> FloatingAppSession?
}

/// Coordinates cross-device URL and activity handoff between macOS and Android.
public protocol HandoffServing: Sendable {
    func sendToAndroid(
        url: URL,
        target: String,
        sourceApp: String?,
        deviceID: UUID?
    ) async throws -> HandoffPayload
    func handleIncomingFromAndroid(
        payload: HandoffPayload,
        preferences: HandoffPreferences
    ) async throws
    func recentPayloads() async -> [HandoffPayload]
}

/// Probes and controls Android Wi-Fi hotspot / tethering state over ADB.
public protocol HotspotControlling: Sendable {
    func probeState(target: String) async throws -> HotspotState
    func setEnabled(_ enabled: Bool, target: String) async throws -> HotspotState
    func openTetheringSettings(target: String) async throws
}
