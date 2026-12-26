import Contacts
import Foundation

/// Parses, imports, persists, and syncs contacts from vCard (.vcf), Google CSV (.csv),
/// macOS Contacts (`CNContactStore`), and Google People API.
public enum ContactsImportService: Sendable {
    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("TailDroid", isDirectory: true)
            .appendingPathComponent("imported_contacts.json")
    }

    public static func loadSavedContacts(from fileURL: URL = defaultStorageURL()) -> [AndroidContact] {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([AndroidContact].self, from: data)
        else {
            return []
        }
        return decoded
    }

    public static func saveContacts(_ contacts: [AndroidContact], to fileURL: URL = defaultStorageURL()) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(contacts)
        try data.write(to: fileURL, options: [.atomic])
    }

    public static func mergeContacts(existing: [AndroidContact], incoming: [AndroidContact]) -> [AndroidContact] {
        var byKey: [String: AndroidContact] = [:]
        for contact in existing + incoming {
            let norm = CallRecommendationEngine.normalizePhone(contact.number)
            let key = norm.isEmpty ? "\(contact.name)|\(contact.number)" : norm
            if let current = byKey[key] {
                let currentIsUnnamed = current.name.isEmpty || current.name == current.number
                let incomingHasName = !contact.name.isEmpty && contact.name != contact.number
                if currentIsUnnamed && incomingHasName {
                    byKey[key] = contact
                }
            } else {
                byKey[key] = contact
            }
        }
        return byKey.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - File Import (.vcf / .csv)

    public static func importFile(at url: URL) throws -> [AndroidContact] {
        let content = try String(contentsOf: url, encoding: .utf8)
        let ext = url.pathExtension.lowercased()
        if ext == "vcf" || content.contains("BEGIN:VCARD") {
            return parseVCard(content)
        }
        return parseGoogleCSV(content)
    }

    public static func parseVCard(_ content: String) -> [AndroidContact] {
        var contacts: [AndroidContact] = []
        let unfolded = content
            .replacingOccurrences(of: "\r\n ", with: "")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")

        var currentName = ""
        var currentPhones: [String] = []
        var inCard = false

        for rawLine in unfolded.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = line.uppercased()
            if upper == "BEGIN:VCARD" {
                inCard = true
                currentName = ""
                currentPhones = []
            } else if upper == "END:VCARD" {
                if inCard {
                    let display = currentName.isEmpty ? (currentPhones.first ?? "") : currentName
                    for phone in currentPhones where !phone.isEmpty {
                        contacts.append(AndroidContact(
                            id: "vcf-\(display)-\(phone)",
                            name: display,
                            number: phone
                        ))
                    }
                }
                inCard = false
            } else if inCard {
                if upper.hasPrefix("FN:") || upper.hasPrefix("FN;") {
                    if let colonIdx = line.firstIndex(of: ":") {
                        currentName = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                    }
                } else if currentName.isEmpty && (upper.hasPrefix("N:") || upper.hasPrefix("N;")) {
                    if let colonIdx = line.firstIndex(of: ":") {
                        let parts = line[line.index(after: colonIdx)...]
                            .split(separator: ";")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        currentName = parts.reversed().joined(separator: " ")
                    }
                } else if upper.hasPrefix("TEL") {
                    if let colonIdx = line.firstIndex(of: ":") {
                        let phone = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                        if !phone.isEmpty {
                            currentPhones.append(phone)
                        }
                    }
                }
            }
        }
        return contacts
    }

    public static func parseGoogleCSV(_ content: String) -> [AndroidContact] {
        let lines = content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        guard let headerLine = lines.first else { return [] }

        let headers = parseCSVRow(headerLine).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let nameIdx = headers.firstIndex(where: { $0.caseInsensitiveCompare("Name") == .orderedSame })
        let firstIdx = headers.firstIndex(where: { $0.caseInsensitiveCompare("First Name") == .orderedSame || $0.caseInsensitiveCompare("Given Name") == .orderedSame })
        let lastIdx = headers.firstIndex(where: { $0.caseInsensitiveCompare("Last Name") == .orderedSame || $0.caseInsensitiveCompare("Family Name") == .orderedSame })
        let phoneIndices = headers.enumerated().compactMap { idx, header -> Int? in
            let lower = header.lowercased()
            return (lower.contains("phone") && lower.contains("value")) || lower == "phone" || lower == "mobile" ? idx : nil
        }

        guard !phoneIndices.isEmpty else { return [] }

        var contacts: [AndroidContact] = []
        for rowLine in lines.dropFirst() {
            let cols = parseCSVRow(rowLine)
            let fullName: String
            if let nameIdx, nameIdx < cols.count, !cols[nameIdx].trimmingCharacters(in: .whitespaces).isEmpty {
                fullName = cols[nameIdx].trimmingCharacters(in: .whitespaces)
            } else {
                let first = (firstIdx != nil && firstIdx! < cols.count) ? cols[firstIdx!].trimmingCharacters(in: .whitespaces) : ""
                let last = (lastIdx != nil && lastIdx! < cols.count) ? cols[lastIdx!].trimmingCharacters(in: .whitespaces) : ""
                fullName = [first, last].filter { !$0.isEmpty }.joined(separator: " ")
            }

            for pIdx in phoneIndices where pIdx < cols.count {
                let rawPhones = cols[pIdx].components(separatedBy: ":::")
                for rawPhone in rawPhones {
                    let phone = rawPhone.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !phone.isEmpty else { continue }
                    let display = fullName.isEmpty ? phone : fullName
                    contacts.append(AndroidContact(
                        id: "csv-\(display)-\(phone)",
                        name: display,
                        number: phone
                    ))
                }
            }
        }
        return contacts
    }

    private static func parseCSVRow(_ line: String) -> [String] {
        var cols: [String] = []
        var current = ""
        var inQuotes = false
        for ch in line {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                cols.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        cols.append(current)
        return cols
    }

    // MARK: - macOS Contacts (Google Account / iCloud)

    public static func importFromMacContacts() async throws -> [AndroidContact] {
        let store = CNContactStore()
        let granted = try await store.requestAccess(for: .contacts)
        guard granted else {
            throw TailDroidError.invalidInput(
                field: "Contacts Access",
                reason: "Allow Contacts access in System Settings -> Privacy & Security -> Contacts."
            )
        }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]

        var imported: [AndroidContact] = []
        let request = CNContactFetchRequest(keysToFetch: keys)
        try store.enumerateContacts(with: request) { cnContact, _ in
            let nameParts = [cnContact.givenName, cnContact.familyName]
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let name = nameParts.isEmpty ? cnContact.organizationName : nameParts.joined(separator: " ")
            for phoneValue in cnContact.phoneNumbers {
                let number = phoneValue.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !number.isEmpty else { continue }
                let display = name.isEmpty ? number : name
                imported.append(AndroidContact(
                    id: "cn-\(cnContact.identifier)-\(number)",
                    name: display,
                    number: number
                ))
            }
        }
        return imported
    }

    // MARK: - Direct Google People API Sync

    public static func fetchGoogleContacts(accessToken: String) async throws -> [AndroidContact] {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            throw TailDroidError.invalidInput(field: "Access Token", reason: "Enter a Google OAuth2 access token.")
        }

        var collected: [AndroidContact] = []
        var nextPageToken: String? = nil

        repeat {
            var components = URLComponents(string: "https://people.googleapis.com/v1/people/me/connections")!
            var queryItems = [
                URLQueryItem(name: "personFields", value: "names,phoneNumbers"),
                URLQueryItem(name: "pageSize", value: "1000")
            ]
            if let page = nextPageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: page))
            }
            components.queryItems = queryItems

            var request = URLRequest(url: components.url!)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw TailDroidError.invalidInput(
                    field: "Google People API",
                    reason: "HTTP \(http.statusCode) — check your OAuth2 token scope (contacts.readonly)."
                )
            }

            let decoded = try JSONDecoder().decode(GoogleConnectionsResponse.self, from: data)
            for person in decoded.connections ?? [] {
                let name = person.names?.first?.displayName?.trimmingCharacters(in: .whitespaces) ?? ""
                for phone in person.phoneNumbers ?? [] {
                    let num = (phone.canonicalForm ?? phone.value ?? "").trimmingCharacters(in: .whitespaces)
                    guard !num.isEmpty else { continue }
                    let display = name.isEmpty ? num : name
                    collected.append(AndroidContact(
                        id: "gp-\(person.resourceName ?? display)-\(num)",
                        name: display,
                        number: num
                    ))
                }
            }
            nextPageToken = decoded.nextPageToken
        } while nextPageToken != nil

        return collected
    }
}

private struct GoogleConnectionsResponse: Decodable {
    let connections: [GooglePerson]?
    let nextPageToken: String?
}

private struct GooglePerson: Decodable {
    let resourceName: String?
    let names: [GoogleName]?
    let phoneNumbers: [GooglePhone]?
}

private struct GoogleName: Decodable {
    let displayName: String?
}

private struct GooglePhone: Decodable {
    let value: String?
    let canonicalForm: String?
}
