import Foundation
import Testing
@testable import TailDroidCore

@Suite("CallSchedulerTests")
@MainActor
struct CallSchedulerTests {
    @Test
    func autoCallsNextNumberAfterHangup() async throws {
        let engine = CallSchedulerEngine(
            pollIntervalNs: 10_000_000,
            postHangupCooldownNs: 10_000_000,
            dialGraceIterations: 1
        )
        engine.enqueueBulk("+15551110001, +15551110002")
        #expect(engine.queue.count == 2)

        var dialed: [String] = []
        var callPollIndex = 0
        let pollSequence: [IncomingCallState] = [
            .offhook, .idle,
            .offhook, .idle
        ]

        engine.start(
            deviceID: UUID(),
            useMacAudio: true,
            placeCall: { _, number, _ in
                dialed.append(number)
            },
            fetchCallState: { _ in
                defer { callPollIndex += 1 }
                return callPollIndex < pollSequence.count ? pollSequence[callPollIndex] : .idle
            }
        )

        let deadline = Date().addingTimeInterval(3.0)
        while engine.isRunning && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        #expect(!engine.isRunning)
        #expect(dialed == ["+15551110001", "+15551110002"])
        #expect(engine.queue.allSatisfy { $0.status == .completed })
    }

    @Test
    func scheduledCallWaitsUntilTargetTimeAndStopCancelsCleanly() async throws {
        let engine = CallSchedulerEngine(
            pollIntervalNs: 20_000_000,
            postHangupCooldownNs: 10_000_000,
            dialGraceIterations: 1
        )
        engine.enqueue(phoneNumber: "+15559998888", scheduledAt: Date().addingTimeInterval(30))

        var dialed: [String] = []
        engine.start(
            deviceID: UUID(),
            useMacAudio: false,
            placeCall: { _, number, _ in dialed.append(number) },
            fetchCallState: { _ in .idle }
        )

        try await Task.sleep(nanoseconds: 60_000_000)
        #expect(engine.isRunning)
        #expect(engine.queue.first?.status == .waitingForTime)
        #expect(dialed.isEmpty)

        engine.stop()
        #expect(!engine.isRunning)
        #expect(engine.queue.first?.status == .cancelled)
    }

    @Test
    func enqueueResolvedResolvesNamesAndAttachesLabelsForNumbers() {
        let contacts = [
            AndroidContact(id: "1", name: "Alice", number: "+15551000001"),
            AndroidContact(id: "2", name: "Alice Cooper", number: "+15551000002"),
            AndroidContact(id: "3", name: "Bob Builder", number: "+15551000003"),
            AndroidContact(id: "4", name: "Charlie Chaplin", number: "(555) 100-0004"),
            AndroidContact(id: "5", name: "Dana Scully", number: "+15551000005")
        ]

        let engine = CallSchedulerEngine()
        let scheduled = Date().addingTimeInterval(60)
        engine.enqueueResolved(
            "alice, bob; chaplin\n555-100-0005, +15559990000\n  , unknownPerson",
            contacts: contacts,
            scheduledAt: scheduled
        )

        #expect(engine.queue.count == 5)

        #expect(engine.queue[0].phoneNumber == "+15551000001")
        #expect(engine.queue[0].label == "Alice")
        #expect(engine.queue[0].scheduledAt == scheduled)

        #expect(engine.queue[1].phoneNumber == "+15551000003")
        #expect(engine.queue[1].label == "Bob Builder")

        #expect(engine.queue[2].phoneNumber == "(555) 100-0004")
        #expect(engine.queue[2].label == "Charlie Chaplin")

        #expect(engine.queue[3].phoneNumber == "555-100-0005")
        #expect(engine.queue[3].label == "Dana Scully")

        #expect(engine.queue[4].phoneNumber == "+15559990000")
        #expect(engine.queue[4].label == nil)
    }

    @Test
    func parseCallStateHandlesDualSimSlotsWithoutOverwritingActiveOrRinging() {
        let ringingDualSimDump = """
        Phone Id=0
          mCallState=1
          mCallIncomingNumber=+15551234567
        Phone Id=1
          mCallState=0
          mCallIncomingNumber=
        """
        #expect(ADBClient.parseCallState(from: ringingDualSimDump) == .ringing(number: "+15551234567"))

        let offhookDualSimDump = """
        Phone Id=0
          mCallState=2
        Phone Id=1
          mCallState=0
        """
        #expect(ADBClient.parseCallState(from: offhookDualSimDump) == .offhook)
    }
}
