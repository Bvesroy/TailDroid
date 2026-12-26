import SwiftUI
import TailDroidCore

struct DiagnosticsView: View {
    @ObservedObject var appState: AppState
    let device: PairedDevice
    let state: DeviceConnectionState
    let diagnostic: DiagnosticSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                Text("Connection Telemetry")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                diagnosticRow("Transport", value: modeText)
                diagnosticRow("Target", value: targetText)
                diagnosticRow("Tailscale", value: tailscaleText)
                diagnosticRow("Tailscale Path", value: diagnostic?.tailscalePath?.displayName ?? "Unknown")
                diagnosticRow("Battery", value: batteryText)
                diagnosticRow("ADB Reachable", value: diagnostic?.adbReachable == true ? "Yes" : "No")
                diagnosticRow("scrcpy Stream", value: scrcpyText)
                diagnosticRow("Reconnects", value: "\(diagnostic?.reconnectAttempts ?? 0)")
                diagnosticRow("Last Check", value: healthCheckText)

                if let lastError = diagnostic?.lastError, !lastError.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Last Error")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(lastError)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(10)
            .modernCard()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Background Agent")
                        .font(.system(size: 12, weight: .medium))
                    Text(agentStatusText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(
                    "",
                    isOn: Binding(
                        get: { appState.isLaunchAgentInstalled },
                        set: { appState.setLaunchAgentEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(10)
            .modernCard()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Live Logcat")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Fetch Tail") {
                        Task { await appState.refreshLogcat(for: device.id) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!state.isConnected)
                }
                if !appState.logcatText.isEmpty {
                    ScrollView {
                        Text(appState.logcatText)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 90)
                }
            }
            .padding(10)
            .modernCard()
        }
    }

    private var agentStatusText: String {
        if !appState.isLaunchAgentInstalled {
            return "Disabled — runs only while app is open"
        }
        return appState.isLaunchAgentRunning ? "Running via LaunchAgent" : "Loaded via LaunchAgent"
    }

    private var modeText: String {
        diagnostic?.mode.displayName ?? ConnectionMode.disconnected.displayName
    }

    private var targetText: String {
        if case let .connected(_, target) = state {
            return target
        }
        if let tsIP = device.tailscaleIP, !tsIP.isEmpty {
            return "\(tsIP):\(device.adbPort)"
        }
        if let wifiIP = device.localWiFiIP, !wifiIP.isEmpty {
            return "\(wifiIP):\(device.adbPort)"
        }
        return device.serial
    }

    private var tailscaleText: String {
        guard let diagnostic else { return "Unknown" }
        let status = diagnostic.tailscaleOnline ? "Online" : "Offline"
        if let rtt = diagnostic.tailscaleLatencyMs {
            return String(format: "%@ (%.1f ms)", status, rtt)
        }
        return status
    }

    private var batteryText: String {
        guard let battery = diagnostic?.battery else {
            return "Unknown"
        }
        let chargeState = battery.isCharging ? "Charging" : "Discharging"
        if let temp = battery.temperatureC {
            return String(format: "%d%% · %@ · %.1f°C", battery.level, chargeState, temp)
        }
        return "\(battery.level)% · \(chargeState)"
    }

    private var scrcpyText: String {
        guard let diagnostic, diagnostic.scrcpyRunning else {
            return "Idle"
        }
        if let pid = diagnostic.scrcpyPID {
            return "Active (PID \(pid))"
        }
        return "Active"
    }

    private var healthCheckText: String {
        guard let date = diagnostic?.lastHealthCheck else {
            return "Pending"
        }
        return Self.timeFormatter.string(from: date)
    }

    private func diagnosticRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .medium
        formatter.dateStyle = .none
        return formatter
    }()
}
