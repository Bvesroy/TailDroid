import Foundation

/// Verifies connected Android device hardware identity and revokes paired device access.
public struct DeviceIdentityValidator: Sendable {
    private let adb: (any ADBServicing)?

    public init(adb: (any ADBServicing)? = nil) {
        self.adb = adb
    }

    /// Validates that the connected ADB `target` matches `expectedDevice` using the `ADBServicing`
    /// instance supplied at initialization.
    ///
    /// Queries `ro.serialno` (falling back to `ro.boot.serialno`) and `ro.product.model`.
    /// When `expectedDevice.hardwareSerial` is present, requires an exact hardware serial match;
    /// otherwise falls back to comparing `ro.product.model` against `expectedDevice.model`.
    public func validateIdentity(target: String, expectedDevice: PairedDevice) async throws -> Bool {
        guard let adb else {
            throw TailDroidError.adbNotAvailable
        }
        return try await validateIdentity(target: target, expectedDevice: expectedDevice, adb: adb)
    }

    /// Validates that the connected ADB `target` matches `expectedDevice` using the provided `adb` service.
    ///
    /// Queries `ro.serialno` (falling back to `ro.boot.serialno`) and `ro.product.model`.
    /// When `expectedDevice.hardwareSerial` is present, requires an exact hardware serial match;
    /// otherwise falls back to comparing `ro.product.model` against `expectedDevice.model`.
    public func validateIdentity(
        target: String,
        expectedDevice: PairedDevice,
        adb: any ADBServicing
    ) async throws -> Bool {
        let primarySerial = try await adb.getDeviceProperty(target: target, property: "ro.serialno")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bootSerial: String?
        if let primarySerial, !primarySerial.isEmpty {
            bootSerial = primarySerial
        } else {
            bootSerial = try await adb.getDeviceProperty(target: target, property: "ro.boot.serialno")?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let actualModel = try await adb.getDeviceProperty(target: target, property: "ro.product.model")?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let expectedSerial = expectedDevice.hardwareSerial?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expectedSerial.isEmpty {
            guard let actualSerial = bootSerial, !actualSerial.isEmpty else {
                return false
            }
            return actualSerial == expectedSerial
        }

        let expectedModel = expectedDevice.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let actualModel, !actualModel.isEmpty, !expectedModel.isEmpty else {
            return false
        }
        return actualModel.caseInsensitiveCompare(expectedModel) == .orderedSame
    }

    /// Disconnects any active Tailscale or local Wi-Fi ADB targets associated with `deviceID`
    /// and removes the device from `store`.
    public func revokePairing(
        deviceID: UUID,
        adb: any ADBServicing,
        store: any DeviceConfigStoring
    ) async throws {
        let devices = try store.loadDevices()
        guard let device = devices.first(where: { $0.id == deviceID }) else {
            throw TailDroidError.deviceNotFound(id: deviceID)
        }

        var targets: [String] = []
        if let tailscaleIP = device.tailscaleIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tailscaleIP.isEmpty {
            targets.append(formatADBTarget(host: tailscaleIP, port: device.adbPort))
        }
        if let localWiFiIP = device.localWiFiIP?.trimmingCharacters(in: .whitespacesAndNewlines),
           !localWiFiIP.isEmpty {
            targets.append(formatADBTarget(host: localWiFiIP, port: device.adbPort))
        }
        if device.serial.contains(":") {
            targets.append(device.serial)
        }

        var seen = Set<String>()
        for target in targets where seen.insert(target).inserted {
            try? await adb.disconnect(target: target)
        }

        try store.removeDevice(id: deviceID)
    }

    private func formatADBTarget(host: String, port: Int) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "[\(host)]:\(port)"
        }
        return "\(host):\(port)"
    }
}
