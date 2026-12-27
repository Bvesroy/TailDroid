import SwiftUI
import TailDroidCore
import UniformTypeIdentifiers

@MainActor
private final class PhoneDialerViewState: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case keypad = "Keypad"
        case queue = "Auto-Dial"
        var id: String { rawValue }
    }

    enum ScheduleMode: String, CaseIterable, Identifiable {
        case afterHangup = "After Hangup"
        case atTime = "At Time"
        var id: String { rawValue }
    }

    @Published var selectedTab: Tab = .keypad
    @Published var phoneNumber: String = ""
    @Published var useMacAudioAndMic: Bool = true
    @Published var showNotes: Bool = false
    @Published var showAddCall: Bool = false
    @Published var showInCallKeypad: Bool = false
    @Published var noteText: String = ""
    @Published var addCallNumber: String = ""

    // Auto-Dialer Queue inputs
    @Published var queueNumberInput: String = ""
    @Published var scheduleMode: ScheduleMode = .afterHangup
    @Published var scheduledDate: Date = Date().addingTimeInterval(60)
    @Published var showContactPicker: Bool = false

    // Contacts Import & Google Sync
    @Published var showContactsImport: Bool = false
    @Published var googleAccessToken: String = ""
    @Published var googleClientID: String = ""
    @Published var googleClientSecret: String = ""
    @Published var showManualGoogleToken: Bool = false
    @Published var isDropTargeted: Bool = false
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
        let device = appState.selectedDevice
        let isConnected = appState.selectedState.isConnected

        VStack(spacing: 12) {
            headerBar(device: device, isConnected: isConnected)

            if viewState.showContactsImport {
                contactsImportCard
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if case let .ringing(caller) = appState.incomingCallState, let device {
                incomingCallBanner(caller: caller, deviceID: device.id)
            }

            if let call = appState.activeCall {
                activeCallView(call)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.96).combined(with: .opacity),
                        removal: .opacity
                    ))
            } else {
                modeSegmentedControl

                switch viewState.selectedTab {
                case .keypad:
                    dialerKeypadView(device: device, isConnected: isConnected)
                        .transition(.opacity.combined(with: .move(edge: .leading)))
                case .queue:
                    autoDialQueueView(device: device, isConnected: isConnected)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                }
            }

            feedbackArea
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: appState.activeCall != nil)
        .animation(.spring(response: 0.24, dampingFraction: 0.88), value: viewState.selectedTab)
        .padding(16)
        .frame(width: 380)
        .background(.regularMaterial)
        .overlay {
            if viewState.isDropTargeted {
                dropOverlay
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $viewState.isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .onAppear {
            if let device = appState.selectedDevice, appState.selectedState.isConnected {
                Task { await appState.refreshCallDirectory(for: device.id) }
            }
        }
    }

    private var dropOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    Color.accentColor.opacity(0.75),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
            VStack(spacing: 8) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text("Drop to send to Phone")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
        }
        .padding(8)
        .allowsHitTesting(false)
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let device = appState.selectedDevice,
              appState.selectedState.isConnected,
              !providers.isEmpty else {
            return false
        }
        let deviceID = device.id
        var handled = false
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            handled = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    await appState.handleDroppedURLs([url], for: deviceID)
                }
            }
        }
        return handled
    }

    // MARK: - Header & Mode Switcher

    private func headerBar(device: PairedDevice?, isConnected: Bool) -> some View {
        HStack(spacing: 6) {
            TailDroidMorphLogoView(size: 30, cornerRadius: 9)

            VStack(alignment: .leading, spacing: 1) {
                Text(device?.name ?? "No Device")
                    .font(.system(size: 13, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(isConnected ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(isConnected ? "Ready · ⌘⇧C" : "Offline")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if let device {
                HStack(spacing: 5) {
                    Image(systemName: "headphones")
                        .font(.system(size: 10))
                    Text(selectedOutputName(for: device))
                        .font(.system(size: 10.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
                .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
            }

            HStack(spacing: 2) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        viewState.showContactsImport.toggle()
                    }
                } label: {
                    Image(systemName: viewState.showContactsImport ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(viewState.showContactsImport ? Color.accentColor : .secondary)
                        .padding(6)
                        .background(
                            Circle()
                                .fill(viewState.showContactsImport ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                        )
                        .overlay(
                            Circle()
                                .stroke(viewState.showContactsImport ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .help("Import or sync contacts from vCard, CSV, macOS, or Google")

                FeatureInfoBadge(text: "Import or sync contacts from vCard, CSV, macOS, or Google.", size: 8.5)
            }

            if let device {
                HStack(spacing: 2) {
                    Button {
                        Task { await appState.recoverAudioAndTunnel(for: device.id) }
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(6)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                            .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Restart audio routing and ADB tunnel if call audio drops")

                    FeatureInfoBadge(text: "Restart audio routing and ADB tunnel if call audio drops.", size: 8.5)
                }
            }

            HStack(spacing: 2) {
                Button {
                    appState.setDialerAlwaysOnTop(!appState.isDialerAlwaysOnTop)
                } label: {
                    Image(systemName: appState.isDialerAlwaysOnTop ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appState.isDialerAlwaysOnTop ? Color.accentColor : .secondary)
                        .padding(6)
                        .background(
                            Circle()
                                .fill(appState.isDialerAlwaysOnTop ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                        )
                        .overlay(
                            Circle()
                                .stroke(appState.isDialerAlwaysOnTop ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                .help(appState.isDialerAlwaysOnTop ? "Always on Top: Enabled (click to unpin)" : "Always on Top: Disabled (click to pin)")

                FeatureInfoBadge(text: "Keep the dialer window floating above other windows.", size: 8.5)
            }
        }
    }

    private var modeSegmentedControl: some View {
        HStack(spacing: 4) {
            ForEach(PhoneDialerViewState.Tab.allCases) { tab in
                let active = viewState.selectedTab == tab
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        viewState.selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab == .keypad ? "circle.grid.3x3.fill" : "list.bullet.rectangle.portrait")
                            .font(.system(size: 10.5))
                        Text(tab.rawValue)
                            .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                        if tab == .queue && !appState.callScheduler.queue.isEmpty {
                            Text("\(appState.callScheduler.queue.count)")
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.accentColor.opacity(0.2)))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(active ? Color.primary.opacity(0.11) : Color.clear)
                    )
                    .contentShape(Rectangle())
                    .foregroundStyle(active ? .primary : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    private func incomingCallBanner(caller: String?, deviceID: UUID) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "phone.arrow.down.left.fill")
                .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 1) {
                Text("Incoming Call")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.green)
                Text(caller ?? "Unknown")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            Spacer()
            Button("Answer") {
                Task { await appState.answerIncomingCall(for: deviceID, useMacAudio: true) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.mini)
            Button("Reject") {
                Task { await appState.rejectIncomingCall(for: deviceID) }
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.mini)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green.opacity(0.14)))
    }

    // MARK: - Dialer Keypad & Smart Recommendations

    private func dialerKeypadView(device: PairedDevice?, isConnected: Bool) -> some View {
        let recommendations = CallRecommendationEngine.recommend(
            query: viewState.phoneNumber,
            contacts: appState.contacts,
            callLogs: appState.callLogEntries,
            limit: 5
        )

        return VStack(spacing: 10) {
            // Dial Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("Number or name (T9)", text: $viewState.phoneNumber)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .semibold, design: .rounded).monospacedDigit())
                    .onSubmit {
                        startCall(device: device)
                    }

                if !viewState.phoneNumber.isEmpty {
                    Button {
                        viewState.phoneNumber.removeLast()
                    } label: {
                        Image(systemName: "delete.left.fill")
                            .font(.system(size: 14.5))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)

                    Button {
                        viewState.phoneNumber = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14.5))
                            .foregroundStyle(.secondary.opacity(0.8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.primary.opacity(0.09), lineWidth: 0.5))

            // Recent Calls or Smart Contact / Pattern Recommendations
            if viewState.phoneNumber.isEmpty && !appState.callLogEntries.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.accentColor)
                        Text("Recent Calls")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }

                    ForEach(appState.callLogEntries.prefix(5)) { entry in
                        let displayName = resolvedContactName(for: entry)
                        let icon = callDirectionIcon(for: entry.callType)

                        Button {
                            viewState.phoneNumber = entry.number
                        } label: {
                            HStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(icon.color.opacity(0.14))
                                        .frame(width: 24, height: 24)
                                    Image(systemName: icon.name)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(icon.color)
                                }

                                VStack(alignment: .leading, spacing: 0.5) {
                                    Text(displayName ?? entry.number)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    if displayName != nil {
                                        Text(entry.number)
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                if let relTime = relativeTimeString(for: entry.dateMs) {
                                    Text(relTime)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
            } else if !recommendations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color.accentColor)
                        Text(viewState.phoneNumber.isEmpty ? "Recommended for You" : "Best Matches")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }

                    ForEach(recommendations) { rec in
                        Button {
                            viewState.phoneNumber = rec.phoneNumber
                        } label: {
                            HStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(Color.accentColor.opacity(0.14))
                                        .frame(width: 24, height: 24)
                                    Text(String((rec.displayName ?? "#").prefix(1)).uppercased())
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(Color.accentColor)
                                }

                                VStack(alignment: .leading, spacing: 0.5) {
                                    Text(rec.displayName ?? rec.phoneNumber)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .lineLimit(1)
                                    if rec.displayName != nil {
                                        Text(rec.phoneNumber)
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                Spacer()

                                Text(rec.reasonBadge)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.035)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.035)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
            }

            // 3x4 Keypad
            VStack(spacing: 7) {
                ForEach(0..<keypadRows.count, id: \.self) { rowIdx in
                    HStack(spacing: 8) {
                        ForEach(keypadRows[rowIdx], id: \.digit) { key in
                            Button {
                                viewState.phoneNumber.append(key.digit)
                            } label: {
                                VStack(spacing: 0.5) {
                                    Text(key.digit)
                                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                                    Text(key.letters)
                                        .font(.system(size: 8, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.065)))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 0.5))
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

            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Toggle(isOn: $viewState.useMacAudioAndMic) {
                        Text("Mac Mic & Headphones")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("Route call audio and microphone through your Mac")

                    FeatureInfoBadge(text: "Use your Mac's microphone and headphones/speakers for the call.", size: 9)
                }

                Spacer()

                HStack(spacing: 3) {
                    Button {
                        appState.callScheduler.enqueueResolved(viewState.phoneNumber, contacts: appState.contacts)
                        appState.statusMessage = "Added to Auto-Dial queue."
                        viewState.phoneNumber = ""
                    } label: {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 14, weight: .medium))
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.09), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Add this number or contact to the Auto-Dial queue")
                    .disabled(viewState.phoneNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    FeatureInfoBadge(text: "Add the entered number or contact to the Auto-Dial queue.", size: 9)
                }

                HStack(spacing: 3) {
                    Button {
                        guard let device else { return }
                        startCall(device: device)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "phone.fill")
                            Text("Call")
                                .fontWeight(.semibold)
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .help("Place a phone call on your connected Android device")
                    .disabled(!isConnected || viewState.phoneNumber.trimmingCharacters(in: .whitespaces).isEmpty || appState.isPerformingAction)

                    FeatureInfoBadge(text: "Place a phone call using your connected Android device.", size: 9)
                }
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Auto-Dialer Queue (Modern macOS UI)

    private func autoDialQueueView(device: PairedDevice?, isConnected: Bool) -> some View {
        let scheduler = appState.callScheduler
        let autoStartAtTimeIfNeeded = {
            if viewState.scheduleMode == .atTime, !scheduler.isRunning, isConnected, let device {
                appState.startCallQueue(for: device.id, useMacAudio: viewState.useMacAudioAndMic)
            }
        }
        let topRecs = CallRecommendationEngine.recommend(
            query: viewState.queueNumberInput,
            contacts: appState.contacts,
            callLogs: appState.callLogEntries,
            limit: 4
        )

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("Add to Call Queue")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Picker("Schedule Mode", selection: $viewState.scheduleMode) {
                        ForEach(PhoneDialerViewState.ScheduleMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.mini)
                    .frame(width: 170)
                    .help("Choose whether queued calls dial after the previous call ends or at a scheduled time")

                    FeatureInfoBadge(text: "After Hangup dials the next number when a call ends; At Time dials at a scheduled time.", size: 9)
                }

                HStack(spacing: 6) {
                    TextField("Name or number(s) separated by comma", text: $viewState.queueNumberInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12).monospacedDigit())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)))
                        .onSubmit {
                            guard !viewState.queueNumberInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            let date: Date? = viewState.scheduleMode == .atTime ? viewState.scheduledDate : nil
                            scheduler.enqueueResolved(viewState.queueNumberInput, contacts: appState.contacts, scheduledAt: date)
                            viewState.queueNumberInput = ""
                            autoStartAtTimeIfNeeded()
                        }

                    Button {
                        let date: Date? = viewState.scheduleMode == .atTime ? viewState.scheduledDate : nil
                        scheduler.enqueueResolved(viewState.queueNumberInput, contacts: appState.contacts, scheduledAt: date)
                        viewState.queueNumberInput = ""
                        autoStartAtTimeIfNeeded()
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewState.queueNumberInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    HStack(spacing: 3) {
                        Button {
                            viewState.showContactPicker.toggle()
                        } label: {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 17))
                                .foregroundStyle(viewState.showContactPicker ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Browse and add contacts to the call queue")

                        FeatureInfoBadge(text: "Toggle the contact list to pick contacts for the queue.", size: 9)
                    }
                }

                let trimmedQueueQuery = viewState.queueNumberInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedQueueQuery.isEmpty || viewState.showContactPicker {
                    let matchingContacts = filteredQueueContacts(query: trimmedQueueQuery)
                    if !matchingContacts.isEmpty {
                        ScrollView {
                            VStack(spacing: 3) {
                                ForEach(matchingContacts) { contact in
                                    Button {
                                        let date: Date? = viewState.scheduleMode == .atTime ? viewState.scheduledDate : nil
                                        scheduler.enqueue(phoneNumber: contact.number, label: contact.name, scheduledAt: date)
                                        viewState.queueNumberInput = ""
                                        autoStartAtTimeIfNeeded()
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: "person.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(Color.accentColor)
                                            Text(contact.name)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                            Spacer()
                                            Text(contact.number)
                                                .font(.system(size: 10).monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.04)))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .frame(maxHeight: 145)
                    }
                }

                if viewState.scheduleMode == .atTime {
                    HStack {
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        DatePicker(
                            "Call At",
                            selection: $viewState.scheduledDate,
                            in: Date()...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .controlSize(.small)
                        Spacer()
                    }
                }

                if !topRecs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(topRecs) { rec in
                                Button {
                                    let date: Date? = viewState.scheduleMode == .atTime ? viewState.scheduledDate : nil
                                    scheduler.enqueue(phoneNumber: rec.phoneNumber, label: rec.displayName, scheduledAt: date)
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 8.5, weight: .bold))
                                        Text(rec.displayName ?? rec.phoneNumber)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                                    .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Queue (\(scheduler.queue.count))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !scheduler.queue.isEmpty {
                        HStack(spacing: 3) {
                            Button("Clear Finished") {
                                scheduler.clearFinished()
                            }
                            .buttonStyle(.plain)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .help("Remove completed, failed, and cancelled calls from the queue")

                            FeatureInfoBadge(text: "Remove completed, failed, and cancelled items from the queue.", size: 8.5)
                        }
                    }
                    HStack(spacing: 3) {
                        Button {
                            appState.exportCallQueueReport()
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(scheduler.queue.isEmpty ? Color.secondary.opacity(0.4) : Color.secondary)
                        }
                        .buttonStyle(.plain)
                        .disabled(scheduler.queue.isEmpty)
                        .help("Export the call queue and results as a report")

                        FeatureInfoBadge(text: "Export the call queue status and results to a file.", size: 8.5)
                    }
                }

                if scheduler.queue.isEmpty {
                    VStack(spacing: 4) {
                        Image(systemName: "phone.badge.waveform")
                            .font(.system(size: 20))
                            .foregroundStyle(.secondary.opacity(0.7))
                        Text("Add numbers above or tap a recommended contact.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                } else {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(Array(scheduler.queue.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 8) {
                                    Text("\(index + 1)")
                                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 18, height: 18)
                                        .background(Circle().fill(Color.primary.opacity(0.07)))

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.label ?? item.phoneNumber)
                                            .font(.system(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                        HStack(spacing: 5) {
                                            if item.label != nil {
                                                Text(item.phoneNumber)
                                                    .font(.system(size: 9.5).monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            if let scheduledAt = item.scheduledAt {
                                                Text("· \(Self.timeFormatter.string(from: scheduledAt))")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.blue)
                                            } else {
                                                Text("· Auto on hangup")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                    }

                                    Spacer()

                                    statusTag(item.status.displayName, color: colorForQueueStatus(item.status))

                                    if item.status == .pending {
                                        HStack(spacing: 4) {
                                            Button {
                                                scheduler.moveUp(id: item.id)
                                            } label: {
                                                Image(systemName: "chevron.up")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(.secondary.opacity(0.8))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Move Up")

                                            Button {
                                                scheduler.moveDown(id: item.id)
                                            } label: {
                                                Image(systemName: "chevron.down")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(.secondary.opacity(0.8))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Move Down")

                                            Button {
                                                scheduler.remove(id: item.id)
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.system(size: 12))
                                                    .foregroundStyle(.secondary.opacity(0.7))
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                            }
                        }
                    }
                    .frame(height: 130)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))

            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    Toggle("Mac Audio", isOn: $viewState.useMacAudioAndMic)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .help("Route auto-dialed call audio through your Mac mic and speakers")

                    FeatureInfoBadge(text: "Route auto-dialed calls through your Mac's mic and audio output.", size: 8.5)
                }

                HStack(spacing: 3) {
                    Toggle(
                        "Auto-Retry",
                        isOn: Binding(
                            get: { scheduler.autoRetryOnImmediateFailure },
                            set: { scheduler.autoRetryOnImmediateFailure = $0 }
                        )
                    )
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
                    .help("Automatically retry a queued call if it fails immediately")

                    FeatureInfoBadge(text: "Automatically retry a queued call once if it fails immediately.", size: 8.5)
                }

                Spacer()

                if scheduler.isRunning {
                    HStack(spacing: 3) {
                        Button {
                            scheduler.skipCurrent()
                        } label: {
                            Label("Next", systemImage: "forward.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Skip the current call and dial the next pending number")

                        FeatureInfoBadge(text: "Skip the current queued call and move to the next one.", size: 8.5)
                    }

                    HStack(spacing: 3) {
                        Button {
                            appState.stopCallQueue()
                        } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.small)
                        .help("Stop the auto-dialer queue")

                        FeatureInfoBadge(text: "Stop the auto-dialer queue.", size: 8.5)
                    }
                } else {
                    HStack(spacing: 3) {
                        Button {
                            guard let device else { return }
                            appState.startCallQueue(for: device.id, useMacAudio: viewState.useMacAudioAndMic)
                        } label: {
                            Label("Start Auto-Dial", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)
                        .help("Start dialing pending numbers in the queue")
                        .disabled(!isConnected || !scheduler.queue.contains(where: { $0.status == .pending }))

                        FeatureInfoBadge(text: "Begin dialing pending numbers in the queue.", size: 8.5)
                    }
                }
            }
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

                    if appState.isMacMicForwarding {
                        let level = min(max(Double(appState.macMicStreamer.inputLevel), 0), 1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.primary.opacity(0.12))
                                Capsule()
                                    .fill(call.isMuted ? Color.red.opacity(0.5) : Color.green)
                                    .frame(width: max(3, geo.size.width * level))
                            }
                        }
                        .frame(width: 36, height: 6)
                        .animation(.linear(duration: 0.08), value: appState.macMicStreamer.inputLevel)
                        .help("Mac Mic Input Level")
                    }

                    if isRecording {
                        statusTag("REC", color: .red)
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                callActionButton(
                    title: call.isMuted ? "Unmute" : "Mute",
                    icon: call.isMuted ? "mic.slash.fill" : "mic.fill",
                    active: call.isMuted,
                    activeColor: .red,
                    infoText: "Mute or unmute your microphone."
                ) {
                    appState.toggleCallMute()
                }

                callActionButton(
                    title: call.isOnHold ? "Resume" : "Hold",
                    icon: call.isOnHold ? "play.fill" : "pause.fill",
                    active: call.isOnHold,
                    activeColor: .orange,
                    infoText: "Place the active call on hold or resume it."
                ) {
                    Task { await appState.toggleCallHold() }
                }

                callActionButton(
                    title: isRecording ? "Stop Rec" : "Record",
                    icon: isRecording ? "stop.circle.fill" : "record.circle",
                    active: isRecording,
                    activeColor: .red,
                    infoText: "Record call audio to a local file."
                ) {
                    Task { await appState.toggleRecording(deviceID: call.deviceID) }
                }

                callActionButton(
                    title: "Video Call",
                    icon: call.isVideoEnabled ? "video.fill" : "video",
                    active: call.isVideoEnabled,
                    activeColor: .blue,
                    infoText: "Toggle video for the active call."
                ) {
                    Task { await appState.toggleCallVideo() }
                }

                callActionButton(
                    title: "Add Call",
                    icon: "person.badge.plus",
                    active: viewState.showAddCall,
                    activeColor: .accentColor,
                    infoText: "Dial a second number to merge or switch calls."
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
                    activeColor: .accentColor,
                    infoText: "Jot down and save notes for this call."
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
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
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
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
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
                                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                HStack(spacing: 3) {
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
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(viewState.showInCallKeypad ? 0.16 : 0.08)))
                    }
                    .buttonStyle(.plain)
                    .help("Open in-call DTMF keypad for menu prompts")

                    FeatureInfoBadge(text: "Send DTMF tones for automated phone menus.", size: 9)
                }

                HStack(spacing: 4) {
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
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.red))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .help("Hang up and end the active call")

                    FeatureInfoBadge(text: "Hang up and end the active call.", size: 9)
                }
            }
        }
    }

    // MARK: - Helpers

    private func colorForQueueStatus(_ status: ScheduledCallStatus) -> Color {
        switch status {
        case .pending: return .secondary
        case .waitingForTime: return .blue
        case .dialing, .inCall: return .green
        case .completed: return .teal
        case .failed: return .red
        case .cancelled: return .orange
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let relativeTimeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    private func callDirectionIcon(for callType: Int) -> (name: String, color: Color) {
        switch callType {
        case 1: return ("phone.arrow.down.left", .blue)
        case 2: return ("phone.arrow.up.right", .green)
        case 3: return ("phone.down.fill", .red)
        default: return ("phone.fill", .secondary)
        }
    }

    private func resolvedContactName(for entry: CallLogEntry) -> String? {
        if let name = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let normalized = CallRecommendationEngine.normalizePhone(entry.number)
        guard !normalized.isEmpty else { return nil }
        return appState.contacts.first { CallRecommendationEngine.normalizePhone($0.number) == normalized }?.name
    }

    private func relativeTimeString(for dateMs: Int64?) -> String? {
        guard let dateMs, dateMs > 0 else { return nil }
        let date = Date(timeIntervalSince1970: TimeInterval(dateMs) / 1000.0)
        return Self.relativeTimeFormatter.localizedString(for: date, relativeTo: Date())
    }

    private func filteredQueueContacts(query: String) -> [AndroidContact] {
        if query.isEmpty {
            return Array(appState.contacts.prefix(6))
        }
        let lowered = query.lowercased()
        let digitsQuery = CallRecommendationEngine.digitsOnly(query)
        return appState.contacts.filter { contact in
            contact.name.lowercased().contains(lowered) ||
            contact.number.lowercased().contains(lowered) ||
            (!digitsQuery.isEmpty && CallRecommendationEngine.digitsOnly(contact.number).contains(digitsQuery))
        }
        .prefix(6)
        .map { $0 }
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
        infoText: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 5) {
            Button(action: action) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? activeColor.opacity(0.22) : Color.primary.opacity(0.07))
                        .frame(width: 52, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(active ? activeColor : .primary)
                }
            }
            .buttonStyle(.plain)
            .help(infoText ?? title)

            HStack(spacing: 3) {
                Button(action: action) {
                    Text(title)
                        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? activeColor : .secondary)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help(infoText ?? title)

                if let infoText {
                    FeatureInfoBadge(text: infoText, size: 8.5)
                }
            }
        }
        .frame(maxWidth: .infinity)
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
    private var contactsImportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Contacts Import & Sync (\(appState.contacts.count))", systemImage: "person.2.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        viewState.showContactsImport = false
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Button {
                        Task { await appState.importContactsFromFilePanel() }
                    } label: {
                        Label("Import .vcf / .csv", systemImage: "doc.badge.plus")
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .help("Import contacts from a local .vcf (vCard) or .csv file")

                    FeatureInfoBadge(text: "Import contacts from a local .vcf (vCard) or .csv file.", size: 9)
                }

                HStack(spacing: 4) {
                    Button {
                        Task { await appState.importContactsFromMac() }
                    } label: {
                        Label("Mac / Google", systemImage: "person.crop.circle")
                            .font(.system(size: 11, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .help("Import contacts from macOS Contacts, including synced Google accounts")

                    FeatureInfoBadge(text: "Pull contacts from macOS Contacts, including synced Google accounts.", size: 9)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Google Contacts (OAuth2)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                if appState.isGoogleSignedIn {
                    HStack(spacing: 6) {
                        statusTag("Google Connected", color: .green)
                        if let lastSyncedAt = appState.googleOAuthConfig.lastSyncedAt {
                            Text("Synced \(lastSyncedAt, style: .relative) ago")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }

                    HStack(spacing: 6) {
                        HStack(spacing: 3) {
                            Toggle(
                                "Auto-Sync",
                                isOn: Binding(
                                    get: { appState.googleOAuthConfig.autoSyncEnabled },
                                    set: { appState.setGoogleAutoSyncEnabled($0) }
                                )
                            )
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .font(.system(size: 10.5, weight: .medium))
                            .help("Automatically sync Google Contacts in the background")

                            FeatureInfoBadge(text: "Automatically sync Google Contacts periodically in the background.", size: 8.5)
                        }

                        Spacer()

                        HStack(spacing: 3) {
                            Button("Sync Now") {
                                Task { await appState.syncGoogleContactsWithSavedAccount(silent: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .help("Sync Google Contacts immediately")

                            FeatureInfoBadge(text: "Fetch the latest Google Contacts immediately.", size: 8.5)
                        }

                        Button("Sign Out") {
                            appState.signOutGoogleContacts()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    TextField("Google OAuth Client ID (.apps.googleusercontent.com)", text: $viewState.googleClientID)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))
                        .onAppear {
                            if viewState.googleClientID.isEmpty, !appState.googleOAuthConfig.clientID.isEmpty {
                                viewState.googleClientID = appState.googleOAuthConfig.clientID
                            }
                        }

                    SecureField("Client Secret (optional for iOS/PKCE)", text: $viewState.googleClientSecret)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11))

                    HStack(spacing: 4) {
                        Button {
                            let clientID = viewState.googleClientID
                            let clientSecret = viewState.googleClientSecret.isEmpty ? nil : viewState.googleClientSecret
                            Task { await appState.signInWithGoogle(clientID: clientID, clientSecret: clientSecret) }
                        } label: {
                            Label("Sign in with Google", systemImage: "person.badge.key.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("Authenticate with Google OAuth2 to sync Google Contacts")
                        .disabled(viewState.googleClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        FeatureInfoBadge(text: "Sign in with Google OAuth2 to sync your Google Contacts.", size: 9)
                    }
                }

                DisclosureGroup("Manual Access Token", isExpanded: $viewState.showManualGoogleToken) {
                    HStack(spacing: 6) {
                        SecureField("Google OAuth2 Access Token", text: $viewState.googleAccessToken)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))

                        Button("Sync") {
                            let token = viewState.googleAccessToken
                            Task { await appState.syncGoogleContacts(accessToken: token) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(viewState.googleAccessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 4)
                }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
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
