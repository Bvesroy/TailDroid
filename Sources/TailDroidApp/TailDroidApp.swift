import AppKit
import SwiftUI
import TailDroidCore

@main
struct TailDroidApp: App {
    @StateObject private var appState = AppState()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some Scene {
        MenuBarExtra("TailDroid", systemImage: appState.menuBarIconName) {
            MenuBarView(appState: appState)
        }
        .menuBarExtraStyle(.window)

        Window("Phone Dialer", id: "phone-dialer") {
            PhoneDialerView(appState: appState)
        }
        .windowResizability(.contentSize)

        Window("TailDroid Setup Wizard", id: "setup-wizard") {
            SetupWizardView(
                coordinator: appState.setupWizardCoordinator,
                onComplete: {
                    dismissWindow(id: "setup-wizard")
                }
            )
            .frame(minWidth: 560, minHeight: 480)
        }
        .windowResizability(.contentSize)

        Window("Recovery Guide", id: "recovery-guide") {
            Group {
                if let device = appState.recoveryDevice {
                    RecoveryGuideView(
                        device: device,
                        state: appState.recoveryDeviceState,
                        onRetryConnection: {
                            Task {
                                await appState.reconnectViaUSB(deviceID: device.id)
                            }
                        },
                        onOpenSetupWizard: {
                            appState.prepareSetupWizard()
                            dismissWindow(id: "recovery-guide")
                            openWindow(id: "setup-wizard")
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    )
                } else {
                    Text("No paired device selected.")
                        .foregroundStyle(.secondary)
                        .padding(24)
                }
            }
            .frame(minWidth: 460, minHeight: 380)
        }
        .windowResizability(.contentSize)

        Window("TailDroid Tools", id: "tools-window") {
            Group {
                if let device = appState.selectedDevice {
                    ScrollView {
                        DeviceControlsView(
                            appState: appState,
                            device: device,
                            isConnected: appState.selectedState.isConnected,
                            mode: .tools
                        )
                        .padding(16)
                    }
                    .frame(width: 400, height: 520)
                } else {
                    Text("No connected device")
                        .foregroundStyle(.secondary)
                        .frame(width: 400, height: 520)
                }
            }
        }
        .windowResizability(.contentSize)

        Window("TailDroid Continuity", id: "continuity-window") {
            ContinuityView(appState: appState)
                .frame(minWidth: 660, minHeight: 520)
        }

        Window("TailDroid Radial Studio", id: "radial-editor-window") {
            RadialMenuEditorView(appState: appState)
                .frame(minWidth: 820, minHeight: 560)
        }
    }
}
