# TailDroid Release Checklist

Use this checklist before cutting or distributing a new macOS release of TailDroid.

---

## 1. Pre-Release Test & Build Verification

- [ ] **Run the full unit test suite**:
  ```bash
  swift test --filter TailDroidCoreTests
  ```
  Confirm all suites (including security, tamper-resistance, and Phase 1–4 feature tests) pass with zero failures.
- [ ] **Verify release compilation**:
  ```bash
  swift build -c release
  ```
- [ ] **Check CLI prerequisites** on the build host:
  - `adb` (`android-platform-tools`)
  - `scrcpy`
  - `tailscale`

---

## 2. Application Icon & Bundle Metadata

- [ ] **Generate `AppIcon.icns`**:
  ```bash
  swift scripts/generate_icon.swift
  ```
  Verify `Resources/AppIcon.icns` is generated cleanly.
- [ ] **Verify `Resources/Info.plist`**:
  - `CFBundleIdentifier`: `com.taildroid.app`
  - `CFBundleName`: `TailDroid`
  - `CFBundleIconFile`: `AppIcon`
  - `LSUIElement`: `true` (menu-bar app without Dock icon)
  - `NSLocalNetworkUsageDescription` is present.

---

## 3. Build & Sign `.app` Bundle

- [ ] **Build `build/TailDroid.app`**:
  ```bash
  ./scripts/build_app.sh
  ```
- [ ] **Verify bundle contents**:
  - `build/TailDroid.app/Contents/MacOS/TailDroid`
  - `build/TailDroid.app/Contents/MacOS/TailDroidAgent`
  - `build/TailDroid.app/Contents/Info.plist`
  - `build/TailDroid.app/Contents/Resources/AppIcon.icns`
- [ ] **Verify code signature**:
  ```bash
  codesign --verify --deep --strict build/TailDroid.app
  ```

---

## 4. Package `.dmg` Installer

- [ ] **Create and sign the `.dmg`**:
  ```bash
  ./scripts/package_dmg.sh
  ```
  Confirm `build/TailDroid-1.0.0.dmg` is created with `TailDroid.app` and an `/Applications` symlink, and passes ad-hoc (or Developer ID) signing.
- [ ] *(Optional for public distribution)* Sign with a **Developer ID Application** certificate and submit for **Apple Notarization** (`xcrun notarytool submit`).

---

## 5. `LaunchAgent` & Installation Verification

- [ ] **Run installer**:
  ```bash
  ./scripts/install.sh
  ```
- [ ] **Verify `LaunchAgent` registration**:
  - Check `~/Library/LaunchAgents/com.taildroid.agent.plist` exists and references `TailDroidAgent`.
  - Confirm `launchctl list | grep com.taildroid.agent` shows the agent loaded.
  - Inspect `~/Library/Logs/TailDroid/agent.log` for clean startup and zero crash loops.

---

## 6. Security Checks

- [ ] **Remote ADB Policy**: Confirm `NetworkSecurityValidator` rejects public IPv4/IPv6 addresses, `0.0.0.0`, `255.255.255.255`, and empty hostnames, allowing only Tailscale CGNAT (`100.64.0.0/10`), Tailscale IPv6 (`fd7a:115c:a1e0::/48`), and RFC1918/link-local LAN addresses.
- [ ] **Encrypted Storage**: Confirm `~/Library/Application Support/TailDroid/devices.enc` is written with `0600` permissions, encrypted with `CryptoKit` AES-GCM, and keyed by the macOS Keychain (`com.taildroid.config` / `master-key`).
- [ ] **Touch ID / Passcode Gate**: Verify `ScreenLockAuthService` (`LAContext` `.deviceOwnerAuthentication`) prompts for Touch ID or macOS password when screen lock protection is enabled.
- [ ] **Secrets Hygiene**: Confirm no tokens, private keys, or personal Tailscale IPs are committed to the repository.
