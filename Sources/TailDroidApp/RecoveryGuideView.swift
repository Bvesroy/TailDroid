import SwiftUI
import TailDroidCore

/// Explains why Android reboots or disabled Wireless Debugging interrupt remote ADB
/// and guides the user through on-device or optional USB recovery.
public struct RecoveryGuideView: View {
    public let device: PairedDevice
    public let state: DeviceConnectionState
    public let onRetryConnection: () -> Void
    public let onOpenSetupWizard: () -> Void

    public init(
        device: PairedDevice,
        state: DeviceConnectionState,
        onRetryConnection: @escaping () -> Void,
        onOpenSetupWizard: @escaping () -> Void
    ) {
        self.device = device
        self.state = state
        self.onRetryConnection = onRetryConnection
        self.onOpenSetupWizard = onOpenSetupWizard
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    explanationSection
                    onDeviceInstructionsSection
                    usbRecoverySection
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()
            footerSection
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 440, idealHeight: 480)
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            Image(systemName: headerIcon)
                .font(.title)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(headerTitle)
                    .font(.title3.weight(.semibold))
                Text("\(device.name) (\(device.model)) • \(state.statusDescription)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.background)
    }

    private var explanationSection: some View {
        GroupBox("Why Remote ADB Stopped") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Ordinary Android wireless ADB does not survive device reboots without root access.")
                    .font(.subheadline.weight(.medium))

                Text("When an Android phone restarts—or when Wireless Debugging is turned off in Developer options—the background TCP/IP ADB daemon (`adbd` on port \(device.adbPort)) is stopped by Android for security. TailDroid cannot re-enable it remotely over Tailscale until debugging is enabled again.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var onDeviceInstructionsSection: some View {
        GroupBox("Step-by-Step On-Device Recovery") {
            VStack(alignment: .leading, spacing: 8) {
                instructionRow(number: 1, text: "Unlock \(device.name) and open Settings → Developer options.")
                instructionRow(number: 2, text: "Confirm USB debugging is enabled, then turn on Wireless debugging.")
                instructionRow(
                    number: 3,
                    text: "Open the Tailscale app on your Android device and verify it shows Connected\(tailscaleIPDetail)."
                )
                instructionRow(number: 4, text: "Click Retry Connection below to reconnect over Tailscale.")

                if case let .debuggingDisabled(instructions) = state, !instructions.isEmpty {
                    Divider()
                    Text(instructions)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var usbRecoverySection: some View {
        GroupBox("Optional USB Recovery") {
            VStack(alignment: .leading, spacing: 10) {
                Text("If Wireless Debugging cannot be re-enabled on-device or the port reset after a reboot, you can briefly connect the USB cable to re-enable `adb tcpip \(device.adbPort)` without root.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Button {
                    onOpenSetupWizard()
                } label: {
                    Label("Connect via USB to Re-enable Wireless ADB", systemImage: "cable.connector")
                }
                .buttonStyle(.bordered)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footerSection: some View {
        HStack {
            if let ip = device.tailscaleIP {
                Text("Target: \(ip):\(device.adbPort)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Retry Connection") {
                onRetryConnection()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.background)
    }

    private func instructionRow(number: Int, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(number).")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 18, alignment: .trailing)
            Text(text)
                .font(.callout)
        }
    }

    private var headerIcon: String {
        switch state {
        case .rebootDetected:
            return "arrow.clockwise.circle.fill"
        case .debuggingDisabled:
            return "wifi.exclamationmark"
        default:
            return "exclamationmark.triangle.fill"
        }
    }

    private var headerTitle: String {
        switch state {
        case .rebootDetected:
            return "Android Reboot Detected"
        case .debuggingDisabled:
            return "Wireless Debugging Disabled"
        default:
            return "Wireless ADB Recovery Guide"
        }
    }

    private var tailscaleIPDetail: String {
        if let ip = device.tailscaleIP, !ip.isEmpty {
            return " (\(ip))"
        }
        return ""
    }
}
