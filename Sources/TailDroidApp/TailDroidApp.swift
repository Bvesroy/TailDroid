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
                .onChange(of: appState.dialerTriggerNonce) { _, _ in
                    openWindow(id: "phone-dialer")
                    NSApp.activate(ignoringOtherApps: true)
                }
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
    }
}
