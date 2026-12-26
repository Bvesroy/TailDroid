import Combine
import Foundation
import SystemExtensions

/// Manages activation and deactivation of the TailDroid macOS CMIO Camera Extension
/// via `SystemExtensions`, reporting real OS delegate states without fabricating `.active`.
@MainActor
public final class VirtualCameraManager: NSObject, ObservableObject, OSSystemExtensionRequestDelegate {
    @Published public private(set) var extensionStatus: CameraExtensionStatus = .notInstalled
    @Published public private(set) var statusDetail: String = "System Camera Extension requires Xcode Developer ID signing & /Applications install."

    public static let extensionBundleID = "com.taildroid.app.camera-extension"

    private enum RequestKind {
        case activate
        case deactivate
    }

    private var activeRequestKind: RequestKind?

    public override init() {
        super.init()
    }

    /// Submits an activation request for the Camera Extension when running from a signed
    /// `/Applications` `.app` bundle; otherwise reports `.blockedOrNeedsXcodeSigning`.
    public func requestActivation() {
        guard isRunningFromApplicationsBundle() else {
            extensionStatus = .blockedOrNeedsXcodeSigning
            statusDetail = "System Camera Extension requires Xcode Developer ID signing & /Applications install."
            return
        }

        activeRequestKind = .activate
        statusDetail = "Requesting Camera Extension activation..."

        let request = OSSystemExtensionRequest.activationRequest(
            forExtensionWithIdentifier: Self.extensionBundleID,
            queue: .main
        )
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    /// Submits a deactivation request for the Camera Extension.
    public func requestDeactivation() {
        activeRequestKind = .deactivate
        statusDetail = "Requesting Camera Extension deactivation..."

        let request = OSSystemExtensionRequest.deactivationRequest(
            forExtensionWithIdentifier: Self.extensionBundleID,
            queue: .main
        )
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private func isRunningFromApplicationsBundle() -> Bool {
        let bundlePath = Bundle.main.bundleURL.standardizedFileURL.path
        return bundlePath.hasPrefix("/Applications/") && bundlePath.hasSuffix(".app")
    }

    // MARK: - OSSystemExtensionRequestDelegate

    public nonisolated func request(
        _ request: OSSystemExtensionRequest,
        actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    public nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.extensionStatus = .awaitingUserApproval
            self.statusDetail = "Approve TailDroid Camera Extension in System Settings > General > Login Items & Extensions."
        }
    }

    public nonisolated func request(
        _ request: OSSystemExtensionRequest,
        didFinishWithResult result: OSSystemExtensionRequest.Result
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let kind = self.activeRequestKind
            self.activeRequestKind = nil

            switch (kind, result) {
            case (.deactivate, .completed):
                self.extensionStatus = .notInstalled
                self.statusDetail = "Camera Extension deactivated."
            case (.deactivate, .willCompleteAfterReboot):
                self.extensionStatus = .notInstalled
                self.statusDetail = "Camera Extension deactivation will complete after reboot."
            case (_, .completed):
                self.extensionStatus = .active
                self.statusDetail = "Camera Extension is active."
            case (_, .willCompleteAfterReboot):
                self.extensionStatus = .awaitingUserApproval
                self.statusDetail = "Camera Extension will activate after reboot."
            @unknown default:
                self.extensionStatus = .error
                self.statusDetail = "Camera Extension finished with an unknown result."
            }
        }
    }

    public nonisolated func request(
        _ request: OSSystemExtensionRequest,
        didFailWithError error: Error
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.activeRequestKind = nil

            if let sysexError = error as? OSSystemExtensionError {
                switch sysexError.code {
                case .unsupportedParentBundleLocation,
                     .codeSignatureInvalid,
                     .missingEntitlement,
                     .authorizationRequired,
                     .forbiddenBySystemPolicy:
                    self.extensionStatus = .blockedOrNeedsXcodeSigning
                case .requestCanceled:
                    self.extensionStatus = .notInstalled
                default:
                    self.extensionStatus = .error
                }
            } else {
                self.extensionStatus = .error
            }
            self.statusDetail = error.localizedDescription
        }
    }
}
