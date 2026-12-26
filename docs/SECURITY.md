# TailDroid Security Model

TailDroid is designed to make wireless Android debugging convenient **without** exposing Android Debug Bridge (ADB) to the public internet or leaving device credentials unprotected on disk.

---

## 1. Tailscale-Only Remote ADB Policy

Exposing ADB (`5555/tcp`) on a public IP address allows anyone on the internet to execute shell commands, install APKs, or read device data without authorization if debugging is left open.

`NetworkSecurityValidator` enforces strict address-family and subnet rules before any remote ADB connection is attempted (`validateRemoteADBHost(_:mode:)`):

| Connection Mode | Allowed Targets | Rejected Targets |
| --- | --- | --- |
| `.tailscale` | Tailscale CGNAT IPv4 (`100.64.0.0/10`: first octet `100`, second octet `64...127`) and Tailscale IPv6 (`fd7a:115c:a1e0::/48`) | All public IPv4/IPv6 addresses, non-Tailscale hostnames, and unverified hosts |
| `.localWiFi` | RFC1918 private LAN IPv4 (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`) and link-local IPv4 (`169.254.0.0/16`) | All public IPv4/IPv6 addresses |
| `.usb` | Local USB serial identifiers | N/A |

- **Public Internet Blocking**: Any attempt to connect to a public IPv4 or IPv6 address (or expose port `5555` over a non-Tailscale, non-LAN route) throws a `TailDroidError` and aborts before invoking `adb connect`.
- **Loopback Handling**: `isLoopback(_:)` (`127.0.0.0/8`, `::1`) is explicitly distinguished from valid remote Tailscale/LAN targets.

---

## 2. Encrypted Config Storage (CryptoKit AES-GCM + Keychain)

Paired device records (`PairedDevice`, including serials, Tailscale IPs, hostnames, and preferences) are never stored as plaintext JSON.

- **Cipher**: `EncryptedConfigStore` encrypts and authenticates the serialized `[PairedDevice]` JSON payload using Apple `CryptoKit` **`AES.GCM`** (`AES.GCM.seal` / `AES.GCM.open`), providing both confidentiality and tamper detection.
- **Master Key Protection**: A 256-bit `SymmetricKey` is generated and stored in the **macOS Keychain** (`Security` framework) under:
  - Service: `com.taildroid.config`
  - Account: `master-key`
- **File Permissions**: The encrypted blob at `~/Library/Application Support/TailDroid/devices.enc` is written with **`0600`** POSIX permissions (owner read/write only).
- **Test Isolation**: `EncryptedConfigStore` accepts an injectable `KeyProviding` protocol; production builds use `KeychainKeyProvider`, while unit tests use `InMemoryKeyProvider` so tests never read or modify the user's Keychain.

---

## 3. Device Identity Verification

IP addresses on a local network or tailnet can change, or a different device could listen on a previously used address. Before marking a connection as `.connected`, `DeviceIdentityValidator` verifies the remote device's hardware identity over ADB:

1. Queries `ro.serialno` (and `ro.boot.serialno` as needed) and `ro.product.model` via `ADBServicing.getDeviceProperty(target:property:)`.
2. Compares the live hardware serial against `PairedDevice.hardwareSerial` (when recorded), or falls back to `ro.product.model` against `PairedDevice.model` if `hardwareSerial` is `nil`.
3. **Mismatch Handling**: If the reported identity does not match the expected `PairedDevice`, `DeviceIdentityValidator` rejects the connection so TailDroid never mirrors or sends commands to a spoofed or unintended device.

---

## 4. Pairing Revocation

You can revoke a device's pairing at any time from the TailDroid menu bar (`ConnectionManager.revokePairing(deviceID:)` / `DeviceIdentityValidator.revokePairing(deviceID:adb:store:)`):

1. Terminates any active `scrcpy` session for the device.
2. Runs `adb disconnect` for any active wireless/Tailscale target associated with that device.
3. Removes the `PairedDevice` entry from `EncryptedConfigStore` (`devices.enc`).

To completely revoke ADB trust on the Android side as well, open **Developer Options -> Revoke USB debugging authorizations** on your Android device.

---

## 5. Continuity Hub Security Boundaries

- **Handoff HMAC & Replay Protection**: `HandoffService` (`28766/tcp`) accepts connections only from Tailscale (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`), RFC1918 LAN, or loopback endpoints, validates `http`/`https` URLs, and verifies constant-time **HMAC-SHA256** signatures within a **5-minute (`300s`)** replay window.
- **Macro Safety Safeguards**: `MacroRunner` blocks `inputText` steps matching OTP, 2FA/MFA, password, PIN, card, or payment auto-approval patterns, and `ADBClient.inputText` strips control characters and shell-quotes input.
- **Scoped `CGEventTap`**: Macro recording uses a listen-only `CGEventTap` scoped to the target window frame only when Accessibility permission is granted (`AXIsProcessTrusted()`).
- **Camera Extension Signing**: `TailDroidCameraExtension` requires Xcode **Developer ID Application** signing, Hardened Runtime, `com.apple.developer.system-extension.install`, and explicit user approval in macOS System Settings.
