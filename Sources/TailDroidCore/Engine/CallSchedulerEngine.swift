import Combine
import Foundation

/// Automates sequential and time-scheduled outbound phone calls, auto-dialing the next number after hangup.
@MainActor
public final class CallSchedulerEngine: ObservableObject {
    @Published public private(set) var queue: [ScheduledCallItem] = []
    @Published public private(set) var isRunning: Bool = false
    @Published public private(set) var currentCallID: UUID?

    private var runnerTask: Task<Void, Never>?
    private var skipRequested: Bool = false
    private let pollIntervalNs: UInt64
    private let postHangupCooldownNs: UInt64
    private let dialGraceIterations: Int

    public init(
        pollIntervalNs: UInt64 = 1_500_000_000,
        postHangupCooldownNs: UInt64 = 1_500_000_000,
        dialGraceIterations: Int = 5
    ) {
        self.pollIntervalNs = pollIntervalNs
        self.postHangupCooldownNs = postHangupCooldownNs
        self.dialGraceIterations = dialGraceIterations
    }

    deinit {
        runnerTask?.cancel()
    }

    public func enqueue(phoneNumber: String, label: String? = nil, scheduledAt: Date? = nil) {
        let trimmed = phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        queue.append(ScheduledCallItem(phoneNumber: trimmed, label: label, scheduledAt: scheduledAt))
    }

    public func enqueueBulk(_ rawText: String, scheduledAt: Date? = nil) {
        let separators = CharacterSet.newlines.union(CharacterSet(charactersIn: ",;"))
        for part in rawText.components(separatedBy: separators) {
            enqueue(phoneNumber: part, scheduledAt: scheduledAt)
        }
    }

    public func enqueueResolved(_ rawText: String, contacts: [AndroidContact], scheduledAt: Date? = nil) {
        let separators = CharacterSet.newlines.union(CharacterSet(charactersIn: ",;"))
        for rawPart in rawText.components(separatedBy: separators) {
            let part = rawPart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { continue }

            if part.rangeOfCharacter(from: .letters) != nil {
                let match = contacts.first { $0.name.localizedCaseInsensitiveCompare(part) == .orderedSame }
                    ?? contacts.first { $0.name.range(of: part, options: [.caseInsensitive, .anchored]) != nil }
                    ?? contacts.first { $0.name.localizedCaseInsensitiveContains(part) }
                if let match {
                    enqueue(phoneNumber: match.number, label: match.name, scheduledAt: scheduledAt)
                }
            } else {
                let normalized = CallRecommendationEngine.normalizePhone(part)
                let matchedContact = normalized.isEmpty
                    ? nil
                    : contacts.first { CallRecommendationEngine.normalizePhone($0.number) == normalized }
                enqueue(phoneNumber: part, label: matchedContact?.name, scheduledAt: scheduledAt)
            }
        }
    }

    public func remove(id: UUID) {
        queue.removeAll { $0.id == id && $0.status != .inCall && $0.status != .dialing }
    }

    public func clearFinished() {
        queue.removeAll { item in
            switch item.status {
            case .completed, .failed, .cancelled: return true
            default: return false
            }
        }
    }

    public func skipCurrent() {
        skipRequested = true
    }

    public func notifyLocalHangup() {
        skipRequested = true
    }

    public func stop() {
        runnerTask?.cancel()
        runnerTask = nil
        isRunning = false
        currentCallID = nil
        for idx in queue.indices {
            if queue[idx].status == .waitingForTime || queue[idx].status == .dialing || queue[idx].status == .inCall {
                queue[idx].status = .cancelled
            }
        }
    }

    public func start(
        deviceID: UUID,
        useMacAudio: Bool,
        placeCall: @escaping @MainActor (UUID, String, Bool) async throws -> Void,
        fetchCallState: @escaping @MainActor (UUID) async throws -> IncomingCallState
    ) {
        guard !isRunning else { return }
        isRunning = true

        runnerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isRunning = false
                self.currentCallID = nil
                self.runnerTask = nil
            }

            while !Task.isCancelled {
                let now = Date()
                let nextIndex = self.queue.firstIndex(where: {
                    $0.status == .pending && ($0.scheduledAt == nil || $0.scheduledAt! <= now)
                }) ?? self.queue.indices
                    .filter { self.queue[$0].status == .pending && self.queue[$0].scheduledAt != nil }
                    .min { self.queue[$0].scheduledAt! < self.queue[$1].scheduledAt! }

                guard let nextIdx = nextIndex else {
                    break
                }

                let itemID = self.queue[nextIdx].id
                self.currentCallID = itemID
                self.skipRequested = false

                // Wait until scheduledAt if provided
                if let targetDate = self.queue[nextIdx].scheduledAt, targetDate > Date() {
                    self.updateStatus(id: itemID, status: .waitingForTime)
                    while !Task.isCancelled, !self.skipRequested, Date() < targetDate {
                        try? await Task.sleep(nanoseconds: min(self.pollIntervalNs, 1_000_000_000))
                    }
                    if Task.isCancelled {
                        self.updateStatus(id: itemID, status: .cancelled)
                        break
                    }
                }

                self.updateStatus(id: itemID, status: .dialing)
                do {
                    guard let number = self.queue.first(where: { $0.id == itemID })?.phoneNumber else { continue }
                    try await placeCall(deviceID, number, useMacAudio)
                } catch {
                    self.updateStatus(id: itemID, status: .failed(error.localizedDescription))
                    continue
                }

                self.updateStatus(id: itemID, status: .inCall)

                // Wait for call to enter offhook (grace period), then wait until it returns to .idle (hangup)
                var sawOffhook = false
                var graceCount = 0
                while !Task.isCancelled, !self.skipRequested {
                    try? await Task.sleep(nanoseconds: self.pollIntervalNs)
                    if Task.isCancelled || self.skipRequested { break }

                    let state = (try? await fetchCallState(deviceID)) ?? .idle
                    if state == .offhook {
                        sawOffhook = true
                    } else if state == .idle {
                        if sawOffhook || graceCount >= self.dialGraceIterations {
                            break
                        }
                        graceCount += 1
                    }
                }

                if Task.isCancelled {
                    self.updateStatus(id: itemID, status: .cancelled)
                    break
                }

                self.updateStatus(id: itemID, status: .completed)
                if self.queue.contains(where: { $0.status == .pending }) {
                    try? await Task.sleep(nanoseconds: self.postHangupCooldownNs)
                }
            }
        }
    }

    private func updateStatus(id: UUID, status: ScheduledCallStatus) {
        if let idx = queue.firstIndex(where: { $0.id == id }) {
            queue[idx].status = status
        }
    }
}
