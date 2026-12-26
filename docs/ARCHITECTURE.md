# TailDroid Architecture

TailDroid is structured as a Swift Package (`Package.swift`, `swift-tools-version: 6.0`, `.macOS(.v14)`) with three main targets:

- **`TailDroidCore`** (library): Domain models, service protocols, security validators, encrypted storage, subprocess wrappers, Tailscale/ADB/`scrcpy` managers, the reconnection engine, and Continuity services (`AppBubbleManager`, `MacroRepository`/`MacroRecorder`/`MacroRunner`, `HandoffService`, `HotspotController`, `CameraStreamManager`, `VirtualCameraManager`).
- **`TailDroidApp`** (executable): SwiftUI `MenuBarExtra` (`LSUIElement = true`) desktop application for onboarding, live device control, Continuity Hub (`ContinuityViews`), diagnostics, and preferences.
- **`TailDroidAgent`** (executable): Lightweight headless background daemon managed by macOS `LaunchAgent` (`com.taildroid.agent`) that keeps `autoConnect` devices warm.
- **`TailDroidCameraExtension/`** (CoreMediaIO System Extension): Native `CMIOExtension` (`com.taildroid.app.camera-extension`) exposing **TailDroid Camera** to macOS video apps (built & Developer ID signed via XcodeGen).
- **`android-companion/`** (Android Kotlin app): Companion app providing `Intent.ACTION_SEND` HMAC URL handoff (`ShareHandoffActivity` → TCP `28766`) and CameraX/MediaCodec H.264 UDP streaming (`CameraStreamService` → UDP `28767`).

---

## System Topology

```text
+-----------------------------------------------------------------------+
| macOS Host (14.0+)                                                    |
|                                                                       |
|  +---------------------------+     +-------------------------------+  |
|  | TailDroidApp (MenuBar UI) |     | TailDroidAgent (LaunchAgent)  |  |
|  | - SetupWizardCoordinator  |     | - Headless autoConnect loop   |  |
|  | - ConnectionManager       |     | - BackoffScheduler            |  |
|  +-------------+-------------+     +---------------+---------------+  |
|                |                                   |                  |
|                +-----------------+-----------------+                  |
|                                  v                                    |
|                +-----------------------------------+                  |
|                |           TailDroidCore           |                  |
|                | - ConnectionPriorityResolver      |                  |
|                | - ADBClient / ScrcpyManager       |                  |
|                | - TailscaleClient / NetworkMonitor|                  |
|                | - NetworkSecurityValidator        |                  |
|                | - DeviceIdentityValidator         |                  |
|                | - EncryptedConfigStore (Keychain) |                  |
|                +--------+--------+--------+--------+                  |
|                         |        |        |                           |
|                         v        v        v                           |
|                      [ adb ] [scrcpy] [tailscale]                     |
+-------------------------+--------+--------+---------------------------+
                          |        |        |
        +-----------------+--------+--------+-----------------+
        |                 |                 |                 |
        v (1. USB)        v (2. Local WiFi) v (3. Tailscale)  |
+-------+-----------------+-----------------+-----------------+-------+
| Android Device                                                      |
| - adbd (USB or TCP port 5555)                                       |
| - Tailscale Android App (100.64.0.0/10 / fd7a:115c:a1e0::/48)       |
+---------------------------------------------------------------------+
```

---

## Connection Priority & Transport Resolution

`ConnectionPriorityResolver` evaluates reachable transports for a `PairedDevice` in strict priority order so the lowest-latency, most reliable path is always preferred:

1. **USB (`.usb`)**
   - Checks `adb devices -l` for an existing authorized USB entry (`!isWireless`) matching `device.serial` or `device.hardwareSerial`.
   - Preferred whenever the phone is physically plugged in.
2. **Local Wi-Fi (`.localWiFi`)**
   - Uses `device.localWiFiIP` with `device.adbPort` (default `5555`) if present and validated as a private LAN IPv4 address (`NetworkSecurityValidator.isPrivateLANIPv4`).
   - Reuses an already-connected `<localWiFiIP>:<port>` entry in `adb devices` if authorized.
3. **Tailscale (`.tailscale`)**
   - Queries `TailscaleServicing.resolvePeer(matching:)` (via `tailscale status --json`) to dynamically resolve the peer's current Tailscale IP (preferring CGNAT IPv4 `100.64.0.0/10`) by `tailscaleHostname`, `dnsName`, or last known `tailscaleIP`.
   - Validates the resolved IP via `NetworkSecurityValidator.validateRemoteADBHost(_:mode:)` and targets `<ip>:<device.adbPort>`.

### Reconnection & Backoff

`ConnectionManager` coordinates connection attempts across multiple devices simultaneously:

- **In-flight deduplication**: `inFlightConnections: Set<UUID>` prevents concurrent connection attempts for the same device.
- **Connection reuse**: Existing authorized ADB targets are verified and reused before issuing a new `adb connect`.
- **Exponential backoff**: `BackoffScheduler` computes jittered exponential delays (default `baseDelay = 2.0s`, `multiplier = 2.0`, `maxDelay = 120.0s`, `jitterFraction = 0.2`, `maxConsecutiveAttempts = 10`). After reaching `maxConsecutiveAttempts`, it stops aggressive retries and waits for a network change or manual user trigger.
- **Network change triggers**: `NetworkMonitor` wraps `Network.NWPathMonitor` on a dedicated `DispatchQueue`. When connectivity or interface state changes, `ConnectionManager.handleNetworkChange(isAvailable:)` resets backoff counters and triggers reconnection for `autoConnect` devices.

---

## LaunchAgent Background Orchestration

`TailDroidAgent` is installed as a user `LaunchAgent` at `~/Library/LaunchAgents/com.taildroid.agent.plist` and managed by `LaunchAgentManager` using `launchctl bootstrap` / `bootout` (with `load` / `unload` fallback).

- **Configuration**: `Resources/com.taildroid.agent.plist` sets `RunAtLoad = true`, `KeepAlive = true`, and `ThrottleInterval = 10` seconds.
- **Behavior**: On startup, `TailDroidAgent` loads encrypted `PairedDevice` records, monitors Tailscale status and `NWPathMonitor` events, and keeps wireless ADB sessions warm for devices with `autoConnect == true`.
- **Logging & Signals**: Logs are written to `~/Library/Logs/TailDroid/agent.log`. `SIGTERM` and `SIGINT` are handled cleanly to tear down monitors and exit gracefully.

---

## `scrcpy` & ADB Process Lifecycle & Deduplication

All external CLI invocations (`adb`, `scrcpy`, `tailscale`) flow through `ProcessRunning` (`ProcessRunner`):

- **Binary Discovery**: `BinaryLocator` searches standard locations (`/opt/homebrew/bin/`, `/usr/local/bin/`, `/usr/bin/`).
- **Safe Subprocess Execution**: `ProcessRunner.run(executable:arguments:timeout:)` captures `stdout` and `stderr` without pipe deadlocks and enforces timeouts by terminating stalled child processes.
- **`scrcpy` Deduplication**: `ScrcpyManager` tracks active sessions in a synchronized `[String: Int32]` map (`target -> PID`). Before spawning a new `scrcpy` process, it checks `isRunning(for: target)` and `processRunner.isProcessRunning(pid:)` (`kill(pid, 0) == 0`). If a live process already exists for that target, its PID is returned instead of launching a duplicate window.
- **Clean Termination**: `stop(for:)` and `stopAll()` send `SIGTERM` via `terminateProcess(pid:)` and clear tracked entries.

---

## Encrypted Configuration Storage

`EncryptedConfigStore` implements `DeviceConfigStoring` to persist `[PairedDevice]` securely:

- **Storage Path**: `~/Library/Application Support/TailDroid/devices.enc` (written with `0600` POSIX file permissions).
- **Encryption**: Serializes `[PairedDevice]` to JSON and encrypts the payload using `CryptoKit` `AES.GCM.seal` / `AES.GCM.open`.
- **Key Management**: Uses a `KeyProviding` abstraction. By default, `KeychainKeyProvider` generates and stores a 256-bit `SymmetricKey` in the macOS Keychain (`service: com.taildroid.config`, `account: master-key`). Unit tests inject `InMemoryKeyProvider` to avoid touching the user's Keychain.
- **Thread Safety**: Protected by `NSLock` (`@unchecked Sendable`) for safe concurrent access.
