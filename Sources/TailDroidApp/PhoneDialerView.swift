import SwiftUI
import TailDroidCore

@MainActor
private final class PhoneDialerViewState: ObservableObject {
    @Published var phoneNumber: String = ""
    @Published var useMacAudioAndMic: Bool = true
    @Published var showNotes: Bool = false
    @Published var showAddCall: Bool = false
    @Published var showInCallKeypad: Bool = false
    @Published var showDirectory: Bool = false
    @Published var noteText: String = ""
    @Published var addCallNumber: String = ""
}

struct PhoneDialerView: View {
    @ObservedObject var appState: AppState
    @StateObject private var viewState = PhoneDialerViewState()

    private let keypadRows: [[(digit: String, letters: String)]] = [
        [("1", " "), ("2", "ABC"), ("3", "DEF")],
        [("4", "GHI"), ("5", "JKL"), ("6", "MNO")],
        [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")],
        [("*", " "), ("0", "+"), ("#", " ")]
    ]

    var body: some View {
        VStack(spacing: 10) {
            if case let .ringing(caller) = appState.incomingCallState, let device = appState.selectedDevice {
                incomingCallBanner(caller: caller, deviceID: device.id)
            }

            if let call = appState.activeCall {
                activeCallView(call)
            } else {
                dialerKeypadView
            }
        }
        .padding(18)
        .frame(width: 340)
        .onAppear {
            if let device = appState.selectedDevice, appState.selectedState.isConnected {
                Task { await appState.refreshCallDirectory(for: device.id) }
            }
        }
    }

    private func incomingCallBanner(caller: String?, deviceID: UUID) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "phone.arrow.down.left.fill")
                    .foregroundStyle(.green)
                Text("Incoming: \(caller ?? "Unknown")")
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
            }
            HStack(spacing: 8) {
                Button("Answer (Mac Audio)") {
                    Task { await appState.answerIncomingCall(for: deviceID, useMacAudio: true) }
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.small)

                Button("Reject") {
                    Task { await appState.rejectIncomingCall(for: deviceID) }
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green.opacity(0.14)))
    }

    // MARK: - Dialer Keypad

    private var dialerKeypadView: some View {
        let device = appState.selectedDevice
        let isConnected = appState.selectedState.isConnected

        return VStack(spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.green.opacity(0.18))
                        .frame(width: 30, height: 30)
                    Image(systemName: "phone.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.green)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(device?.name ?? "No Device")
                        .font(.system(size: 13, weight: .semibold))
                    Text(isConnected ? "Ready · ⌘⇧C" : "Offline")
                        .font(.system(size: 10.5))
                        .foregroundStyle(isConnected ? .green : .orange)
                }

                Spacer()

                if let device {
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            viewState.showDirectory.toggle()
                        }
                        if viewState.showDirectory {
                            Task { await appState.refreshCallDirectory(for: device.id) }
                        }
                    } label: {
                        Image(systemName: "person.2.fill")
                            .font(.system(size: 11))
                            .padding(6)
                            .background(Circle().fill(Color.primary.opacity(viewState.showDirectory ? 0.16 : 0.06)))
                    }
                    .buttonStyle(.plain)
                    .help("Contacts & Recent Calls")

                    HStack(spacing: 4) {
                        Image(systemName: "headphones")
                            .font(.system(size: 10))
                        Text(selectedOutputName(for: device))
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
            }

            if viewState.showDirectory {
                directoryDrawer(device: device)
            }

            // Sleek Dial Bar
            HStack(spacing: 8) {
                Image(systemName: "number")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)

                TextField("Type or dial number", text: $viewState.phoneNumber)
                    .textFieldStyle(.plain)
                    .font(.system(size: 21, weight: .semibold, design: .rounded).monospacedDigit())
                    .multilineTextAlignment(.leading)
                    .onSubmit {
                        startCall(device: device)
                    }

                if !viewState.phoneNumber.isEmpty {
                    Button {
                        viewState.phoneNumber.removeLast()
                    } label: {
                        Image(systemName: "delete.left.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Backspace")

                    Button {
                        viewState.phoneNumber = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                    .help("Clear")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.065))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
            )

            VStack(spacing: 8) {
                ForEach(0..<keypadRows.count, id: \.self) { rowIdx in
                    HStack(spacing: 10) {
                        ForEach(keypadRows[rowIdx], id: \.digit) { key in
                            Button {
                                viewState.phoneNumber.append(key.digit)
                            } label: {
                                VStack(spacing: 1) {
                                    Text(key.digit)
                                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                                    Text(key.letters)
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(Color.primary.opacity(0.07))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .stroke(Color.primary.opacity(0.07), lineWidth: 0.5)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .simultaneousGesture(
                                LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                                    if key.digit == "0" {
                                        viewState.phoneNumber.append("+")
                                    }
                                }
                            )
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $viewState.useMacAudioAndMic) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Use Mac Mic & Headphones")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("Headless call audio (voice-call-downlink) + AudioPolicy mic")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )

            Button {
                startCall(device: device)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "phone.fill")
                    Text("Start Call")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.green)
                )
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(!isConnected || viewState.phoneNumber.trimmingCharacters(in: .whitespaces).isEmpty || appState.isPerformingAction)

            feedbackArea
        }
    }

    // MARK: - Active Call Screen

    private func activeCallView(_ call: ActiveCallSession) -> some View {
        let isRecording = appState.isRecordingByDevice[call.deviceID] != nil

        return VStack(spacing: 14) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill((call.isOnHold ? Color.orange : Color.green).opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: call.isOnHold ? "pause.fill" : "phone.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(call.isOnHold ? .orange : .green)
                }

                Text(call.primaryNumber)
                    .font(.system(size: 19, weight: .semibold, design: .rounded).monospacedDigit())

                if let second = call.secondaryNumber {
                    Text("+ \(second)")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    TimelineView(.periodic(from: call.startedAt, by: 1.0)) { context in
                        let elapsed = max(0, Int(context.date.timeIntervalSince(call.startedAt)))
                        let mins = elapsed / 60
                        let secs = elapsed % 60
                        Text(String(format: "%02d:%02d", mins, secs))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if call.isOnHold {
                        statusTag("On Hold", color: .orange)
                    } else if call.isMuted {
                        statusTag("Muted", color: .red)
                    } else if appState.isMacMicForwarding {
                        statusTag("Mac Mic", color: .green)
                    }

                    if isRecording {
                        statusTag("REC", color: .red)
                    }
                }
            }
            .padding(.top, 2)

            // 6-button Call Controls Grid
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                callActionButton(
                    title: call.isMuted ? "Unmute" : "Mute",
                    icon: call.isMuted ? "mic.slash.fill" : "mic.fill",
                    active: call.isMuted,
                    activeColor: .red
                ) {
                    appState.toggleCallMute()
                }

                callActionButton(
                    title: call.isOnHold ? "Resume" : "Hold",
                    icon: call.isOnHold ? "play.fill" : "pause.fill",
                    active: call.isOnHold,
                    activeColor: .orange
                ) {
                    Task { await appState.toggleCallHold() }
                }

                callActionButton(
                    title: isRecording ? "Stop Rec" : "Record",
                    icon: isRecording ? "stop.circle.fill" : "record.circle",
                    active: isRecording,
                    activeColor: .red
                ) {
                    Task { await appState.toggleRecording(deviceID: call.deviceID) }
                }

                callActionButton(
                    title: "Video Call",
                    icon: call.isVideoEnabled ? "video.fill" : "video",
                    active: call.isVideoEnabled,
                    activeColor: .blue
                ) {
                    Task { await appState.toggleCallVideo() }
                }

                callActionButton(
                    title: "Add Call",
                    icon: "person.badge.plus",
                    active: viewState.showAddCall,
                    activeColor: .accentColor
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewState.showAddCall.toggle()
                        if viewState.showAddCall {
                            viewState.showNotes = false
                            viewState.showInCallKeypad = false
                        }
                    }
                }

                callActionButton(
                    title: "Notes",
                    icon: "note.text",
                    active: viewState.showNotes,
                    activeColor: .accentColor
                ) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewState.showNotes.toggle()
                        if viewState.showNotes {
                            viewState.showAddCall = false
                            viewState.showInCallKeypad = false
                        }
                    }
                }
            }

            if viewState.showAddCall {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Add Second Call")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        TextField("Phone number", text: $viewState.addCallNumber)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12).monospacedDigit())
                        Button("Dial") {
                            let num = viewState.addCallNumber
                            viewState.addCallNumber = ""
                            viewState.showAddCall = false
                            Task { await appState.addCall(number: num) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(viewState.addCallNumber.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }

            if viewState.showNotes {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Call Notes")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Save Note") {
                            appState.saveCallNote(viewState.noteText, number: call.primaryNumber)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(viewState.noteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    TextEditor(text: $viewState.noteText)
                        .font(.system(size: 11.5))
                        .frame(height: 82)
                        .padding(4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor))
                        )
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            }

            if viewState.showInCallKeypad {
                VStack(spacing: 5) {
                    ForEach(0..<keypadRows.count, id: \.self) { rowIdx in
                        HStack(spacing: 6) {
                            ForEach(keypadRows[rowIdx], id: \.digit) { key in
                                Button {
                                    Task { await appState.sendDTMF(key.digit, for: call.deviceID) }
                                } label: {
                                    Text(key.digit)
                                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 30)
                                        .background(
                                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .fill(Color.primary.opacity(0.07))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewState.showInCallKeypad.toggle()
                        if viewState.showInCallKeypad {
                            viewState.showNotes = false
                            viewState.showAddCall = false
                        }
                    }
                } label: {
                    Image(systemName: "circle.grid.3x3.fill")
                        .font(.system(size: 14))
                        .frame(width: 44, height: 40)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.primary.opacity(viewState.showInCallKeypad ? 0.16 : 0.08))
                        )
                }
                .buttonStyle(.plain)
                .help("Keypad")

                Button {
                    viewState.showNotes = false
                    viewState.showAddCall = false
                    viewState.showInCallKeypad = false
                    Task { await appState.endPhoneCall(for: call.deviceID) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "phone.down.fill")
                        Text("End Call")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.red)
                    )
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }

            feedbackArea
        }
    }

    private func directoryDrawer(device: PairedDevice?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Recents & Contacts")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

            if appState.callLogEntries.isEmpty && appState.contacts.isEmpty {
                Text("No call log or contacts returned (check phone permissions).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(appState.callLogEntries.prefix(6)) { entry in
                            Button {
                                viewState.phoneNumber = entry.number
                                viewState.showDirectory = false
                            } label: {
                                HStack {
                                    Image(systemName: "clock.arrow.circlepath")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                    Text(entry.name ?? entry.number)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(entry.number)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(appState.contacts.prefix(10)) { contact in
                            Button {
                                viewState.phoneNumber = contact.number
                                viewState.showDirectory = false
                            } label: {
                                HStack {
                                    Image(systemName: "person.crop.circle")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.blue)
                                    Text(contact.name)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(contact.number)
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 3)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 110)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }

    private func selectedOutputName(for device: PairedDevice) -> String {
        if let uid = device.preferences.preferredMacOutputUID,
           let match = appState.macOutputDevices.first(where: { $0.id == uid }) {
            return match.name
        }
        return appState.macOutputDevices.first(where: { $0.isDefault })?.name ?? "Mac Output"
    }

    private func callActionButton(
        title: String,
        icon: String,
        active: Bool,
        activeColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? activeColor.opacity(0.22) : Color.primary.opacity(0.07))
                        .frame(width: 52, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(active ? activeColor : .primary)
                }
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? activeColor : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func statusTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    @ViewBuilder
    private var feedbackArea: some View {
        if let err = appState.errorMessage {
            Text(err)
                .font(.caption2)
                .foregroundStyle(.red)
                .lineLimit(2)
        } else if let status = appState.statusMessage {
            Text(status)
                .font(.caption2)
                .foregroundStyle(.green)
                .lineLimit(2)
        }
    }

    private func startCall(device: PairedDevice?) {
        guard let device else { return }
        let number = viewState.phoneNumber
        let useAudio = viewState.useMacAudioAndMic
        Task {
            await appState.startPhoneCall(for: device.id, phoneNumber: number, useMacAudioAndMic: useAudio)
        }
    }
}
