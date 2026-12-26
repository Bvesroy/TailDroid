import AppKit
import AuthenticationServices
import Foundation

/// Coordinates Google OAuth sign-in via `ASWebAuthenticationSession` on macOS.
@MainActor
final class GoogleOAuthSignInCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = GoogleOAuthSignInCoordinator()

    private var activeSession: ASWebAuthenticationSession?

    private override init() {
        super.init()
    }

    /// Presents the system web authentication sheet for `authURL` and returns the callback URL.
    func authenticate(authURL: URL, callbackScheme: String) async throws -> URL {
        activeSession?.cancel()
        activeSession = nil

        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: authURL,
                callbackURLScheme: callbackScheme
            ) { [weak self] callbackURL, error in
                Task { @MainActor in
                    self?.activeSession = nil
                    if let callbackURL {
                        continuation.resume(returning: callbackURL)
                    } else if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(
                            throwing: ASWebAuthenticationSessionError(.canceledLogin)
                        )
                    }
                }
            }

            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session

            if !session.start() {
                activeSession = nil
                continuation.resume(
                    throwing: ASWebAuthenticationSessionError(.presentationContextInvalid)
                )
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
    }
}
