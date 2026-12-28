import Foundation
import Testing
@testable import TailDroidCore

private final class CallbackRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _beaconUpdates: [ADBBeaconAnnouncement] = []
    private var _clipboards: [String] = []
    private var _urls: [String] = []

    var beaconUpdates: [ADBBeaconAnnouncement] {
        lock.withLock { _beaconUpdates }
    }

    var clipboards: [String] {
        lock.withLock { _clipboards }
    }

    var urls: [String] {
        lock.withLock { _urls }
    }

    func recordBeacon(_ announcement: ADBBeaconAnnouncement) {
        lock.withLock { _beaconUpdates.append(announcement) }
    }

    func recordClipboard(_ text: String) {
        lock.withLock { _clipboards.append(text) }
    }

    func recordURL(_ urlString: String) {
        lock.withLock { _urls.append(urlString) }
    }
}

@Suite("CompanionBridgeTests")
struct CompanionBridgeTests {
    // MARK: - 1. Codable Round-Trip

    @Test("CompanionBridgeMessage Codable round-trip preserves all message types and fields")
    func messageCodableRoundTrip() throws {
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let cases: [(CompanionMessageType, Int, String?)] = [
            (.heartbeat, 5555, nil),
            (.adbPortUpdate, 41234, nil),
            (.enableWirelessADB, 5555, "enable"),
            (.urlHandoff, 5555, "https://tailscale.com/docs"),
            (.clipboardSync, 5555, "hello from android")
        ]

        for (type, port, payload) in cases {
            let original = CompanionBridgeMessage(
                type: type,
                deviceName: "Work Pixel",
                model: "Pixel 8 Pro",
                localIP: "192.168.10.25",
                tailscaleIP: "100.64.0.12",
                adbPort: port,
                payload: payload,
                timestamp: fixedDate
            )

            let data = try encoder.encode(original)
            let decoded = try decoder.decode(CompanionBridgeMessage.self, from: data)

            #expect(decoded.type == original.type)
            #expect(decoded.deviceName == original.deviceName)
            #expect(decoded.model == original.model)
            #expect(decoded.localIP == original.localIP)
            #expect(decoded.tailscaleIP == original.tailscaleIP)
            #expect(decoded.adbPort == original.adbPort)
            #expect(decoded.payload == original.payload)
            #expect(decoded.timestamp == original.timestamp)
        }
    }

    // MARK: - 2. Session Matching & Expiration

    @Test("activeSession matches PairedDevice by model or name case-insensitively")
    func activeSessionMatchesByModelOrNameCaseInsensitive() async {
        let service = CompanionBridgeService()
        let now = Date()

        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .heartbeat,
            deviceName: "Work Pixel",
            model: "Pixel 8 Pro",
            localIP: "192.168.10.25",
            tailscaleIP: "100.64.0.12",
            adbPort: 41234,
            payload: nil,
            timestamp: now
        ))

        let matchedByModel = PairedDevice(
            serial: "HW-MODEL-MATCH",
            hardwareSerial: "HW-MODEL-MATCH",
            name: "Different Name",
            model: "pixel 8 pro",
            adbPort: 5555,
            isPaired: true
        )
        let modelSession = await service.activeSession(for: matchedByModel, maxAge: 300)
        #expect(modelSession != nil)
        #expect(modelSession?.localIP == "192.168.10.25")
        #expect(modelSession?.tailscaleIP == "100.64.0.12")
        #expect(modelSession?.adbPort == 41234)

        let matchedByName = PairedDevice(
            serial: "HW-NAME-MATCH",
            hardwareSerial: "HW-NAME-MATCH",
            name: "WORK PIXEL",
            model: "Unknown Model",
            adbPort: 5555,
            isPaired: true
        )
        let nameSession = await service.activeSession(for: matchedByName, maxAge: 300)
        #expect(nameSession != nil)
        #expect(nameSession?.localIP == "192.168.10.25")
        #expect(nameSession?.tailscaleIP == "100.64.0.12")
        #expect(nameSession?.adbPort == 41234)
    }

    @Test("activeSession rejects expired sessions beyond maxAge")
    func activeSessionRejectsExpiredSessions() async {
        let service = CompanionBridgeService()
        let expiredTimestamp = Date().addingTimeInterval(-600)

        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .heartbeat,
            deviceName: "Pixel 8",
            model: "Pixel 8",
            localIP: "192.168.1.77",
            tailscaleIP: nil,
            adbPort: 40001,
            payload: nil,
            timestamp: expiredTimestamp
        ))

        let device = PairedDevice(
            serial: "HW-EXPIRED",
            hardwareSerial: "HW-EXPIRED",
            name: "Pixel 8",
            model: "Pixel 8",
            adbPort: 5555,
            isPaired: true
        )

        let session = await service.activeSession(for: device, maxAge: 300)
        #expect(session == nil)
    }

    // MARK: - 3. Validation (IPs & Ports)

    @Test("ingestMessageForTesting rejects public non-LAN/non-Tailscale IPs and invalid adbPort")
    func ingestRejectsPublicIPsAndInvalidPorts() async {
        let service = CompanionBridgeService()
        let now = Date()

        // Public localIP
        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .adbPortUpdate,
            deviceName: "Public Local",
            model: "Public Local Model",
            localIP: "8.8.8.8",
            tailscaleIP: nil,
            adbPort: 5555,
            payload: nil,
            timestamp: now
        ))

        // Public tailscaleIP
        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .adbPortUpdate,
            deviceName: "Public Tailscale",
            model: "Public Tailscale Model",
            localIP: nil,
            tailscaleIP: "1.1.1.1",
            adbPort: 5555,
            payload: nil,
            timestamp: now
        ))

        // Invalid adbPort: 0
        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .adbPortUpdate,
            deviceName: "Zero Port",
            model: "Zero Port Model",
            localIP: "192.168.1.50",
            tailscaleIP: nil,
            adbPort: 0,
            payload: nil,
            timestamp: now
        ))

        // Invalid adbPort: 70000
        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .adbPortUpdate,
            deviceName: "High Port",
            model: "High Port Model",
            localIP: "192.168.1.51",
            tailscaleIP: nil,
            adbPort: 70000,
            payload: nil,
            timestamp: now
        ))

        let publicLocalSession = await service.activeSession(
            for: PairedDevice(serial: "S1", name: "Public Local", model: "Public Local Model"),
            maxAge: 300
        )
        #expect(publicLocalSession?.localIP == nil)

        let publicTailscaleSession = await service.activeSession(
            for: PairedDevice(serial: "S2", name: "Public Tailscale", model: "Public Tailscale Model"),
            maxAge: 300
        )
        #expect(publicTailscaleSession?.tailscaleIP == nil)

        let zeroPortSession = await service.activeSession(
            for: PairedDevice(serial: "S3", name: "Zero Port", model: "Zero Port Model"),
            maxAge: 300
        )
        #expect(zeroPortSession?.adbPort == nil)

        let highPortSession = await service.activeSession(
            for: PairedDevice(serial: "S4", name: "High Port", model: "High Port Model"),
            maxAge: 300
        )
        #expect(highPortSession?.adbPort == nil)
    }

    // MARK: - 4. Callbacks

    @Test("ingestMessageForTesting invokes onBeaconUpdate, onClipboard, and onURL callbacks")
    func ingestInvokesCallbacksAccurately() async {
        let service = CompanionBridgeService()
        let recorder = CallbackRecorder()
        let now = Date()

        await service.setCallbacks(
            onBeaconUpdate: { announcement in
                recorder.recordBeacon(announcement)
            },
            onClipboard: { text in
                recorder.recordClipboard(text)
            },
            onURL: { url in
                recorder.recordURL("\(url)")
            }
        )

        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .adbPortUpdate,
            deviceName: "Pixel 8 Pro",
            model: "Pixel 8 Pro",
            localIP: "192.168.1.88",
            tailscaleIP: "100.64.0.88",
            adbPort: 42345,
            payload: nil,
            timestamp: now
        ))

        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .clipboardSync,
            deviceName: "Pixel 8 Pro",
            model: "Pixel 8 Pro",
            localIP: "192.168.1.88",
            tailscaleIP: "100.64.0.88",
            adbPort: nil,
            payload: "copied-token-123",
            timestamp: now
        ))

        await service.ingestMessageForTesting(CompanionBridgeMessage(
            type: .urlHandoff,
            deviceName: "Pixel 8 Pro",
            model: "Pixel 8 Pro",
            localIP: "192.168.1.88",
            tailscaleIP: "100.64.0.88",
            adbPort: nil,
            payload: "https://example.com/handoff",
            timestamp: now
        ))

        #expect(recorder.beaconUpdates.count == 1)
        #expect(recorder.beaconUpdates.first?.adbPort == 42345)
        #expect(recorder.beaconUpdates.first?.localIP == "192.168.1.88")
        #expect(recorder.clipboards == ["copied-token-123"])
        #expect(recorder.urls == ["https://example.com/handoff"])
    }
}
