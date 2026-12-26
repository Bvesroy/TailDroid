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
| **Phase 5** | Android Workspace & Activity Handoff | Planned |
| **Phase 6** | Automation Engine & Semantic Control | Planned |
| **Phase 7** | Expanded Cross-Device Continuity | Planned |
| **Phase 8** | Android Phone as Mac Hardware | Planned |
| **Phase 9** | Device Management & Network Intelligence | Planned |
| **Phase 10** | Screen Intelligence & Extension Ecosystem | Planned |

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

## Upcoming / Planned Work

### Phase 5: Android Workspace & Activity Handoff
**Status:** Planned

- **Android App Bubbles / Floating Windows**
  - Open supported Android apps in separate, movable, resizable, pinnable Mac windows.
  - Track every app/display session through one shared lifecycle registry so windows can be managed, restored, and closed reliably.
  - Investigate Android virtual-display and input support per OS/device; document limitations rather than promising universal app compatibility.
- **Multi-App Android Workspace**
  - Save and restore named workspaces containing multiple Android app windows, window positions, sizes, and launch state.
  - Include presets for focused work, communication, media, and study.
- **Universal URL Handoff**
  - Send the current Mac URL to Android and Android URLs to Mac.
  - Add configurable global shortcuts; proposed default is `⌘⇧L`, subject to conflict checks.
  - Prefer native app links when available and fall back to the device's default browser.
- **Universal Activity Handoff**
  - Continue supported reading, video, document, and map activities on the other device using deep links and available app context.

### Phase 6: Automation Engine & Semantic Control
**Status:** Planned

- **ADB Macro Recorder & Replayer**
  - Record supported taps, swipes, key events, text input, and app launches, then replay them from configurable Mac hotkeys.
  - Add named macros, edit/reorder steps, playback speed, pause/stop controls, and visible execution status.
  - Start with deterministic ADB input actions; add semantic selectors as a more robust option than screen coordinates.
- **TailDroid Flow**
  - Build a visual, node-based automation editor for triggers, conditions, actions, variables, delays, bounded loops, retries, and error handling.
  - Reuse the same action/trigger system for hotkeys, macros, device events, and future integrations.
- **Context-Aware Automations**
  - Optional rules based on device state such as battery, charging, selected network, time, or explicitly enabled events.
  - Include per-rule enable/disable, run history, and test/preview mode.
- **Semantic UI Automation**
  - Prefer Android UI hierarchy and accessibility selectors (for example through a companion service or supported automation bridge) over fragile fixed coordinates.
  - Use screenshot/OCR matching only where structured UI information is unavailable; stop and request confirmation when a target is ambiguous.
- **Natural-Language Workflow Drafting**
  - Convert a user's plain-language request into a proposed TailDroid Flow graph.
  - Require review, permission inspection, and explicit activation before a generated workflow can run.

### Phase 7: Expanded Cross-Device Continuity
**Status:** Planned

- **Universal Clipboard 2.0**
  - Extend clipboard sync to supported text, URLs, images, and files.
  - Add clipboard history, item pinning, format handling, size limits, and sensitive-content exclusions.
- **Universal AirDrop**
  - Private local-network transfer with drag-and-drop, multi-file/folder support, progress, resumable transfers, and QR-based pairing.
- **Interactive Notification Centre**
  - Search and filter mirrored Android notifications.
  - Open originating apps and support reply/dismiss actions only where Android and the app expose them.
- **Cross-Device Search**
  - Search permitted files, screenshots, clipboard entries, links, and selected notification content from one Mac interface.
- **Continuity Timeline**
  - Optional, searchable local timeline of selected cross-device activity.
  - Provide retention controls, per-source exclusions, and a clear delete-all action.

### Phase 8: Android Phone as Mac Hardware
**Status:** Planned

- **Native macOS Virtual Webcam**
  - Create a system-wide macOS camera source backed by an Android camera stream, using Apple's supported camera-extension architecture (such as CMIOExtension where appropriate).
  - Treat this as separate from the existing `scrcpy` camera preview: a preview window alone does not make a camera available to every Mac app.
  - Account for extension installation/approval, signing, notarization, supported macOS versions, and reliable teardown.
- **Multi-Camera Studio**
  - Select supported front/rear camera sources, switch cameras, and expose quality/portrait-orientation controls.
- **Wireless Microphone Bridge**
  - Stream phone microphone audio to macOS with input-level monitoring, gain controls, and optional noise processing.
- **Sensor Bridge**
  - Expose explicitly permissioned phone sensor data (accelerometer, gyroscope, magnetometer, orientation, ambient light, and location where granted) to Mac tools and workflows.
- **Universal Input Device**
  - Use the phone as a trackpad, keyboard, presentation remote, media controller, drawing surface, numeric keypad, or game controller.
- **Voice & Document Capture**
  - Capture voice notes and scan documents with perspective correction, OCR, searchable PDF/Markdown export, and optional offline transcription.

### Phase 9: Device Management & Network Intelligence
**Status:** Planned

- **Remote Hotspot Controls**
  - Probe Android version, OEM, and permission capabilities before offering hotspot/tethering controls.
  - Use supported APIs or permitted device-management paths only; provide guided manual fallback where Android restricts programmatic hotspot control.
- **Device Health Dashboard**
  - Add historical graphs for battery, charging, temperature, storage, memory, network quality, and other metrics the device exposes.
  - Support configurable low-battery, high-temperature, and disconnect alerts.
- **Remote File Explorer & App Manager**
  - Browse, search, preview, copy, move, and delete user-accessible files through supported Android storage interfaces such as the Storage Access Framework.
  - Show app inventory and supported app metadata/actions; do not imply access to private app data or bypass Android package/storage protections.
- **Device Presence & Recovery**
  - Optional last-seen status, last-known battery, ring-phone action, disconnect alerts, and user-controlled recovery information.
  - Any location feature must be opt-in, permissioned, and easy to disable.
- **Smart Network Transport**
  - Measure USB, local Wi-Fi, Tailscale direct, and Tailscale relay performance using latency, packet loss, throughput, and stability.
  - Select the best available route and migrate sessions only when the transition can be performed safely.

### Phase 10: Screen Intelligence & Extension Ecosystem
**Status:** Planned

- **Live Screen Intelligence**
  - On explicitly selected captures or user-enabled sessions, provide OCR, text search, translation, and table/text extraction.
  - Prefer on-device processing where practical; make capture state visible and never silently record the screen.
- **Diagnostics & Performance Lab**
  - Measure screen-stream latency, FPS, dropped frames, ADB command time, transfer throughput, camera/mic latency, reconnect reliability, and battery impact.
  - Export diagnostic reports that omit sensitive content by default.
- **Plugin & Integration API**
  - Design a permission-scoped extension interface for integrations such as Home Assistant, Obsidian, browser tools, and local assistants.
  - Require explicit grants for device control, files, notifications, clipboard, sensors, or location, and provide revocation controls.

---

## Cross-Cutting Engineering Priorities

These foundations should be built before or alongside the feature work so capabilities remain consistent and maintainable:

1. **Shared Device & Session Registry** — A single source of truth for connected devices, scrcpy processes, virtual displays, app windows, and session lifecycle.
2. **Connection Manager & Event Bus** — A reusable transport layer and event system for USB, local Wi-Fi, Tailscale, notifications, clipboard, device state, and automation triggers.
3. **Permission & Capability Registry** — Probe what the Android OS, OEM, macOS version, and current grants actually support; expose limitations clearly.
4. **Security-Scoped Actions** — Permissioned APIs instead of unrestricted shell execution; sensitive actions require an explicit user gesture or confirmation.
5. **Diagnostics First** — Establish measurable latency, reliability, throughput, CPU, and battery baselines before optimizing or advertising performance.

## Safety, Privacy & Compatibility Guardrails

- Never automatically approve or bypass biometric checks, 2FA, payment confirmations, account-security prompts, or other sensitive user decisions.
- Do not execute arbitrary shell commands from user-created macros or generated workflows. Use a constrained action catalogue, validation, bounded loops, cancellation, and an execution log.
- Require explicit permissions for notification access, accessibility/UI automation, clipboard history, camera, microphone, sensors, and location; make each capability independently revocable.
- Do not bypass Android storage or app sandbox protections. Use supported APIs and clearly explain when a feature requires user action, a companion service, or elevated privileges.
- Clearly distinguish a live camera preview from an installed and approved system-wide macOS virtual camera.
- Keep private-network transport as the default; do not expose ADB or control endpoints to the public internet.

---

## Suggested Implementation Order

| Priority | Build first | Why |
| --- | --- | --- |
| **P0** | Session registry, capability/permission model, diagnostics baseline | Required infrastructure for reliable app windows, automation, and peripherals |
| **P1** | URL handoff, clipboard upgrades, universal file transfer | High-utility continuity features with comparatively contained scope |
| **P2** | App Bubbles, workspace presets, macro recorder | Makes TailDroid feel like a unified Android desktop companion |
| **P3** | TailDroid Flow, semantic automation, notification actions | Builds a reusable automation layer across the app |
| **P4** | Native virtual webcam, wireless mic, sensor/input bridge | Differentiating hardware integrations with higher platform complexity |
| **P5** | Search, timeline, screen intelligence, plugin ecosystem | Expands TailDroid into a broader continuity platform |

The order is directional, not a release schedule. Individual items may move earlier or later based on device compatibility, macOS API requirements, security review, and user demand.
