import CryptoKit
import Foundation
import Security

/// Abstraction for retrieving or provisioning the 256-bit AES-GCM master key.
public protocol KeyProviding: Sendable {
    func loadOrCreateKey() throws -> SymmetricKey
}

/// Stores and retrieves the 256-bit master key in the macOS Keychain.
public struct KeychainKeyProvider: KeyProviding {
    public let service: String
    public let account: String

    public init(service: String = "com.taildroid.config", account: String = "master-key") {
        self.service = service
        self.account = account
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        if let existing = try loadKey() {
            return existing
        }

        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let status = SecItemAdd(addQuery as CFDictionary, nil)
        if status == errSecSuccess {
            return newKey
        }
        if status == errSecDuplicateItem, let existing = try loadKey() {
            return existing
        }

        throw TailDroidError.storageWriteFailed(
            reason: "Unable to store master key in Keychain (OSStatus \(status))."
        )
    }

    private func loadKey() throws -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw TailDroidError.storageReadFailed(
                reason: "Unable to read master key from Keychain (OSStatus \(status))."
            )
        }
        guard data.count == 32 else {
            throw TailDroidError.storageReadFailed(
                reason: "Invalid master key length in Keychain (\(data.count) bytes, expected 32)."
            )
        }
        return SymmetricKey(data: data)
    }
}

/// Thread-safe in-memory key provider for unit tests so tests never touch the user's Keychain.
public final class InMemoryKeyProvider: KeyProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var key: SymmetricKey?

    public init(initialKey: SymmetricKey? = nil) {
        self.key = initialKey
    }

    public func loadOrCreateKey() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let key {
            return key
        }
        let created = SymmetricKey(size: .bits256)
        self.key = created
        return created
    }
}

/// Thread-safe AES-GCM encrypted persistent store for `[PairedDevice]` configurations.
public final class EncryptedConfigStore: DeviceConfigStoring, @unchecked Sendable {
    private let lock = NSLock()
    private let fileURL: URL
    private let keyProvider: any KeyProviding
    private let fileManager: FileManager

    /// Default encrypted configuration file location:
    /// `~/Library/Application Support/TailDroid/devices.enc`.
    public static var defaultFileURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("TailDroid", isDirectory: true)
            .appendingPathComponent("devices.enc", isDirectory: false)
    }

    public init(
        fileURL: URL = EncryptedConfigStore.defaultFileURL,
        keyProvider: any KeyProviding = KeychainKeyProvider(),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.keyProvider = keyProvider
        self.fileManager = fileManager
    }

    public func loadDevices() throws -> [PairedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return try loadDevicesUnlocked()
    }

    public func saveDevices(_ devices: [PairedDevice]) throws {
        lock.lock()
        defer { lock.unlock() }
        try saveDevicesUnlocked(devices)
    }

    public func upsertDevice(_ device: PairedDevice) throws {
        lock.lock()
        defer { lock.unlock() }
        var devices = try loadDevicesUnlocked()
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        try saveDevicesUnlocked(devices)
    }

    public func removeDevice(id: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        var devices = try loadDevicesUnlocked()
        let initialCount = devices.count
        devices.removeAll { $0.id == id }
        guard devices.count != initialCount else {
            throw TailDroidError.deviceNotFound(id: id)
        }
        try saveDevicesUnlocked(devices)
    }

    // MARK: - Private Unlocked Helpers

    private func loadDevicesUnlocked() throws -> [PairedDevice] {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return []
        }

        let encryptedData: Data
        do {
            encryptedData = try Data(contentsOf: fileURL)
        } catch {
            throw TailDroidError.storageReadFailed(reason: error.localizedDescription)
        }

        let key = try keyProvider.loadOrCreateKey()

        let plaintext: Data
        do {
            let sealedBox = try AES.GCM.SealedBox(combined: encryptedData)
            plaintext = try AES.GCM.open(sealedBox, using: key)
        } catch let error as TailDroidError {
            throw error
        } catch {
            throw TailDroidError.storageReadFailed(
                reason: "Failed to decrypt device configuration: \(error.localizedDescription)"
            )
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode([PairedDevice].self, from: plaintext)
        } catch {
            throw TailDroidError.storageReadFailed(
                reason: "Failed to decode device configuration: \(error.localizedDescription)"
            )
        }
    }

    private func saveDevicesUnlocked(_ devices: [PairedDevice]) throws {
        let parentDir = fileURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(
                at: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw TailDroidError.storageWriteFailed(
                reason: "Failed to create storage directory: \(error.localizedDescription)"
            )
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let plaintext: Data
        do {
            plaintext = try encoder.encode(devices)
        } catch {
            throw TailDroidError.storageWriteFailed(
                reason: "Failed to encode device configuration: \(error.localizedDescription)"
            )
        }

        let key = try keyProvider.loadOrCreateKey()
        let combinedData: Data
        do {
            let sealedBox = try AES.GCM.seal(plaintext, using: key)
            guard let combined = sealedBox.combined else {
                throw TailDroidError.storageWriteFailed(reason: "AES-GCM produced empty combined ciphertext.")
            }
            combinedData = combined
        } catch let error as TailDroidError {
            throw error
        } catch {
            throw TailDroidError.storageWriteFailed(
                reason: "Failed to encrypt device configuration: \(error.localizedDescription)"
            )
        }

        do {
            try combinedData.write(to: fileURL, options: .atomic)
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            throw TailDroidError.storageWriteFailed(reason: error.localizedDescription)
        }
    }
}
