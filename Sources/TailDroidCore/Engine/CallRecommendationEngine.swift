import Foundation

/// A ranked phone-number recommendation produced from contacts and call-log calling patterns.
public struct CallRecommendation: Sendable, Equatable, Hashable, Identifiable {
    public var id: String { normalizedNumber }
    public let normalizedNumber: String
    public let phoneNumber: String
    public let displayName: String?
    public let score: Double
    public let callCount: Int
    public let reasonBadge: String

    public init(
        normalizedNumber: String,
        phoneNumber: String,
        displayName: String?,
        score: Double,
        callCount: Int,
        reasonBadge: String
    ) {
        self.normalizedNumber = normalizedNumber
        self.phoneNumber = phoneNumber
        self.displayName = displayName
        self.score = score
        self.callCount = callCount
        self.reasonBadge = reasonBadge
    }
}

/// Ranks contacts and call-log entries by live keypad input (number + T9) and personal calling patterns.
public enum CallRecommendationEngine: Sendable {
    public static func recommend(
        query: String,
        contacts: [AndroidContact],
        callLogs: [CallLogEntry],
        now: Date = Date(),
        limit: Int = 8
    ) -> [CallRecommendation] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let queryDigits = digitsOnly(trimmedQuery)
        let calendar = Calendar.current
        let currentHour = calendar.component(.hour, from: now)

        struct Aggregate {
            var displayName: String?
            var phoneNumber: String
            var patternScore: Double = 0
            var callCount: Int = 0
            var hasTimeAffinity: Bool = false
            var isRecent: Bool = false
        }

        var byNormalized: [String: Aggregate] = [:]

        for contact in contacts {
            let norm = normalizePhone(contact.number)
            guard !norm.isEmpty else { continue }
            if byNormalized[norm] == nil {
                byNormalized[norm] = Aggregate(displayName: contact.name, phoneNumber: contact.number)
            } else if byNormalized[norm]?.displayName == nil {
                byNormalized[norm]?.displayName = contact.name
            }
        }

        for entry in callLogs {
            let norm = normalizePhone(entry.number)
            guard !norm.isEmpty else { continue }
            var agg = byNormalized[norm] ?? Aggregate(displayName: entry.name, phoneNumber: entry.number)
            if agg.displayName == nil, let name = entry.name, !name.isEmpty {
                agg.displayName = name
            }
            agg.callCount += 1

            var entryScore = 10.0
            if entry.callType == 2 {
                entryScore += 15.0 // Outgoing call weight
            }

            if let dateMs = entry.dateMs {
                let callDate = Date(timeIntervalSince1970: TimeInterval(dateMs) / 1000.0)
                let hoursAgo = max(0, now.timeIntervalSince(callDate) / 3600.0)
                entryScore += exp(-hoursAgo / 72.0) * 120.0
                if hoursAgo <= 24.0 {
                    agg.isRecent = true
                }
                let callHour = calendar.component(.hour, from: callDate)
                let hourDiff = min(abs(callHour - currentHour), 24 - abs(callHour - currentHour))
                if hourDiff <= 2 {
                    entryScore += 45.0
                    agg.hasTimeAffinity = true
                }
            }

            agg.patternScore += entryScore
            byNormalized[norm] = agg
        }

        var results: [CallRecommendation] = []
        for (norm, agg) in byNormalized {
            let freqBonus = Double(min(agg.callCount, 15)) * 12.0
            let totalPatternScore = agg.patternScore + freqBonus

            let matchScore: Double
            if trimmedQuery.isEmpty {
                // When nothing is typed, recommend numbers with actual call history first
                guard agg.callCount > 0 else { continue }
                matchScore = 0
            } else {
                let numDigits = digitsOnly(agg.phoneNumber)
                let nameLower = (agg.displayName ?? "").lowercased()
                let t9Name = t9Digits(for: agg.displayName ?? "")

                if !queryDigits.isEmpty && (numDigits == queryDigits || norm == queryDigits) {
                    matchScore = 1000
                } else if !queryDigits.isEmpty && (numDigits.hasPrefix(queryDigits) || norm.hasPrefix(queryDigits)) {
                    matchScore = 600
                } else if !queryDigits.isEmpty && t9Name.hasPrefix(queryDigits) {
                    matchScore = 450
                } else if !queryDigits.isEmpty && numDigits.contains(queryDigits) {
                    matchScore = 350
                } else if !queryDigits.isEmpty && t9Name.contains(queryDigits) {
                    matchScore = 250
                } else if !nameLower.isEmpty && nameLower.contains(trimmedQuery.lowercased()) {
                    matchScore = 300
                } else {
                    continue
                }
            }

            let reason: String
            if agg.hasTimeAffinity && agg.callCount >= 2 {
                reason = "Usually now · \(agg.callCount)×"
            } else if agg.callCount >= 3 {
                reason = "Frequent · \(agg.callCount)×"
            } else if agg.isRecent {
                reason = "Recent"
            } else if agg.callCount > 0 {
                reason = "History"
            } else {
                reason = "Contact"
            }

            results.append(
                CallRecommendation(
                    normalizedNumber: norm,
                    phoneNumber: agg.phoneNumber,
                    displayName: agg.displayName,
                    score: matchScore + totalPatternScore,
                    callCount: agg.callCount,
                    reasonBadge: reason
                )
            )
        }

        return results
            .sorted {
                if $0.score != $1.score { return $0.score > $1.score }
                return ($0.displayName ?? $0.phoneNumber) < ($1.displayName ?? $1.phoneNumber)
            }
            .prefix(limit)
            .map { $0 }
    }

    public static func normalizePhone(_ raw: String) -> String {
        let digits = digitsOnly(raw)
        if digits.count > 10 {
            return String(digits.suffix(10))
        }
        return digits
    }

    public static func digitsOnly(_ raw: String) -> String {
        String(raw.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) })
    }

    public static func t9Digits(for name: String) -> String {
        var out = ""
        for ch in name.lowercased() {
            switch ch {
            case "a", "b", "c": out.append("2")
            case "d", "e", "f": out.append("3")
            case "g", "h", "i": out.append("4")
            case "j", "k", "l": out.append("5")
            case "m", "n", "o": out.append("6")
            case "p", "q", "r", "s": out.append("7")
            case "t", "u", "v": out.append("8")
            case "w", "x", "y", "z": out.append("9")
            default: break
            }
        }
        return out
    }
}
