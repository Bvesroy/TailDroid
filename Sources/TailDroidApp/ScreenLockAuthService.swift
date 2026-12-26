import Combine
import Foundation
import LocalAuthentication

/// Abstraction for evaluating macOS device owner authentication (Touch ID or login password).
public protocol AuthEvaluating: Sendable {
    func evaluateOwnerAuthentication(reason: String) async throws -> Bool
}

/// Default `AuthEvaluating` implementation backed by `LocalAuthentication`'s `LAContext`.
public struct LocalAuthEvaluator: AuthEvaluating {
    public init() {}

    public func evaluateOwnerAuthentication(reason: String) async throws -> Bool {
        let context = LAContext()
        var policyError: NSError?

        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            throw policyError ?? LAError(.authenticationFailed)
        }

        return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    }
}

/// Gates sensitive screen-mirroring access behind Touch ID or the macOS user passcode.
@MainActor
public final class ScreenLockAuthService: ObservableObject {
    @Published public private(set) var isAuthenticating: Bool = false
    @Published public private(set) var lastAuthenticatedAt: Date?

    private let evaluator: any AuthEvaluating

    public init(evaluator: any AuthEvaluating = LocalAuthEvaluator()) {
        self.evaluator = evaluator
    }

    /// Prompts the macOS user via Touch ID (with password fallback) before revealing a device screen.
    public func authenticateForScreenAccess(deviceName: String) async throws -> Bool {
        isAuthenticating = true
        defer { isAuthenticating = false }

        let trimmedName = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetName = trimmedName.isEmpty ? "your Android device" : trimmedName
        let reason = "Authenticate to view the screen of \(targetName)."

        let granted = try await evaluator.evaluateOwnerAuthentication(reason: reason)
        if granted {
            lastAuthenticatedAt = Date()
        }
        return granted
    }
}
