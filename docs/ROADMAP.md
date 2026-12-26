# TailDroid Enhancement Roadmap

This document outlines the 4-phase roadmap for TailDroid beyond the core USB / Local Wi-Fi / Tailscale mirroring and background `LaunchAgent` foundation.

---

## Overview

| Phase | Focus | Status |
| --- | --- | --- |
| **Phase 1** | Quality-of-Life & Instant Hardware Control | Completed |
| **Phase 2** | Smart Tailscale & Network Intelligence | Completed |
| **Phase 3** | Notifications & Continuity | Completed |
| **Phase 4** | Security & Distribution Polish | Completed |

---

## Phase 1: Quality-of-Life & Instant Hardware Control
**Status:** Completed

- **Quick Android Hardware Actions**
  - One-click hardware key events (`AndroidKeyEvent`: Power, Wake Up, Sleep, Volume Up/Down/Mute, Back, Home, App Switch) via `adb shell input keyevent`.
  - Auto-rotation toggle (`setAutoRotation`) and one-click ADB server restart (`restartADBServer`).
- **Drag-and-Drop APK & File Install**
  - Drag `.apk` files onto the TailDroid menu bar popover or device card to install via `adb install -r` (`installAPK`).
  - Drag general files to push directly to `/sdcard/Download/`.
- **Audio-Only & Camera Webcam Modes**
  - `StreamMode` support in `DisplayPreferences`:
    - **Mirror** (`mirror`): Standard video + audio screen mirroring.
    - **Audio-Only** (`audioOnly`): Stream Android audio to macOS without opening a video window (`scrcpy --no-video`).
    - **Camera Webcam** (`camera`): Stream the Android camera feed (`scrcpy --video-source=camera`) for use as a high-quality Mac webcam.
- **Global Keyboard Shortcut (`⌘⇧P`)**
  - System-wide macOS hotkey (`⌘⇧P`) to toggle or bring up the active Android device's `scrcpy` window.

---

## Phase 2: Smart Tailscale & Network Intelligence
**Status:** Completed

- **Direct P2P vs. DERP Relay Indicator**
  - Surface whether Tailscale traffic is flowing over a direct peer-to-peer WireGuard path or relayed via a DERP server, alongside live latency telemetry.
- **Auto-Switch Transport**
  - Automatically upgrade from Tailscale to Local Wi-Fi or USB (and vice versa) as network conditions change, without manual disconnect/reconnect.
- **Battery & Thermal Guard**
  - Monitor device battery level and temperature over ADB and optionally warn or throttle bitrate/FPS when the device runs hot or low on battery.

---

## Phase 3: Notifications & Continuity
**Status:** Completed

- **macOS Notification Mirroring**
  - Forward Android notifications to native macOS Notification Center banners with optional app filtering.
- **Two-Way Auto Clipboard Sync**
  - Background clipboard synchronization between macOS and Android even when a `scrcpy` window is not in focus.
- **Pinned App Launcher**
  - Pin favorite Android apps in the TailDroid menu bar to launch directly into a `scrcpy` virtual display or app window.

---

## Phase 4: Security & Distribution Polish
**Status:** Completed

- **Touch ID / Passcode Gate**
  - Optional macOS LocalAuthentication (Touch ID / system password) gate before unlocking device mirroring, file transfer, or pairing management.
- **Custom `.icns` Icon & Signed `.dmg` Packager**
  - Dedicated application icon asset (`TailDroid.icns`) and automated `.dmg` packaging script with Developer ID signing and notarization support.
