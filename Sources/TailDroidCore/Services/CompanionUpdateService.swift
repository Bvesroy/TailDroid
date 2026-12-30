import Foundation

/// Manifest describing the latest TailDroid Android Companion OTA release.
public struct CompanionReleaseManifest: Codable, Sendable, Equatable {
    public let companionVersionCode: Int
    public let companionVersionName: String
    public let apkUrl: URL
    public let updatedAt: String

    public init(
        companionVersionCode: Int,
        companionVersionName: String,
        apkUrl: URL,
        updatedAt: String
    ) {
        self.companionVersionCode = companionVersionCode
        self.companionVersionName = companionVersionName
        self.apkUrl = apkUrl
        self.updatedAt = updatedAt
    }
}

/// Errors thrown by `CompanionUpdateService`.
public enum CompanionUpdateError: Error, LocalizedError, Sendable, Equatable {
    case invalidHTTPResponse(statusCode: Int)
    case insecureAPKURL(URL)
    case invalidAPKPayload

    public var errorDescription: String? {
        switch self {
        case let .invalidHTTPResponse(statusCode):
            return "Server returned unexpected HTTP status code \(statusCode)."
        case let .insecureAPKURL(url):
            return "Refusing to download APK from non-HTTPS URL: \(url.absoluteString)."
        case .invalidAPKPayload:
            return "Downloaded APK file is empty or missing ZIP/APK magic bytes."
        }
    }
}

/// Fetches the Companion OTA manifest and downloads verified APK updates from the hosting hub.
public actor CompanionUpdateService {
    public static let defaultManifestURL = URL(string: "https://vercel-hub-beryl.vercel.app/api/manifest")!

    private static let apkMagicBytes: [UInt8] = [0x50, 0x4B] // "PK"

    public let manifestURL: URL
    private let session: URLSession

    public init(
        manifestURL: URL = CompanionUpdateService.defaultManifestURL,
        session: URLSession = .shared
    ) {
        self.manifestURL = manifestURL
        self.session = session
    }

    /// Fetches and parses the latest companion release manifest from the given URL.
    public func fetchLatestManifest(
        from url: URL = CompanionUpdateService.defaultManifestURL
    ) async throws -> CompanionReleaseManifest {
        let (data, response) = try await session.data(from: url)
        try Self.validateHTTPResponse(response)
        return try Self.parseManifest(data: data)
    }

    /// Fetches and parses the latest companion release manifest using the configured `manifestURL`.
    public func fetchConfiguredManifest() async throws -> CompanionReleaseManifest {
        try await fetchLatestManifest(from: manifestURL)
    }

    /// Downloads the companion APK over HTTPS, validates ZIP/APK magic bytes, and moves it to `destinationURL`.
    public func downloadCompanionAPK(from apkURL: URL, to destinationURL: URL) async throws -> URL {
        guard apkURL.scheme?.lowercased() == "https" else {
            throw CompanionUpdateError.insecureAPKURL(apkURL)
        }

        let (tempURL, response) = try await session.download(from: apkURL)
        try Self.validateHTTPResponse(response)

        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        guard Self.hasValidAPKMagicBytes(at: tempURL) else {
            throw CompanionUpdateError.invalidAPKPayload
        }

        let fileManager = FileManager.default
        let parentDirectory = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentDirectory, withIntermediateDirectories: true)

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: tempURL, to: destinationURL)

        return destinationURL
    }

    /// Decodes a `CompanionReleaseManifest` from raw JSON data.
    public static func parseManifest(data: Data) throws -> CompanionReleaseManifest {
        try JSONDecoder().decode(CompanionReleaseManifest.self, from: data)
    }

    private static func validateHTTPResponse(_ response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CompanionUpdateError.invalidHTTPResponse(statusCode: -1)
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            throw CompanionUpdateError.invalidHTTPResponse(statusCode: httpResponse.statusCode)
        }
    }

    private static func hasValidAPKMagicBytes(at fileURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            return false
        }
        defer {
            try? handle.close()
        }

        guard let header = try? handle.read(upToCount: 2), header.count == 2 else {
            return false
        }

        return Array(header) == apkMagicBytes
    }
}
