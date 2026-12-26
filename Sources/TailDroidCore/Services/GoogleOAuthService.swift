import CryptoKit
import Foundation
import Security

/// OAuth 2.0 tokens for Google People API access.
public struct GoogleOAuthTokens: Codable, Sendable, Equatable {
    public let accessToken: String
    public let refreshToken: String?
    public let expiresAt: Date
    public let tokenType: String
    public let scope: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date,
        tokenType: String = "Bearer",
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.tokenType = tokenType
        self.scope = scope
    }

    public func isExpired(bufferSeconds: TimeInterval = 60, now: Date = Date()) -> Bool {
        now.addingTimeInterval(bufferSeconds) >= expiresAt
    }
}

/// Configuration and sync preferences for Google Contacts OAuth.
public struct GoogleOAuthConfig: Codable, Sendable, Equatable {
    public var clientID: String
    public var clientSecret: String?
    public var autoSyncEnabled: Bool
    public var syncIntervalMinutes: Int
    public var lastSyncedAt: Date?

    public init(
        clientID: String = "",
        clientSecret: String? = nil,
        autoSyncEnabled: Bool = true,
        syncIntervalMinutes: Int = 30,
        lastSyncedAt: Date? = nil
    ) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.autoSyncEnabled = autoSyncEnabled
        self.syncIntervalMinutes = syncIntervalMinutes
        self.lastSyncedAt = lastSyncedAt
    }
}

/// Errors raised during Google OAuth 2.0 PKCE flow, token exchange, or Keychain storage.
public enum GoogleOAuthError: Error, LocalizedError, Sendable, Equatable {
    case invalidConfiguration(String)
    case invalidAuthorizationURL
    case authorizationFailed(String)
    case stateMismatch
    case missingAuthorizationCode
    case tokenExchangeFailed(statusCode: Int, message: String)
    case invalidTokenResponse
    case notAuthenticated
    case missingRefreshToken
    case keychainError(OSStatus)

    public var errorDescription: String? {
        switch self {
        case let .invalidConfiguration(reason):
            return "Invalid Google OAuth configuration: \(reason)"
        case .invalidAuthorizationURL:
            return "Failed to construct Google OAuth authorization URL."
        case let .authorizationFailed(reason):
            return "Google OAuth authorization failed: \(reason)"
        case .stateMismatch:
            return "Google OAuth callback state parameter did not match."
        case .missingAuthorizationCode:
            return "Google OAuth callback URL did not include an authorization code."
        case let .tokenExchangeFailed(statusCode, message):
            return "Google OAuth token request failed (HTTP \(statusCode)): \(message)"
        case .invalidTokenResponse:
            return "Google OAuth token endpoint returned an invalid response."
        case .notAuthenticated:
            return "Not signed in to Google. Please authorize access first."
        case .missingRefreshToken:
            return "Google OAuth session has expired and no refresh token is available."
        case let .keychainError(status):
            return "Keychain operation failed with status \(status)."
        }
    }
}

/// Handles Google OAuth 2.0 PKCE authentication, token lifecycle, Keychain storage, and config persistence.
public enum GoogleOAuthService: Sendable {
    public static let keychainService = "com.taildroid.google-oauth"
    public static let keychainAccount = "contacts-tokens"
    public static let configDefaultsKey = "TailDroid.GoogleOAuthConfig"
    public static let authorizationEndpoint = "https://accounts.google.com/o/oauth2/v2/auth"
    public static let tokenEndpoint = "https://oauth2.googleapis.com/token"
    public static let defaultScope = "https://www.googleapis.com/auth/contacts.readonly"

    private static let googleClientIDSuffix = ".apps.googleusercontent.com"

    // MARK: - PKCE & Authorization URL

    /// Generates a cryptographically random base64url-encoded PKCE code verifier.
    public static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status == errSecSuccess {
            return base64URLEncode(Data(bytes))
        }
        // Fallback using CryptoKit SymmetricKey if SecRandomCopyBytes is unavailable
        let key = SymmetricKey(size: .bits256)
        let keyData = key.withUnsafeBytes { Data($0) }
        return base64URLEncode(keyData)
    }

    /// Computes the S256 PKCE code challenge for the given verifier.
    public static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    /// Derives the custom URL callback scheme for a Google OAuth client ID.
    public static func callbackScheme(for clientID: String) -> String {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix(googleClientIDSuffix) {
            let prefix = String(trimmed.dropLast(googleClientIDSuffix.count))
            if !prefix.isEmpty {
                return "com.googleusercontent.apps.\(prefix)"
            }
        }
        return "taildroid"
    }

    /// Builds the redirect URI for the given Google OAuth client ID.
    public static func redirectURI(for clientID: String) -> String {
        "\(callbackScheme(for: clientID)):/oauth2redirect"
    }

    /// Builds the Google OAuth 2.0 authorization URL with PKCE parameters.
    public static func buildAuthorizationURL(
        clientID: String,
        redirectURI: String,
        codeChallenge: String,
        state: String,
        scope: String = GoogleOAuthService.defaultScope
    ) throws -> URL {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw GoogleOAuthError.invalidConfiguration("Client ID must not be empty.")
        }
        guard !redirectURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw GoogleOAuthError.invalidConfiguration("Redirect URI must not be empty.")
        }
        guard !codeChallenge.isEmpty, !state.isEmpty else {
            throw GoogleOAuthError.invalidConfiguration("PKCE challenge and state must not be empty.")
        }

        guard var components = URLComponents(string: authorizationEndpoint) else {
            throw GoogleOAuthError.invalidAuthorizationURL
        }
        components.queryItems = [
            URLQueryItem(name: "client_id", value: trimmedClientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: scope),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
        ]
        guard let url = components.url else {
            throw GoogleOAuthError.invalidAuthorizationURL
        }
        return url
    }

    /// Parses the OAuth redirect callback URL, validates `state`, checks for `error`, and returns `code`.
    public static func parseCallbackURL(_ url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var params: [String: String] = [:]
        for item in items {
            if let value = item.value {
                params[item.name] = value
            }
        }

        if let error = params["error"], !error.isEmpty {
            let description = params["error_description"]
            let message = description.map { "\($0) (\(error))" } ?? error
            throw GoogleOAuthError.authorizationFailed(message)
        }

        guard let returnedState = params["state"], returnedState == expectedState else {
            throw GoogleOAuthError.stateMismatch
        }

        guard let code = params["code"], !code.isEmpty else {
            throw GoogleOAuthError.missingAuthorizationCode
        }

        return code
    }

    // MARK: - Token Exchange & Refresh

    /// Exchanges an authorization code for access and refresh tokens.
    public static func exchangeCodeForTokens(
        code: String,
        clientID: String,
        clientSecret: String?,
        redirectURI: String,
        codeVerifier: String
    ) async throws -> GoogleOAuthTokens {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw GoogleOAuthError.invalidConfiguration("Client ID must not be empty.")
        }

        var params: [(String, String)] = [
            ("code", code),
            ("client_id", trimmedClientID),
            ("redirect_uri", redirectURI),
            ("code_verifier", codeVerifier),
            ("grant_type", "authorization_code"),
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params.append(("client_secret", secret))
        }

        return try await performTokenRequest(parameters: params)
    }

    /// Refreshes an expired access token using a stored refresh token.
    public static func refreshAccessToken(
        refreshToken: String,
        clientID: String,
        clientSecret: String?
    ) async throws -> GoogleOAuthTokens {
        let trimmedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientID.isEmpty else {
            throw GoogleOAuthError.invalidConfiguration("Client ID must not be empty.")
        }
        guard !refreshToken.isEmpty else {
            throw GoogleOAuthError.missingRefreshToken
        }

        var params: [(String, String)] = [
            ("refresh_token", refreshToken),
            ("client_id", trimmedClientID),
            ("grant_type", "refresh_token"),
        ]
        if let secret = clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines), !secret.isEmpty {
            params.append(("client_secret", secret))
        }

        return try await performTokenRequest(parameters: params)
    }

    /// Returns a valid access token from the Keychain, refreshing and persisting it if expired.
    public static func validAccessToken(config: GoogleOAuthConfig) async throws -> String {
        guard let stored = loadTokens() else {
            throw GoogleOAuthError.notAuthenticated
        }

        if !stored.isExpired() {
            return stored.accessToken
        }

        guard let refreshToken = stored.refreshToken, !refreshToken.isEmpty else {
            throw GoogleOAuthError.missingRefreshToken
        }

        let refreshed = try await refreshAccessToken(
            refreshToken: refreshToken,
            clientID: config.clientID,
            clientSecret: config.clientSecret
        )

        let preservedRefreshToken: String? = if let newRefresh = refreshed.refreshToken, !newRefresh.isEmpty {
            newRefresh
        } else {
            refreshToken
        }

        let updatedTokens = GoogleOAuthTokens(
            accessToken: refreshed.accessToken,
            refreshToken: preservedRefreshToken,
            expiresAt: refreshed.expiresAt,
            tokenType: refreshed.tokenType,
            scope: refreshed.scope ?? stored.scope
        )
        try saveTokens(updatedTokens)
        return updatedTokens.accessToken
    }

    // MARK: - Keychain Storage

    /// Saves OAuth tokens to the macOS Keychain.
    public static func saveTokens(_ tokens: GoogleOAuthTokens) throws {
        let data = try JSONEncoder().encode(tokens)

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData] = data
        addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw GoogleOAuthError.keychainError(status)
        }
    }

    /// Loads OAuth tokens from the macOS Keychain, if present.
    public static func loadTokens() -> GoogleOAuthTokens? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }

        return try? JSONDecoder().decode(GoogleOAuthTokens.self, from: data)
    }

    /// Deletes stored OAuth tokens from the macOS Keychain.
    public static func deleteTokens() {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: keychainService,
            kSecAttrAccount: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Config Persistence

    /// Loads the persisted Google OAuth configuration from `UserDefaults.standard`.
    public static func loadConfig() -> GoogleOAuthConfig {
        guard let data = UserDefaults.standard.data(forKey: configDefaultsKey),
              let config = try? JSONDecoder().decode(GoogleOAuthConfig.self, from: data)
        else {
            return GoogleOAuthConfig()
        }
        return config
    }

    /// Saves the Google OAuth configuration to `UserDefaults.standard`.
    public static func saveConfig(_ config: GoogleOAuthConfig) {
        guard let data = try? JSONEncoder().encode(config) else {
            return
        }
        UserDefaults.standard.set(data, forKey: configDefaultsKey)
    }

    // MARK: - Private Helpers

    private struct TokenEndpointResponse: Decodable {
        let accessToken: String?
        let refreshToken: String?
        let expiresIn: TimeInterval?
        let tokenType: String?
        let scope: String?
        let error: String?
        let errorDescription: String?

        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token"
            case refreshToken = "refresh_token"
            case expiresIn = "expires_in"
            case tokenType = "token_type"
            case scope
            case error
            case errorDescription = "error_description"
        }
    }

    private static func performTokenRequest(parameters: [(String, String)]) async throws -> GoogleOAuthTokens {
        guard let url = URL(string: tokenEndpoint) else {
            throw GoogleOAuthError.invalidTokenResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = formURLEncodedBody(parameters)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleOAuthError.invalidTokenResponse
        }

        let decoded = try? JSONDecoder().decode(TokenEndpointResponse.self, from: data)

        guard (200..<300).contains(httpResponse.statusCode) else {
            let errorMessage: String
            if let err = decoded?.error {
                if let desc = decoded?.errorDescription, !desc.isEmpty {
                    errorMessage = "\(desc) (\(err))"
                } else {
                    errorMessage = err
                }
            } else {
                errorMessage = String(data: data, encoding: .utf8) ?? "Unknown error"
            }
            throw GoogleOAuthError.tokenExchangeFailed(statusCode: httpResponse.statusCode, message: errorMessage)
        }

        guard let payload = decoded,
              let accessToken = payload.accessToken,
              !accessToken.isEmpty
        else {
            throw GoogleOAuthError.invalidTokenResponse
        }

        let expiresIn = payload.expiresIn ?? 3600
        return GoogleOAuthTokens(
            accessToken: accessToken,
            refreshToken: payload.refreshToken,
            expiresAt: Date().addingTimeInterval(expiresIn),
            tokenType: payload.tokenType ?? "Bearer",
            scope: payload.scope
        )
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func formURLEncodedBody(_ parameters: [(String, String)]) -> Data {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = parameters.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }
}
