import AppKit
import Foundation
import TailDroidCore
import UniformTypeIdentifiers
import UserNotifications

extension AppState {
    // MARK: - Continuity Window Navigation

    public func openContinuity(tab: String) {
        continuitySelectedTab = tab
        continuityTriggerNonce += 1
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - App Bubbles

    public func launchAppBubble(
        packageName: String,
        displayName: String,
        configuration: VirtualDisplayConfiguration? = nil
    ) async {
        clearFeedback()
        guard let active = connectedSelectedTarget() else {
            errorMessage = "Connect a paired Android device first."
            return
        }

        let session = await appBubbleManager.launchBubble(
            deviceID: active.device.id,
            target: active.target,
            packageName: packageName,
            displayName: displayName,
            configuration: configuration,
            screenFrame: NSScreen.main?.visibleFrame
        )

        if session.state == .running {
            statusMessage = "Launched \(displayName) bubble."
        } else if let message = session.errorMessage {
            errorMessage = message
        }
    }

    public func closeAppBubble(sessionID: UUID) {
        clearFeedback()
        appBubbleManager.closeBubble(sessionID: sessionID)
        statusMessage = "Closed app bubble."
    }

    public func closeAllAppBubbles() {
        clearFeedback()
        appBubbleManager.closeAllBubbles(for: selectedDevice?.id)
        statusMessage = "Closed all app bubbles."
    }

    public func reopenAppBubble(sessionID: UUID) async {
        clearFeedback()
        guard let active = connectedSelectedTarget() else {
            errorMessage = "Connect a paired Android device first."
            return
        }

        await appBubbleManager.reopenBubble(sessionID: sessionID, target: active.target)
        statusMessage = "Reopened app bubble."
    }

    public func refreshAppBubbles() {
        appBubbleManager.refreshSessionStates()
    }

    // MARK: - Macros

    public func saveMacro(_ macro: MacroDefinition) {
        clearFeedback()
        do {
            try MacroRepository.validate(macro)
            var updated = macros
            var savedMacro = macro
            savedMacro.updatedAt = Date()
            if let index = updated.firstIndex(where: { $0.id == savedMacro.id }) {
                updated[index] = savedMacro
            } else {
                updated.append(savedMacro)
            }
            try MacroRepository.saveMacros(updated)
            macros = updated
            statusMessage = "Saved macro '\(savedMacro.name)'."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteMacro(id: UUID) {
        clearFeedback()
        let updated = macros.filter { $0.id != id }
        do {
            try MacroRepository.saveMacros(updated)
            macros = updated
            statusMessage = "Deleted macro."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func runMacro(_ macro: MacroDefinition) {
        clearFeedback()
        guard let active = connectedSelectedTarget() else {
            errorMessage = "Connect a paired Android device first."
            return
        }

        let targetSize = macroRecorder.recordingTargetSize
        macroRunner.run(
            macro: macro,
            target: active.target,
            displayWidth: targetSize.width,
            displayHeight: targetSize.height,
            adb: adbClient
        )
        statusMessage = "Running macro '\(macro.name)'..."
    }

    public func stopMacro() {
        macroRunner.stop()
        statusMessage = "Stopped macro playback."
    }

    public func exportMacro(_ macro: MacroDefinition) {
        clearFeedback()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(macro.name).json"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try MacroRepository.exportMacro(macro, to: url)
            statusMessage = "Exported macro '\(macro.name)'."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importMacroFromPanel() {
        clearFeedback()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let imported = try MacroRepository.importMacro(from: url)
            saveMacro(imported)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Handoff

    public func sendActiveTabToPhone() async {
        clearFeedback()
        guard let activeTab = HandoffService.extractActiveBrowserTab() else {
            errorMessage = "No active Chrome or Safari tab found (or Automation permission not granted)."
            return
        }
        await sendURLToPhone(activeTab.url, title: activeTab.title)
    }

    public func sendURLToPhone(_ url: URL, title: String? = nil) async {
        clearFeedback()
        guard let device = selectedDevice else {
            errorMessage = "Connect a paired Android device first."
            return
        }

        var adbError: Error?
        if let target = connectionManager.states[device.id]?.activeTarget {
            do {
                try await handoffService.sendToAndroid(
                    url: url,
                    title: title,
                    deviceID: device.id,
                    target: target,
                    adb: adbClient
                )
                statusMessage = "Sent \(url.host ?? url.absoluteString) to \(device.name)."
                return
            } catch {
                adbError = error
            }
        }

        guard let validURL = HandoffService.validateURL(url.absoluteString) else {
            errorMessage = "Only valid http/https URLs can be handed off."
            return
        }

        let sentViaBridge = await companionBridgeService.sendURLHandoff(validURL.absoluteString, to: device)
        if sentViaBridge {
            let payload = HandoffPayload(
                urlString: validURL.absoluteString,
                title: title,
                direction: .macToAndroid,
                sourceApp: "TailDroid",
                deviceID: device.id,
                timestamp: Date()
            )
            handoffService.recordIncoming(payload)
            statusMessage = "Sent URL to \(device.name) via Companion Bridge."
        } else {
            errorMessage = adbError?.localizedDescription ?? "Connect a paired Android device first."
        }
    }

    public func openHandoffOnMac(_ payload: HandoffPayload) {
        clearFeedback()
        guard let url = HandoffService.validateURL(payload.urlString) else {
            errorMessage = "Invalid handoff URL."
            return
        }
        NSWorkspace.shared.open(url)
        statusMessage = "Opened \(url.host ?? url.absoluteString) on Mac."
    }

    func postHandoffNotification(for payload: HandoffPayload) {
        guard Bundle.main.bundleIdentifier != nil else { return }

        let content = UNMutableNotificationContent()
        let trimmedTitle = payload.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = (trimmedTitle?.isEmpty == false) ? trimmedTitle! : "Link from Android"
        content.body = payload.urlString
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "taildroid-handoff-\(payload.id.uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    // MARK: - Hotspot

    public func refreshHotspotState() async {
        clearFeedback()
        guard let active = connectedSelectedTarget() else {
            errorMessage = "Connect a paired Android device first."
            return
        }

        await hotspotController.refreshState(
            deviceID: active.device.id,
            target: active.target,
            adb: adbClient
        )
    }

    public func toggleHotspot(enable: Bool) async {
        clearFeedback()
        guard let active = connectedSelectedTarget() else {
            errorMessage = "Connect a paired Android device first."
            return
        }

        let state = await hotspotController.toggleHotspot(
            deviceID: active.device.id,
            target: active.target,
            enable: enable,
            adb: adbClient
        )
        statusMessage = state.detailMessage
    }

    // MARK: - Virtual Webcam

    public func startCameraReceiver() {
        clearFeedback()
        cameraStreamManager.updateExtensionStatus(virtualCameraManager.extensionStatus)
        cameraStreamManager.startListening()
        if let error = cameraStreamManager.state.errorMessage {
            errorMessage = error
        } else {
            statusMessage = "Camera receiver listening on UDP port 28767."
        }
    }

    public func stopCameraReceiver() {
        cameraStreamManager.stopListening()
        statusMessage = "Stopped camera receiver."
    }

    public func requestCameraExtensionActivation() {
        clearFeedback()
        virtualCameraManager.requestActivation()
        cameraStreamManager.updateExtensionStatus(virtualCameraManager.extensionStatus)
        statusMessage = virtualCameraManager.statusDetail
    }

    public func requestCameraExtensionDeactivation() {
        clearFeedback()
        virtualCameraManager.requestDeactivation()
        cameraStreamManager.updateExtensionStatus(virtualCameraManager.extensionStatus)
        statusMessage = virtualCameraManager.statusDetail
    }

    // MARK: - TailDroid Anywhere Provisioning

    public func provisionCompanionViaUSB(token: AnywherePairingToken?) async {
        clearFeedback()
        setupWizardCoordinator.setFeedback(error: nil)

        do {
            let devicesList = try await adbClient.listDevices()
            let usbTarget = devicesList.first(where: { !$0.isWireless && $0.authState == .authorized })?.serial
            let anyTarget = usbTarget ?? selectedState.activeTarget ?? devicesList.first(where: { $0.authState == .authorized })?.serial
            guard let target = anyTarget else {
                let msg = "Connect an authorized Android phone via USB (or wireless ADB) first."
                setupWizardCoordinator.setFeedback(error: msg)
                errorMessage = msg
                return
            }

            var apkURL = TailDroidAnywhereService.defaultCompanionAPKSearchPaths()
                .first { FileManager.default.fileExists(atPath: $0.path) }

            if apkURL == nil {
                apkURL = try? await downloadLatestCompanionAPK().apkURL
            }

            if apkURL == nil {
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = false
                panel.allowsMultipleSelection = false
                panel.allowedContentTypes = [UTType(filenameExtension: "apk") ?? .data]
                panel.title = "Select TailDroid Companion APK"
                panel.message = "No bundled companion APK found. Select app-debug.apk built from android-companion/."
                panel.prompt = "Install APK"
                if panel.runModal() == .OK {
                    apkURL = panel.url
                }
            }

            guard let resolvedAPK = apkURL else {
                let msg = "Companion APK not found. Build android-companion/ in Android Studio/Gradle or pick an .apk file."
                setupWizardCoordinator.setFeedback(error: msg)
                errorMessage = msg
                return
            }

            let activeToken = token ?? anywhereService.generateNewPairingToken()
            try await anywhereService.provisionCompanionViaUSB(
                target: target,
                adb: adbClient,
                apkURL: resolvedAPK,
                token: activeToken
            )
            let okMsg = "Installed & provisioned Companion on \(target)."
            setupWizardCoordinator.setFeedback(status: okMsg, error: nil)
            statusMessage = okMsg
        } catch {
            setupWizardCoordinator.setFeedback(error: error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func checkAndInstallCompanionUpdate() async {
        clearFeedback()
        isPerformingAction = true
        defer { isPerformingAction = false }

        do {
            let (manifest, downloadedAPK) = try await downloadLatestCompanionAPK()
            let devices = (try? await adbClient.listDevices()) ?? []
            let target = connectedSelectedTarget()?.target
                ?? devices.first(where: { $0.authState == .authorized })?.serial

            if let target {
                try await adbClient.installAPK(target: target, apkURL: downloadedAPK)
                try await adbClient.grantAllCompanionPermissions(
                    target: target,
                    packageName: TailDroidAnywhereService.companionPackage
                )
                statusMessage = "Updated Companion to v\(manifest.companionVersionName) on \(target) with all permissions granted."
            } else {
                statusMessage = "Downloaded Companion v\(manifest.companionVersionName) to \(downloadedAPK.path). Connect a device via ADB to install."
            }
        } catch {
            errorMessage = "Companion update failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Helpers

    private func downloadLatestCompanionAPK() async throws -> (manifest: CompanionReleaseManifest, apkURL: URL) {
        let updateService = CompanionUpdateService()
        let manifest = try await updateService.fetchLatestManifest()
        let destinationURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TailDroid/taildroid-companion.apk")
        let downloadedURL = try await updateService.downloadCompanionAPK(
            from: manifest.apkUrl,
            to: destinationURL
        )
        return (manifest, downloadedURL)
    }

    private func connectedSelectedTarget() -> (device: PairedDevice, target: String)? {
        guard let device = selectedDevice,
              case let .connected(_, target) = connectionManager.states[device.id] else {
            return nil
        }
        return (device, target)
    }
}
