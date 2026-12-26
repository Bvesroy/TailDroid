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
}
