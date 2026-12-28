import AppKit
import Combine
import Foundation

/// Polls `NSPasteboard.general` and an Android device clipboard to keep both in sync without echo loops.
@MainActor
public final class ClipboardSyncWatcher: ObservableObject {
    @Published public private(set) var isRunning: Bool = false

    private var lastPasteboardChangeCount: Int = 0
    private var lastSyncedText: String?
    nonisolated(unsafe) private var pollingTask: Task<Void, Never>?

    public init() {}

    deinit {
        pollingTask?.cancel()
    }

    /// Starts bidirectional clipboard polling between macOS and the active Android device.
    public func start(
        interval: TimeInterval = 2.0,
        onMacClipboardChanged: @escaping @MainActor (String) -> Void,
        pullDeviceClipboard: @escaping @MainActor () async -> String?
    ) {
        stop()

        let pasteboard = NSPasteboard.general
        lastPasteboardChangeCount = pasteboard.changeCount
        lastSyncedText = pasteboard.string(forType: .string)
        isRunning = true

        let pollInterval = max(0.5, interval)

        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(pollInterval))
                guard !Task.isCancelled, let self, self.isRunning else {
                    break
                }

                await self.pollOnce(
                    onMacClipboardChanged: onMacClipboardChanged,
                    pullDeviceClipboard: pullDeviceClipboard
                )
            }
        }
    }

    /// Stops clipboard polling.
    public func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        isRunning = false
    }

    /// Applies clipboard text received from a remote source without echoing it back to Android.
    public func applyRemoteClipboard(_ text: String) {
        guard !text.isEmpty, text != lastSyncedText else {
            return
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        lastPasteboardChangeCount = pasteboard.changeCount
        lastSyncedText = text
    }

    private func pollOnce(
        onMacClipboardChanged: @MainActor (String) -> Void,
        pullDeviceClipboard: @MainActor () async -> String?
    ) async {
        let pasteboard = NSPasteboard.general
        let currentChangeCount = pasteboard.changeCount

        if currentChangeCount != lastPasteboardChangeCount {
            lastPasteboardChangeCount = currentChangeCount
            if let macText = pasteboard.string(forType: .string),
               !macText.isEmpty,
               macText != lastSyncedText {
                lastSyncedText = macText
                onMacClipboardChanged(macText)
                return
            }
        }

        guard let deviceText = await pullDeviceClipboard(),
              !Task.isCancelled,
              isRunning,
              !deviceText.isEmpty,
              deviceText != lastSyncedText else {
            return
        }

        // Avoid overwriting if the user copied something new on macOS while pulling from the device.
        guard pasteboard.changeCount == currentChangeCount else {
            return
        }

        pasteboard.clearContents()
        pasteboard.setString(deviceText, forType: .string)
        lastPasteboardChangeCount = pasteboard.changeCount
        lastSyncedText = deviceText
    }
}
