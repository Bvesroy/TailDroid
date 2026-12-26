import Foundation
import Testing
@testable import TailDroidCore

@Suite("GoogleOAuthTests")
struct GoogleOAuthTests {
    @Test
    func pkceCodeVerifierAndRFC7636ChallengeVector() {
        let verifier = GoogleOAuthService.generateCodeVerifier()
        #expect(verifier.count >= 43)
        #expect(!verifier.contains("="))
        #expect(!verifier.contains("+"))
        #expect(!verifier.contains("/"))

        let allowedCharacters = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        )
        #expect(verifier.unicodeScalars.allSatisfy { allowedCharacters.contains($0) })

        // RFC 7636 Appendix B test vector
        let rfcVerifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let expectedChallenge = "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        #expect(GoogleOAuthService.codeChallenge(for: rfcVerifier) == expectedChallenge)
    }

    @Test
    func callbackSchemeAndRedirectURIForGoogleAndCustomClientIDs() {
        let googleClientID = "123-abc.apps.googleusercontent.com"
        #expect(GoogleOAuthService.callbackScheme(for: googleClientID) == "com.googleusercontent.apps.123-abc")
        #expect(
            GoogleOAuthService.redirectURI(for: googleClientID)
                == "com.googleusercontent.apps.123-abc:/oauth2redirect"
        )

        let customClientID = "custom-client-id"
        #expect(GoogleOAuthService.callbackScheme(for: customClientID) == "taildroid")
        #expect(GoogleOAuthService.redirectURI(for: customClientID) == "taildroid:/oauth2redirect")
    }

    @Test
    func buildAuthorizationURLIncludesRequiredPKCEAndOAuthParameters() throws {
        let url = try GoogleOAuthService.buildAuthorizationURL(
            clientID: "123-abc.apps.googleusercontent.com",
            redirectURI: "com.googleusercontent.apps.123-abc:/oauth2redirect",
            codeChallenge: "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM",
            state: "state-token-123"
        )

        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let queryItems = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).compactMap { item in
                item.value.map { (item.name, $0) }
            }
        )

        #expect(queryItems["client_id"] == "123-abc.apps.googleusercontent.com")
        #expect(queryItems["redirect_uri"] == "com.googleusercontent.apps.123-abc:/oauth2redirect")
        #expect(queryItems["response_type"] == "code")
        #expect(queryItems["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        #expect(queryItems["code_challenge_method"] == "S256")
        #expect(queryItems["access_type"] == "offline")
        #expect(queryItems["state"] == "state-token-123")
    }

    @Test
    func parseCallbackURLHandlesValidCodeStateMismatchAndAccessDenied() throws {
        let validURL = try #require(
            URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?code=auth-code-42&state=expected-state")
        )
        let code = try GoogleOAuthService.parseCallbackURL(validURL, expectedState: "expected-state")
        #expect(code == "auth-code-42")

        let mismatchedStateURL = try #require(
            URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?code=auth-code-42&state=wrong-state")
        )
        #expect(throws: GoogleOAuthError.stateMismatch) {
            try GoogleOAuthService.parseCallbackURL(mismatchedStateURL, expectedState: "expected-state")
        }

        let deniedURL = try #require(
            URL(string: "com.googleusercontent.apps.123-abc:/oauth2redirect?error=access_denied&state=expected-state")
        )
        #expect(throws: GoogleOAuthError.authorizationFailed("access_denied")) {
            try GoogleOAuthService.parseCallbackURL(deniedURL, expectedState: "expected-state")
        }
    }

    @Test
    func tokensExpirationAndConfigCodableRoundTrip() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let tokens = GoogleOAuthTokens(
            accessToken: "access-123",
            refreshToken: "refresh-456",
            expiresAt: now.addingTimeInterval(120),
            tokenType: "Bearer",
            scope: GoogleOAuthService.defaultScope
        )

        #expect(!tokens.isExpired(bufferSeconds: 60, now: now))
        #expect(tokens.isExpired(bufferSeconds: 120, now: now))
        #expect(tokens.isExpired(bufferSeconds: 180, now: now))
        #expect(tokens.isExpired(bufferSeconds: 0, now: now.addingTimeInterval(120)))

        let config = GoogleOAuthConfig(
            clientID: "123-abc.apps.googleusercontent.com",
            clientSecret: "optional-secret",
            autoSyncEnabled: false,
            syncIntervalMinutes: 45,
            lastSyncedAt: now
        )

        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(GoogleOAuthConfig.self, from: data)
        #expect(decoded == config)
    }
}
