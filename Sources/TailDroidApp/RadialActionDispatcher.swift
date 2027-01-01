import AppKit
import Combine
import Foundation
import TailDroidCore

/// Dispatches `RadialSegment` actions against `AppState` and TailDroid services.
@MainActor
public final class RadialActionDispatcher: ObservableObject {
    @Published public private(set) var inFlightActionID: UUID?

    private let processRunner: any ProcessRunning

    private nonisolated static let forbiddenShellTokens: [String] = [
        ";", "&&", "||", "|", "`", "$(", "${", "\n", "\r", "rm -rf", "rm -fr",
    ]

    public init(processRunner: any ProcessRunning = ProcessRunner()) {
        self.processRunner = processRunner
    }

    /// Executes a radial menu segment action, enforcing single-flight execution,
    /// device connection checks, destructive confirmations, and command validation.
    public func execute(_ segment: RadialSegment, appState: AppState) async {
        guard segment.isEnabled, !segment.isSeparator else { return }
        guard segment.action != .none else { return }
        guard inFlightActionID == nil else { return }

        if requiresConnectedDevice(segment.action) {
            guard appState.selectedDevice != nil,
                  appState.selectedState.isConnected,
                  appState.selectedState.activeTarget != nil else {
                appState.errorMessage = "Connect a paired Android device first."
                return
            }
        }

        if segment.action.isDestructive {
            guard confirmDestructiveAction(segment) else {
                appState.statusMessage = "Cancelled \(segment.label)."
                return
            }
        }

        inFlightActionID = segment.id
        defer { inFlightActionID = nil }

        await dispatch(segment, appState: appState)
    }

    // MARK: - Dispatch

    private func dispatch(_ segment: RadialSegment, appState: AppState) async {
        let deviceID = appState.selectedDevice?.id
        let target = appState.selectedState.activeTarget

        switch segment.action {
        // Device Control
        case .home:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.home, to: deviceID)
        case .back:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.back, to: deviceID)
        case .recents, .switchApps:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.appSwitch, to: deviceID)
        case .lockScreen:
            guard let deviceID else { return }
            await appState.togglePhysicalScreenPower(for: deviceID, on: false)
        case .wakeDevice:
            guard let deviceID else { return }
            await appState.togglePhysicalScreenPower(for: deviceID, on: true)
        case .powerMenu:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.power, to: deviceID)
        case .rotateScreen:
            guard let deviceID else { return }
            await appState.setAutoRotation(true, for: deviceID)
        case .refreshConnection:
            guard let deviceID else {
                appState.errorMessage = "No paired device selected."
                return
            }
            await appState.connect(deviceID: deviceID, launchScrcpy: false)
        case .openScreen:
            guard let deviceID else { return }
            await appState.openScreen(deviceID: deviceID)
        case .closeScreen:
            guard let deviceID, let target else { return }
            if appState.scrcpyManager.isRunning(for: target) != nil {
                await appState.scrcpyManager.stop(for: target)
                appState.isRecordingByDevice.removeValue(forKey: deviceID)
                appState.statusMessage = "Closed phone screen."
            } else {
                appState.statusMessage = "Phone screen is not open."
            }

        // Communication
        case .openDialer, .audioRouting:
            appState.showDialer()
        case .makeCall(let number):
            guard let deviceID else { return }
            let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                appState.showDialer()
            } else {
                await appState.startPhoneCall(for: deviceID, phoneNumber: trimmed, useMacAudioAndMic: true)
            }
        case .answerCall:
            guard let deviceID else { return }
            await appState.answerIncomingCall(for: deviceID, useMacAudio: true)
        case .endCall:
            guard let deviceID else { return }
            await appState.endPhoneCall(for: deviceID)
        case .toggleMacMic:
            guard let deviceID else { return }
            await appState.toggleMacMicForwarding(for: deviceID)

        // Applications
        case .launchApp(let packageName):
            guard let deviceID else { return }
            do {
                try await appState.connectionManager.launchApp(
                    deviceID: deviceID,
                    packageName: packageName,
                    launchScrcpy: true
                )
                appState.statusMessage = "Launched \(segment.label)."
            } catch {
                appState.errorMessage = error.localizedDescription
            }
        case .launchBubble(let packageName):
            await appState.launchAppBubble(packageName: packageName, displayName: segment.label)
        case .openTools:
            appState.showBubbleLauncher()

        // Media
        case .volumeUp:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.volumeUp, to: deviceID)
        case .volumeDown:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.volumeDown, to: deviceID)
        case .volumeMute:
            guard let deviceID else { return }
            await appState.sendKeyEvent(.volumeMute, to: deviceID)
        case .screenshot:
            guard let deviceID else { return }
            await appState.takeScreenshot(deviceID: deviceID)
        case .screenRecord:
            guard let deviceID else { return }
            await appState.toggleRecording(deviceID: deviceID)
        case .mediaPlayPause:
            guard let target else { return }
            await runADBShell(
                ["input", "keyevent", "85"],
                target: target,
                successMessage: "Toggled media playback.",
                appState: appState
            )
        case .mediaNext:
            guard let target else { return }
            await runADBShell(
                ["input", "keyevent", "87"],
                target: target,
                successMessage: "Skipped to next track.",
                appState: appState
            )
        case .mediaPrev:
            guard let target else { return }
            await runADBShell(
                ["input", "keyevent", "88"],
                target: target,
                successMessage: "Returned to previous track.",
                appState: appState
            )

        // Connectivity
        case .toggleWifiSettings:
            guard let target else { return }
            await runADBShell(
                ["am", "start", "-a", "android.settings.WIFI_SETTINGS"],
                target: target,
                successMessage: "Opened Wi-Fi settings on phone.",
                appState: appState
            )
        case .toggleBluetoothSettings:
            guard let target else { return }
            await runADBShell(
                ["am", "start", "-a", "android.settings.BLUETOOTH_SETTINGS"],
                target: target,
                successMessage: "Opened Bluetooth settings on phone.",
                appState: appState
            )
        case .networkStatus:
            guard let deviceID else { return }
            await appState.connectionManager.refreshHealth(for: deviceID)
            appState.statusMessage = "Refreshed network status."
        case .tailscaleStatus:
            guard let deviceID else { return }
            await appState.connectionManager.refreshHealth(for: deviceID)
            appState.statusMessage = "Refreshed Tailscale status."
        case .wakeCompanionADB:
            await appState.wakeWirelessADBViaCompanion()
        case .urlHandoff:
            await appState.sendActiveTabToPhone()
        case .pushClipboard:
            guard let deviceID else { return }
            await appState.pushMacClipboard(to: deviceID)
        case .pullClipboard:
            guard let deviceID else { return }
            await appState.pullPhoneClipboard(from: deviceID)

        // Custom
        case .runMacro(let macroID):
            if let macro = appState.macros.first(where: { $0.id == macroID }) {
                appState.runMacro(macro)
            } else {
                appState.errorMessage = "Selected macro could not be found."
            }
        case .customADBCommand(let command, _):
            guard let target else { return }
            await executeCustomADBCommand(command, label: segment.label, target: target, appState: appState)
        case .openMacApp(let macTarget):
            openMacApplication(macTarget, label: segment.label, appState: appState)
        case .shellScript(let script, _):
            await executeShellScript(script, label: segment.label, appState: appState)
        case .none:
            break
        }
    }

    // MARK: - Helpers

    private func requiresConnectedDevice(_ action: RadialActionType) -> Bool {
        switch action {
        case .openDialer,
             .openTools,
             .refreshConnection,
             .wakeCompanionADB,
             .openMacApp,
             .shellScript,
             .none:
            return false
        default:
            return true
        }
    }

    private func confirmDestructiveAction(_ segment: RadialSegment) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Confirm \(segment.label)"
        alert.informativeText = "Are you sure you want to execute \"\(segment.action.displayName)\"?"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Execute")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func runADBShell(
        _ shellArgs: [String],
        target: String,
        successMessage: String,
        appState: AppState
    ) async {
        appState.clearFeedback()
        do {
            let result = try await processRunner.run(
                executable: appState.adbClient.adbPath,
                arguments: ["-s", target, "shell"] + shellArgs,
                timeout: 15
            )
            if result.succeeded {
                appState.statusMessage = successMessage
            } else {
                appState.errorMessage = "ADB command failed (exit code \(result.exitCode))."
            }
        } catch {
            appState.errorMessage = error.localizedDescription
        }
    }

    private func executeCustomADBCommand(
        _ rawCommand: String,
        label: String,
        target: String,
        appState: AppState
    ) async {
        appState.clearFeedback()
        guard var args = Self.validatedArguments(from: rawCommand) else {
            appState.errorMessage = "Rejected unsafe or empty ADB command."
            return
        }
        if args.first == "adb" {
            args.removeFirst()
        }
        guard !args.isEmpty else {
            appState.errorMessage = "Rejected empty ADB command."
            return
        }

        do {
            let result = try await processRunner.run(
                executable: appState.adbClient.adbPath,
                arguments: ["-s", target] + args,
                timeout: 15
            )
            if result.succeeded {
                appState.statusMessage = "Completed \(label)."
            } else {
                appState.errorMessage = "\(label) failed (exit code \(result.exitCode))."
            }
        } catch {
            appState.errorMessage = error.localizedDescription
        }
    }

    private func executeShellScript(
        _ rawScript: String,
        label: String,
        appState: AppState
    ) async {
        appState.clearFeedback()
        guard let args = Self.validatedArguments(from: rawScript),
              let executable = args.first else {
            appState.errorMessage = "Rejected unsafe or empty script."
            return
        }

        do {
            let result = try await processRunner.run(
                executable: executable,
                arguments: Array(args.dropFirst()),
                timeout: 15
            )
            if result.succeeded {
                appState.statusMessage = "Completed \(label)."
            } else {
                appState.errorMessage = "\(label) failed (exit code \(result.exitCode))."
            }
        } catch {
            appState.errorMessage = error.localizedDescription
        }
    }

    private func openMacApplication(_ target: String, label: String, appState: AppState) {
        appState.clearFeedback()
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            appState.errorMessage = "No Mac application specified."
            return
        }

        let workspace = NSWorkspace.shared
        if trimmed.hasPrefix("/") {
            let appURL = URL(fileURLWithPath: trimmed)
            workspace.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                Task { @MainActor in
                    if let error {
                        appState.errorMessage = error.localizedDescription
                    } else {
                        appState.statusMessage = "Opened \(label)."
                    }
                }
            }
            return
        }

        if let appURL = workspace.urlForApplication(withBundleIdentifier: trimmed) {
            workspace.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                Task { @MainActor in
                    if let error {
                        appState.errorMessage = error.localizedDescription
                    } else {
                        appState.statusMessage = "Opened \(label)."
                    }
                }
            }
            return
        }

        appState.errorMessage = "Could not locate Mac application for \(label)."
    }

    /// Rejects dangerous shell chaining tokens and splits a command into literal arguments.
    nonisolated static func validatedArguments(from rawCommand: String) -> [String]? {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowered = trimmed.lowercased()
        for token in forbiddenShellTokens {
            if lowered.contains(token) {
                return nil
            }
        }

        return splitArguments(trimmed)
    }

    private nonisolated static func splitArguments(_ input: String) -> [String]? {
        var args: [String] = []
        var current = ""
        var quote: Character?

        for char in input {
            if let activeQuote = quote {
                if char == activeQuote {
                    quote = nil
                } else {
                    current.append(char)
                }
            } else if char == "\"" || char == "'" {
                quote = char
            } else if char.isWhitespace {
                if !current.isEmpty {
                    args.append(current)
                    current = ""
                }
            } else {
                current.append(char)
            }
        }

        if quote != nil {
            return nil
        }
        if !current.isEmpty {
            args.append(current)
        }
        return args.isEmpty ? nil : args
    }
}
