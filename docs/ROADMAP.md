# TailDroid Enhancement Roadmap

This document tracks the completed foundation and the broader set of ideas being considered for TailDroid. The upcoming items are **planned concepts, not shipped capabilities or commitments to a particular release date**. Scope and ordering may change after implementation spikes, device testing, and compatibility checks.

TailDroid's longer-term direction is to become **an open-source continuity layer between Android and macOS**: remote control, cross-device workflows, automation, and phone hardware integration over private connections.

---

## Overview

| Phase | Focus | Status |
| --- | --- | --- |
| **Phase 1** | Quality-of-Life & Instant Hardware Control | Completed |
| **Phase 2** | Smart Tailscale & Network Intelligence | Completed |
| **Phase 3** | Notifications & Continuity | Completed |
| **Phase 4** | Security & Distribution Polish | Completed |
| **Phase 5** | Continuity Hub, Companion & Virtual Webcam | Completed |

---

## Completed Foundations

### Phase 1: Quality-of-Life & Instant Hardware Control
**Status:** Completed

- **Quick Android Hardware Actions**
  - One-click hardware key events (`AndroidKeyEvent`: Power, Wake Up, Sleep, Volume Up/Down/Mute, Back, Home, App Switch) via `adb shell input keyevent`.
  - Auto-rotation toggle (`setAutoRotation`) and one-click ADB server restart (`restartADBServer`).
- **Drag-and-Drop APK & File Install**
  - Drag `.apk` files onto the TailDroid menu bar popover or device card to install via `adb install -r` (`installAPK`).
  - Drag general files to push directly to `/sdcard/Download/`.
- **Audio-Only & Camera Preview Modes**
  - `StreamMode` support in `DisplayPreferences`:
    - **Mirror** (`mirror`): Standard video + audio screen mirroring.
    - **Audio-Only** (`audioOnly`): Stream Android audio to macOS without opening a video window (`scrcpy --no-video`).
    - **Camera** (`camera`): Preview the Android camera feed (`scrcpy --video-source=camera`).
- **Global Keyboard Shortcut (`⌘⇧P`)**
  - System-wide macOS hotkey (`⌘⇧P`) to toggle or bring up the active Android device's `scrcpy` window.

### Phase 2: Smart Tailscale & Network Intelligence
**Status:** Completed

- **Direct P2P vs. DERP Relay Indicator**
  - Surface whether Tailscale traffic is flowing over a direct peer-to-peer WireGuard path or relayed via a DERP server, alongside live latency telemetry.
- **Auto-Switch Transport**
  - Automatically upgrade between Tailscale, Local Wi-Fi, and USB as network conditions change, without manual disconnect/reconnect.
- **Battery & Thermal Guard**
  - Monitor device battery level and temperature over ADB and optionally warn or throttle bitrate/FPS when the device runs hot or low on battery.

### Phase 3: Notifications & Continuity
**Status:** Completed

- **macOS Notification Mirroring**
  - Forward Android notifications to native macOS Notification Center banners with optional app filtering.
- **Two-Way Auto Clipboard Sync**
  - Background clipboard synchronization between macOS and Android even when a `scrcpy` window is not in focus.
- **Pinned App Launcher**
  - Pin favorite Android apps in the TailDroid menu bar to launch directly into a `scrcpy` virtual display or app window.

### Phase 4: Security & Distribution Polish
**Status:** Completed

- **Touch ID / Passcode Gate**
  - Optional macOS LocalAuthentication (Touch ID / system password) gate before unlocking device mirroring, file transfer, or pairing management.
- **Custom `.icns` Icon & Signed `.dmg` Packager**
  - Dedicated application icon asset (`TailDroid.icns`) and automated `.dmg` packaging script with Developer ID signing and notarization support.

---

## Phase 5: Continuity Hub, Companion & Virtual Webcam
**Status:** Completed

- **Continuity Hub (`App Bubbles`, `Macros ⌘⇧M`, `Handoff ⌘⇧L`, `Hotspot`, `TailDroid Camera`)**
  - Floating `scrcpy --new-display` / `--start-app` **App Bubbles** with `compact`/`wide`/`mini` presets and unsupported-app fallback.
  - Normalized-coordinate **ADB Macros (`⌘⇧M`)** with optional `CGEventTap` capture, manual editor, and OTP/password/payment safeguards.
  - Bidirectional **Universal Link Handoff (`⌘⇧L`)** with Safari/Chrome AppleScript support and HMAC-authenticated `android-companion/` Share receiver (`28766/tcp`).
  - **Hotspot** capability probe (`cmd wifi status` / `dumpsys wifi`) with honest Android Tethering settings fallback.
  - **TailDroid Camera** (`TailDroidCameraExtension/` CoreMediaIO `CMIOExtension` + `android-companion/` CameraX/MediaCodec H.264 UDP `28767` streamer). See [Continuity Hub Setup](CONTINUITY_SETUP.md).
