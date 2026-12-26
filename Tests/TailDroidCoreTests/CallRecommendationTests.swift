import Foundation
import Testing
@testable import TailDroidCore

@Suite("CallRecommendationTests")
struct CallRecommendationTests {
    @Test
    func ranksContactsByNumberPrefixAndT9AsDigitsAreTyped() {
        let contacts = [
            AndroidContact(id: "1", name: "Alice", number: "+15551112222"),
            AndroidContact(id: "2", name: "Bob", number: "+15559998888"),
            AndroidContact(id: "3", name: "Charlie", number: "+14150001234")
        ]

        let prefixMatches = CallRecommendationEngine.recommend(
            query: "15559",
            contacts: contacts,
            callLogs: []
        )
        #expect(prefixMatches.count == 1)
        #expect(prefixMatches[0].displayName == "Bob")

        // T9 "254" -> A(2) L(5) I(4) -> Alice
        let t9Matches = CallRecommendationEngine.recommend(
            query: "254",
            contacts: contacts,
            callLogs: []
        )
        #expect(t9Matches.first?.displayName == "Alice")
    }

    @Test
    func recommendsFrequentRecentAndTimeMatchedCallersFirst() {
        let now = Date()
        let oneHourAgoMs = Int64(now.addingTimeInterval(-3600).timeIntervalSince1970 * 1000)
        let tenDaysAgoMs = Int64(now.addingTimeInterval(-10 * 86400).timeIntervalSince1970 * 1000)

        let contacts = [
            AndroidContact(id: "1", name: "FrequentFriend", number: "+15551001000"),
            AndroidContact(id: "2", name: "StaleContact", number: "+15552002000")
        ]
        let logs = [
            CallLogEntry(id: "a", number: "+15551001000", name: "FrequentFriend", callType: 2, dateMs: oneHourAgoMs),
            CallLogEntry(id: "b", number: "+15551001000", name: "FrequentFriend", callType: 2, dateMs: oneHourAgoMs),
            CallLogEntry(id: "c", number: "+15551001000", name: "FrequentFriend", callType: 2, dateMs: oneHourAgoMs),
            CallLogEntry(id: "d", number: "+15552002000", name: "StaleContact", callType: 1, dateMs: tenDaysAgoMs)
        ]

        let recs = CallRecommendationEngine.recommend(
            query: "",
            contacts: contacts,
            callLogs: logs,
            now: now
        )
        #expect(recs.count == 2)
        #expect(recs[0].displayName == "FrequentFriend")
        #expect(recs[0].callCount == 3)
        #expect(recs[0].score > recs[1].score)
    }
}
