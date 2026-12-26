import Foundation
import Testing
@testable import TailDroidCore

final class BackoffAndPriorityTests {

    // MARK: - BackoffScheduler

    @Test
    func backoffSchedulerExponentialGrowthAndMaxDelayCap() {
        let scheduler = BackoffScheduler(
            baseDelay: 2.0,
            maxDelay: 30.0,
            multiplier: 2.0,
            jitterFraction: 0.2,
            maxConsecutiveAttempts: 10
        )

        // Zero jitter: 2, 4, 8, 16, 30 (capped), 30 (capped)
        #expect(abs(scheduler.delay(forAttempt: 1, jitterFactor: 0.0) - 2.0) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 2, jitterFactor: 0.0) - 4.0) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 3, jitterFactor: 0.0) - 8.0) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 4, jitterFactor: 0.0) - 16.0) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 5, jitterFactor: 0.0) - 30.0) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 10, jitterFactor: 0.0) - 30.0) < 0.0001)
    }

    @Test
    func backoffSchedulerJitterBounds() {
        let scheduler = BackoffScheduler(
            baseDelay: 10.0,
            maxDelay: 100.0,
            multiplier: 2.0,
            jitterFraction: 0.25,
            maxConsecutiveAttempts: 5
        )

        // Attempt 1 base is 10s, +/- 25% -> [7.5, 12.5]
        #expect(abs(scheduler.delay(forAttempt: 1, jitterFactor: -1.0) - 7.5) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 1, jitterFactor: 1.0) - 12.5) < 0.0001)
        // Out-of-range jitter factors are clamped to [-1.0, 1.0]
        #expect(abs(scheduler.delay(forAttempt: 1, jitterFactor: -5.0) - 7.5) < 0.0001)
        #expect(abs(scheduler.delay(forAttempt: 1, jitterFactor: 5.0) - 12.5) < 0.0001)

        // Randomized calls always stay within [base*(1-jitter), base*(1+jitter)]
        for _ in 0..<25 {
            let d = scheduler.delay(forAttempt: 1)
            #expect(d >= 7.5)
            #expect(d <= 12.5)
        }
    }

    @Test
    func backoffSchedulerMaxConsecutiveAttemptsPause() {
        let scheduler = BackoffScheduler(
            baseDelay: 2.0,
            maxDelay: 60.0,
            multiplier: 2.0,
            jitterFraction: 0.0,
            maxConsecutiveAttempts: 3
        )

        let now = Date(timeIntervalSince1970: 1_000_000)

        #expect(!scheduler.hasExceededMaxAttempts(1))
        #expect(!scheduler.hasExceededMaxAttempts(3))
        #expect(scheduler.hasExceededMaxAttempts(4))

        #expect(!scheduler.shouldPause(afterFailures: 2))
        #expect(scheduler.shouldPause(afterFailures: 3))

        #expect(scheduler.nextRetryDate(forAttempt: 1, from: now, jitterFactor: 0.0) != nil)
        #expect(scheduler.nextRetryDate(forAttempt: 3, from: now, jitterFactor: 0.0) != nil)
        #expect(scheduler.nextRetryDate(forAttempt: 4, from: now, jitterFactor: 0.0) == nil)
    }

    // MARK: - ConnectionPriorityResolver

    @Test
    func connectionPriorityStrictOrderUSBThenLocalWiFiThenTailscale() {
        let device = PairedDevice(
            serial: "USB_SER_1",
            hardwareSerial: "USB_SER_1",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.1.1",
            localWiFiIP: "192.168.1.50",
            adbPort: 5555,
            isPaired: true
        )

        let adbDevices = [
            ADBDeviceInfo(serial: "USB_SER_1", authState: .authorized),
            ADBDeviceInfo(serial: "192.168.1.50:5555", authState: .authorized)
        ]

        let peer = TailscalePeer(
            id: "peer-1",
            hostName: "pixel-8",
            dnsName: "pixel-8.tailnet.ts.net.",
            tailscaleIPs: ["100.90.80.70", "fd7a:115c:a1e0::70"],
            online: true,
            os: "android"
        )

        let candidates = ConnectionPriorityResolver.resolveCandidates(
            for: device,
            adbDevices: adbDevices,
            tailscalePeer: peer,
            isLocalWiFiReachable: true
        )

        #expect(candidates.map(\.mode) == [.usb, .localWiFi, .tailscale])
        #expect(candidates[0].target == "USB_SER_1")
        #expect(candidates[1].target == "192.168.1.50:5555")
        // Dynamic peer IPv4 preferred over stale device.tailscaleIP and IPv6
        #expect(candidates[2].target == "100.90.80.70:5555")
    }

    @Test
    func connectionPriorityWithoutUSBPrefersLocalWiFiOverTailscale() {
        let device = PairedDevice(
            serial: "USB_SER_1",
            hardwareSerial: "USB_SER_1",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "100.64.1.1",
            localWiFiIP: "10.0.0.25",
            adbPort: 5555,
            isPaired: true
        )

        let candidates = ConnectionPriorityResolver.resolveCandidates(
            for: device,
            adbDevices: [],
            tailscalePeer: nil,
            isLocalWiFiReachable: true
        )

        #expect(candidates.map(\.mode) == [.localWiFi, .tailscale])
        #expect(candidates[0].target == "10.0.0.25:5555")
        #expect(candidates[1].target == "100.64.1.1:5555")
    }

    @Test
    func connectionPrioritySkipsUnreachableLocalWiFiAndRejectsPublicIPs() {
        let device = PairedDevice(
            serial: "USB_SER_1",
            hardwareSerial: "USB_SER_1",
            name: "Pixel 8",
            model: "Pixel 8",
            tailscaleHostname: "pixel-8",
            tailscaleIP: "8.8.8.8", // Public IP must be ignored
            localWiFiIP: "192.168.1.50",
            adbPort: 5555,
            isPaired: true
        )

        let candidates = ConnectionPriorityResolver.resolveCandidates(
            for: device,
            adbDevices: [],
            tailscalePeer: nil,
            isLocalWiFiReachable: false
        )

        #expect(candidates.isEmpty)
    }
}
