import Foundation
import Testing
@testable import TailDroidCore

@Suite("ContactsImportTests")
struct ContactsImportTests {
    @Test
    func parsesVCardContacts() {
        let vcf = """
        BEGIN:VCARD
        VERSION:3.0
        FN:Alice Smith
        TEL;TYPE=CELL:+1 555-123-4567
        TEL;TYPE=WORK:+1 555-765-4321
        END:VCARD
        BEGIN:VCARD
        VERSION:3.0
        N:Doe;John;;;
        TEL:+447700900123
        END:VCARD
        """

        let parsed = ContactsImportService.parseVCard(vcf)
        #expect(parsed.count == 3)
        #expect(parsed[0].name == "Alice Smith")
        #expect(parsed[0].number == "+1 555-123-4567")
        #expect(parsed[1].number == "+1 555-765-4321")
        #expect(parsed[2].name == "John Doe")
        #expect(parsed[2].number == "+447700900123")
    }

    @Test
    func parsesGoogleCSVContacts() {
        let csv = """
        Name,Given Name,Family Name,Phone 1 - Type,Phone 1 - Value,Phone 2 - Value
        "Alice, Jr.",Alice,Jr.,Mobile,+1 (555) 111-2222 ::: +1 555-333-4444,
        ,Bob,Builder,Work,,+1 555-999-0000
        """

        let parsed = ContactsImportService.parseGoogleCSV(csv)
        #expect(parsed.count == 3)
        #expect(parsed[0].name == "Alice, Jr.")
        #expect(parsed[0].number == "+1 (555) 111-2222")
        #expect(parsed[1].number == "+1 555-333-4444")
        #expect(parsed[2].name == "Bob Builder")
        #expect(parsed[2].number == "+1 555-999-0000")
    }

    @Test
    func mergesAndPersistsContactsWithoutDuplicates() throws {
        let existing = [
            AndroidContact(id: "1", name: "Alice", number: "+15551234567"),
            AndroidContact(id: "2", name: "+15559998888", number: "+15559998888")
        ]
        let incoming = [
            AndroidContact(id: "3", name: "Alice Duplicate", number: "15551234567"),
            AndroidContact(id: "4", name: "Bob", number: "+15559998888"),
            AndroidContact(id: "5", name: "Charlie", number: "+14155550100")
        ]

        let merged = ContactsImportService.mergeContacts(existing: existing, incoming: incoming)
        #expect(merged.count == 3)
        #expect(merged.contains(where: { $0.name == "Alice" }))
        #expect(merged.contains(where: { $0.name == "Bob" }))
        #expect(merged.contains(where: { $0.name == "Charlie" }))

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("taildroid-contacts-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        try ContactsImportService.saveContacts(merged, to: tempURL)
        let loaded = ContactsImportService.loadSavedContacts(from: tempURL)
        #expect(loaded == merged)
    }
}
