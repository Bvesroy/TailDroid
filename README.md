# TailDroid

**TailDroid** is a native macOS menu-bar application and background daemon that mirrors and controls your Android devices over **USB**, **Local Wi-Fi**, or **Tailscale** using `adb` and `scrcpy`.

It automates initial USB-to-wireless ADB onboarding, keeps wireless ADB connections warm in the background via a macOS `LaunchAgent`, enforces strict Tailscale/LAN-only network boundaries, and provides one-click screen mirroring, file transfer, clipboard sync, screenshots, and recording from the macOS menu bar.

---

## Features

- **Automatic Transport Priority**: Connects via **USB** first, falls back to **Local Wi-Fi**, and seamlessly switches to **Tailscale** when you are away from home.
- **9-Step Guided Setup Wizard**: Walks you through USB detection, ADB authorization, Tailscale verification, wireless pairing (`adb pair` or `adb tcpip 5555`), `scrcpy` verification, and unplugged wireless testing.
- **Background `LaunchAgent` (`TailDroidAgent`)**: Monitors macOS network changes (`NWPathMonitor`) and Tailscale peer state, maintaining `autoConnect` devices with jittered exponential backoff and zero aggressive polling loops.
- **Process Deduplication**: Prevents duplicate `scrcpy` windows or concurrent connection storms for the same device target.
- **Menu Bar Controls**: Adjust resolution (`maxSize`), frame rate (`maxFPS`), video bitrate (`videoBitRateMbps`), audio, stay-awake, screen-off mirroring, clipboard sync, file push/pull, screenshots, and screen recording per device.
- **Encrypted Configuration**: Paired device profiles are encrypted at rest with `CryptoKit` AES-GCM (`devices.enc`, `0600`) using a 256-bit master key stored in the macOS Keychain.
- **Security-First Remote Policy**: Blocks ADB connections to public IPv4/IPv6 addresses (restricting remote ADB to Tailscale CGNAT `100.64.0.0/10` / `fd7a:115c:a1e0::/48` and RFC1918 local networks) and verifies device identity (`ro.serialno` / `ro.product.model`).
- **Honest Reboot Detection**: Detects Android reboots via `/proc/sys/kernel/random/boot_id` and port state, surfacing clear recovery instructions when Android resets wireless ADB.

---

## Prerequisites

- **macOS 14.0 (Sonoma) or later**
- **Swift 6.0+** (or Xcode 16+) for building from source
- **Homebrew** (recommended for installing CLI dependencies):
  - `adb` (Android Platform Tools)
  - `scrcpy`
  - `tailscale` (CLI or Tailscale macOS app with CLI enabled)

Install the required CLI tools with Homebrew:

```bash
brew install android-platform-tools scrcpy tailscale
```

Ensure Tailscale is running and signed into the same tailnet on both your Mac and your Android device.

---

## Quick Start

1. **Build and install** TailDroid:
   ```bash
   ./scripts/build_app.sh
   ./scripts/install.sh
   ```
2. **Launch `TailDroid.app`** from `/Applications/TailDroid.app` (or `~/Applications/TailDroid.app`).
3. **Connect your Android phone via USB** with **USB Debugging** enabled in Android Developer Options.
4. Click the **TailDroid** icon in the macOS menu bar and run the **9-Step Setup Wizard** to pair your device over Tailscale.
5. **Unplug the USB cable** when prompted and click **Open Screen** to mirror your Android device wirelessly from anywhere on your tailnet.

---

## Building & Installing

### Build the macOS `.app` Bundle

```bash
./scripts/build_app.sh
```

This compiles `TailDroidApp` and `TailDroidAgent` in release mode (`swift build -c release`), assembles `build/TailDroid.app` (`Contents/MacOS/TailDroid`, `Contents/MacOS/TailDroidAgent`, `Contents/Info.plist`), and applies an ad-hoc signature (`codesign --force --deep --sign -`).

### Install App and `LaunchAgent`

```bash
./scripts/install.sh
```

The installer verifies `adb`, `scrcpy`, and `tailscale` availability, copies `TailDroid.app` into `/Applications/TailDroid.app` (or `~/Applications/TailDroid.app` if non-root), and installs the `com.taildroid.agent` `LaunchAgent` into `~/Library/LaunchAgents/`.

---

## Running Tests

Run the SwiftPM unit test suite:

```bash
swift test
```

> **Note:** Unit tests for encrypted storage use an in-memory key provider (`InMemoryKeyProvider`) so running `swift test` does not modify your macOS Keychain.

---

## Documentation

- [User Guide](docs/USER_GUIDE.md) — 9-step Setup Wizard walkthrough, Menu Bar controls, and troubleshooting.
- [Architecture](docs/ARCHITECTURE.md) — System topology, transport priority, `LaunchAgent` orchestration, process lifecycle, and encrypted storage.
- [Security](docs/SECURITY.md) — Tailscale-only remote ADB policy, AES-GCM + Keychain protection, device identity checks, and pairing revocation.
- [Reboot Limitations](docs/REBOOT_LIMITATIONS.md) — Why unrooted Android wireless ADB does not survive reboots, how TailDroid detects reboots, and recovery steps.
