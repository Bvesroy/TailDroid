import CoreAudio
import Foundation

/// CoreAudio helper for enumerating macOS audio devices and switching default input/output routes.
public enum MacAudioRouter: Sendable {
    /// Lists all macOS audio output devices with at least one output channel.
    public static func listOutputDevices() -> [MacAudioDevice] {
        listDevices(
            primaryScope: kAudioDevicePropertyScopeOutput,
            defaultSelector: kAudioHardwarePropertyDefaultOutputDevice
        )
    }

    /// Lists all macOS audio input devices with at least one input channel.
    public static func listInputDevices() -> [MacAudioDevice] {
        listDevices(
            primaryScope: kAudioDevicePropertyScopeInput,
            defaultSelector: kAudioHardwarePropertyDefaultInputDevice
        )
    }

    /// Sets the macOS default audio output device by its CoreAudio device UID.
    public static func setDefaultOutputDevice(uid: String) throws {
        try setDefaultDevice(
            uid: uid,
            scope: kAudioDevicePropertyScopeOutput,
            selector: kAudioHardwarePropertyDefaultOutputDevice
        )
    }

    /// Sets the macOS default audio input device by its CoreAudio device UID.
    public static func setDefaultInputDevice(uid: String) throws {
        try setDefaultDevice(
            uid: uid,
            scope: kAudioDevicePropertyScopeInput,
            selector: kAudioHardwarePropertyDefaultInputDevice
        )
    }

    private static func listDevices(
        primaryScope: AudioObjectPropertyScope,
        defaultSelector: AudioObjectPropertySelector
    ) -> [MacAudioDevice] {
        let defaultID = defaultDeviceID(selector: defaultSelector)
        return allDeviceIDs().compactMap { deviceID in
            let outputChannels = channelCount(deviceID: deviceID, scope: kAudioDevicePropertyScopeOutput)
            let inputChannels = channelCount(deviceID: deviceID, scope: kAudioDevicePropertyScopeInput)

            let primaryChannels = primaryScope == kAudioDevicePropertyScopeOutput
                ? outputChannels
                : inputChannels
            guard primaryChannels > 0 else {
                return nil
            }

            guard let uid = readCFStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID),
                  !uid.isEmpty
            else {
                return nil
            }

            let name = readCFStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceNameCFString) ?? uid
            return MacAudioDevice(
                id: uid,
                name: name,
                isInput: inputChannels > 0,
                isOutput: outputChannels > 0,
                isDefault: deviceID == defaultID
            )
        }
    }

    private static func setDefaultDevice(
        uid: String,
        scope: AudioObjectPropertyScope,
        selector: AudioObjectPropertySelector
    ) throws {
        let trimmedUID = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUID.isEmpty else {
            throw TailDroidError.invalidInput(field: "audioDeviceUID", reason: "Audio device UID must not be empty.")
        }

        guard let targetID = allDeviceIDs().first(where: { deviceID in
            channelCount(deviceID: deviceID, scope: scope) > 0 &&
                readCFStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID) == trimmedUID
        }) else {
            let role = scope == kAudioDevicePropertyScopeOutput ? "output" : "input"
            throw TailDroidError.invalidInput(
                field: "audioDeviceUID",
                reason: "No macOS \(role) audio device found with UID '\(trimmedUID)'."
            )
        }

        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var mutableID = targetID
        let size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            size,
            &mutableID
        )
        guard status == noErr else {
            throw TailDroidError.unknown("Failed to set default macOS audio device '\(trimmedUID)' (OSStatus \(status)).")
        }
    }

    private static func allDeviceIDs() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        )
        guard sizeStatus == noErr, size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.stride
        guard count > 0 else {
            return []
        }

        var deviceIDs = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        let dataStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceIDs
        )
        guard dataStatus == noErr else {
            return []
        }

        return deviceIDs.filter { $0 != kAudioObjectUnknown }
    }

    private static func defaultDeviceID(selector: AudioObjectPropertySelector) -> AudioObjectID {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID: AudioObjectID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private static func channelCount(
        deviceID: AudioObjectID,
        scope: AudioObjectPropertyScope
    ) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size)
        guard sizeStatus == noErr, size >= UInt32(MemoryLayout<AudioBufferList>.size) else {
            return 0
        }

        let rawBuffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawBuffer.deallocate() }

        let dataStatus = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawBuffer)
        guard dataStatus == noErr else {
            return 0
        }

        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func readCFStringProperty(
        deviceID: AudioObjectID,
        selector: AudioObjectPropertySelector
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, ptr)
        }
        guard status == noErr, let cfString = value?.takeRetainedValue() else {
            return nil
        }
        return cfString as String
    }
}
