<div align="center">

<img src="docs/assets/taildroid-logo.png" alt="TailDroid Logo" width="128" height="128" />

# TailDroid

**Persistent, zero-terminal Android remote control, audio routing & calling for macOS — over USB, Local Wi-Fi, and Tailscale.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/Bvesroy/TailDroid)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=for-the-badge&logo=swift&logoColor=white)](https://swift.org)
[![Tests](https://img.shields.io/badge/Tests-92%20Passing-2EA44F?style=for-the-badge&logo=checkmarx&logoColor=white)](Tests/TailDroidCoreTests)
[![Release v1.1.0](https://img.shields.io/badge/Release-v1.1.0%20DMG-0A84FF?style=for-the-badge&logo=github)](https://github.com/Bvesroy/TailDroid/releases/tag/v1.1.0)

*Pair once over USB. Control your phone anywhere on your tailnet — with Metal-accelerated `scrcpy`, CoreAudio headphone routing, rootless `AudioPolicy` Mac mic injection, and a floating Phone Dialer.*

</div>

---

## ✨ Everything TailDroid Does

### 🚀 Seamless Connectivity & Background Automation
- 🔌 **One-Time 9-Step Setup Wizard** — Guided USB onboarding (`adb devices` → auth → Tailscale peer check → `adb tcpip` / Wireless Debugging → `scrcpy` check → unplug & verify wireless).
- 🔀 **Smart Transport Priority** — Automatically connects via **USB → Local Wi-Fi → Tailscale** and **upgrades live** without dropping your `scrcpy` session when a faster link appears.
- 🧠 **Background `LaunchAgent` (`TailDroidAgent`)** — Watches macOS network transitions (`NWPathMonitor`) and Tailscale peers with jittered exponential backoff and zero duplicate processes.
- 📡 **Direct P2P vs. DERP Relay Intelligence** — Shows live latency (`ms`) and `Direct` vs. `Relay` status, with a 1-click **Tailscale Saver (4 Mbps)** switch when relayed.
- 🔋 **Battery & Thermal Guard** — Live battery %, charging indicator, and thermal warning (`>= 42°C`) right in the menu bar.
- 🔄 **Honest Reboot Detection** — Detects Android reboots via `boot_id` and port state, surfacing clear recovery instructions (since unrooted Android resets wireless ADB on reboot).

### 🖥️ Smooth Metal Mirroring & Display Control
- ⚡ **Hardware-Accelerated `scrcpy` (Metal + H.265/HEVC)** — Zero video buffering (`--video-buffer=0`), `--render-driver=metal`, `--no-mipmaps`, and `i-frame-interval=1` for crisp, low-latency wireless control.
- 🎛️ **One-Click Performance Profiles** — **Ultra Smooth** (`90fps / 1280p`), **Balanced** (`60fps / 1600p`), **Sharp** (`60fps / 1920p`), and **Tailscale Saver** (`60fps / 1080p / 4M`).
- 🎬 **3 Stream Modes** — **Mirror** (Screen + Audio), **Audio Only** (`--no-video`), and **Camera** (`--video-source=camera` webcam mode).
- 📌 **Always on Top** (`--always-on-top`) — Pin your phone screen above every macOS window.
- ⌨️ **Global Hotkeys** — **`⌘⇧P`** toggles your phone screen; **`⌘⇧C`** opens the Phone Dialer from anywhere.

### 🎧 Headphone Audio, Mac Mic Bridge & Phone Dialer
- 🎧 **Mac Headphone & Mic Selector** — Pick any CoreAudio output (AirPods, headphones, USB DAC) and microphone input directly from the **Audio** tab.
- 🔊 **All 11 `scrcpy` Audio Sources + Fallback** — `Device Output`, `App Playback` (`--audio-dup`), `Phone Mic` variants, `Voice Call (Downlink/Uplink)`, and `Voice Performance`, with **Opus / AAC / FLAC / Raw PCM**, bitrate (`64K–256K`), `>= 100 ms` wireless jitter buffer, and automatic fallback.
- 🎙️ **Rootless Mac Mic → Android (`AudioPolicy` DEX)** — Streams 48 kHz Int16 mono PCM over `adb reverse tcp:28765` into Android 13–15's `AudioPolicy` loopback mix (`taildroid-mic.dex`), injecting your Mac mic into **Voice Recorder & VoIP apps** without root. *(Cellular SIM baseband calls still require Bluetooth HFP or USB-C.)*
- 📞 **Phone Dialer & Active Call Screen (`⌘⇧C`)** — Tactile 12-key keypad that dials without sharing the screen, then transitions into an **Active Call Screen** with **Mute**, **Hold**, **Record**, **Video Call**, **Add Call**, **Call Notes** (saved to `Documents/TailDroid/CallNotes`), **Keypad**, and **End Call**.

### 🛠️ Continuity, Hardware Controls & Security
- 📱 **Instant Hardware Controls** — **Wake/Lock**, **Vol - / Vol + / Mute**, **Back / Home / Recents**, **Auto-Rotate**, and **Restart ADB**.
- 📦 **Drag-and-Drop APK Install & File Transfer** — Drop `.apk` files to run `adb install -r`, or drop any file to push to `/sdcard/Download/`.
- 📌 **Pinned App Launcher & Continuity Hub** — Pin favorite Android apps (`pm list packages -3`), launch floating **App Bubbles** (`--new-display` / `--start-app`), run **ADB Macros (`⌘⇧M`)**, hand off links (**`⌘⇧L`**), probe **Hotspot** state, and stream **TailDroid Camera**.
- 📋 **Two-Way Auto Clipboard Sync & Notification Mirroring** — Syncs macOS ↔ Android clipboards and mirrors Android notifications as native macOS alerts (click to open screen).
- 📸 **1-Click Screenshot & Screen Recording** — Saves lossless PNG screenshots and `.mp4` recordings.
- 🔐 **Security & Touch ID Lock** — `AES-GCM` encrypted device config (`0600`) backed by macOS Keychain, strict Tailscale/LAN-only IP validation (never exposes port `5555` publicly), `ro.serialno` identity verification, and optional **Touch ID / Passcode Lock** before opening the screen.

---

## 🚧 Upcoming Features

The following are **planned ideas, not implemented or promised for a specific release**. The roadmap is grouped by capability and will be refined as platform permissions, device compatibility, and implementation feasibility are validated.

### 🪟 Android Workspace & App Windows
- **Android App Bubbles / Floating Windows** — Launch Android apps in independently managed, movable, resizable, and pinnable windows on the Mac desktop.
- **Multi-App Android Workspace** — Save and restore layouts containing multiple Android app windows, virtual displays, and task-specific presets.
- **Universal URL Handoff** — Send the current Mac URL to Android and Android URLs to Mac, with a configurable global shortcut (proposed default: `⌘⇧L`).
- **Activity Handoff** — Continue supported reading, video, document, and map activities on the other device using app links and available context.

### ⚙️ Automation & Smart Control
- **ADB Macro Recorder & Hotkey Replay** — Record supported taps, swipes, key events, text input, and app launches; replay them with configurable Mac hotkeys.
- **TailDroid Flow** — A visual automation builder for triggers, conditions, actions, variables, delays, bounded loops, and error handling.
- **Semantic UI Automation** — Prefer Android UI hierarchy and accessibility selectors over fragile screen coordinates; use visual/OCR matching only as a fallback.
- **Context-Aware Automations** — Optional rules based on device state, network, battery, time, or selected events.
- **Natural-Language Workflow Drafting** — Turn a plain-language request into a reviewable workflow that must be inspected and approved before activation.

### 🔄 Cross-Device Continuity
- **Universal Clipboard 2.0** — Rich clipboard sync for text, links, images, and supported files, with history and sensitive-content exclusions.
- **Universal AirDrop** — Private local-network transfers with drag-and-drop, folders, progress, resumable transfers, and QR-based pairing.
- **Interactive Notification Centre** — Search, filter, open, reply to, and dismiss supported Android notifications from macOS.
- **Cross-Device Search** — Search permitted files, screenshots, clipboard entries, links, and selected notification content.
- **Continuity Timeline** — An opt-in, locally stored and deletable history of selected cross-device activity.

### 🎥 Phone as Mac Hardware
- **Native macOS Virtual Webcam** — Expose the Android camera as a system-wide macOS camera source through a properly packaged and approved Camera Extension; distinct from the existing `scrcpy` camera preview.
- **Multi-Camera Studio** — Switch between supported front/rear cameras and manage camera sources and quality controls.
- **Wireless Microphone Bridge** — Route phone microphone audio to Mac with monitoring, gain controls, and optional noise processing.
- **Sensor Bridge** — Make permissioned phone sensor data available to Mac workflows and dashboards.
- **Universal Input Device** — Use the phone as a trackpad, keyboard, presentation remote, media controller, drawing surface, or game controller.
- **Voice & Document Capture** — Capture voice notes and scan documents, with optional transcription, OCR, and searchable exports.

### 🧰 Device Management, Network & Intelligence
- **Remote Hotspot Controls** — Request hotspot/Wi-Fi tethering changes when the Android version and device permissions allow it, with a clear guided fallback when restricted.
- **Device Health Dashboard** — Graph battery, charging, temperature, storage, memory, connection quality, and other metrics exposed by the device.
- **Remote File Explorer & App Manager** — Browse user-accessible files and manage supported app actions without bypassing Android's storage or security boundaries.
- **Device Presence & Recovery** — Opt-in last-seen status, ring-phone action, disconnect alerts, and user-controlled recovery information.
- **Live Screen Intelligence** — Optional text detection, OCR search, translation, and extraction from explicitly selected screen captures.
- **Smart Network Transport** — Measure USB, local Wi-Fi, and Tailscale path quality, then choose or migrate to the best available route.
- **Diagnostics & Performance Lab** — Measure actual stream latency, FPS, dropped frames, ADB command time, transfer throughput, camera latency, reconnect reliability, and battery impact.
- **Plugin & Integration API** — Permission-scoped extensions for tools such as Home Assistant, Obsidian, browser integrations, and local assistants.

See the [detailed roadmap](docs/ROADMAP.md) for the broader plan and implementation guardrails.

---

## 🗺️ Architecture & Audio Pipeline

```mermaid
flowchart LR
    Mac["💻 macOS Menu Bar (TailDroid)\n+ LaunchAgent (TailDroidAgent)"]
    TS["🌐 Tailscale / Local Wi-Fi / USB\n(CGNAT 100.64.0.0/10 & RFC1918 Only)"]
    ADB["🔌 ADB Server\n(Identity + Boot ID + KeyEvents)"]
    SC["🖥️ scrcpy 5.1 (Metal / HEVC)\nVideo + Voice-Call-Downlink Audio"]
    MIC["🎙️ MacMicStreamer (48kHz PCM)\nadb reverse tcp:28765 -> AudioPolicy DEX"]
    Phone["📱 Android 13–15 Device\n(Unrooted)"]

    Mac --> TS --> ADB --> Phone
    Mac <--> SC <--> Phone
    Mac --> MIC --> Phone
```

---

## ⌨️ Global Shortcuts

| Shortcut | Action |
| :--- | :--- |
| **`⌘ ⇧ P`** | Toggle **Open / Close Phone Screen** (`scrcpy`) |
| **`⌘ ⇧ C`** | Open **Phone Dialer & Active Call Screen** (headless, no screen share) |
| **`⌘ ⇧ L`** | **Universal Link Handoff** (send active Safari/Chrome tab to Android) |
| **`⌘ ⇧ M`** | Open **ADB Macros** in Continuity Hub |

---

## 📦 Quick Install

### Option 1: Download the Signed `.dmg`
Grab **`TailDroid-1.1.0.dmg`** from [GitHub Releases](https://github.com/Bvesroy/TailDroid/releases/tag/v1.1.0), drag **TailDroid.app** to `/Applications`, and install CLI dependencies:

```bash
brew install android-platform-tools scrcpy tailscale
```

### Option 2: Build & Install from Source

```bash
git clone https://github.com/Bvesroy/TailDroid.git
cd TailDroid
./scripts/install.sh
```

To build only the `.app` bundle or `.dmg` installer:

```bash
./scripts/build_app.sh      # Outputs build/TailDroid.app
./scripts/package_dmg.sh    # Outputs build/TailDroid-1.0.0.dmg
```

---

## 🧪 Automated Tests

48 Swift Testing unit & integration tests across 10 suites verify security boundaries, AES-GCM tamper detection, 9-step USB onboarding, transport upgrades, reboot detection, backoff limits, `scrcpy` fallback, call/contacts/call-log parsing, virtual display/UHID/gamepad flags, and ADB call/mic commands:

```bash
swift test --filter TailDroidCoreTests
```

---

## 📚 Documentation

| Guide | Description |
| :--- | :--- |
| [User Guide](docs/USER_GUIDE.md) | 9-step Setup Wizard walkthrough, Menu Bar tabs & troubleshooting |
| [Continuity Hub Setup](docs/CONTINUITY_SETUP.md) | App Bubbles, Macros (`⌘⇧M`), Handoff (`⌘⇧L`), Hotspot, `TailDroid Camera` & licenses |
| [Architecture](docs/ARCHITECTURE.md) | System topology, transport priority, `LaunchAgent` & process deduplication |
| [Security](docs/SECURITY.md) | Tailscale/LAN IP enforcement, `CryptoKit` Keychain storage & identity checks |
| [Reboot Limitations](docs/REBOOT_LIMITATIONS.md) | Why unrooted wireless ADB resets on Android reboot & how TailDroid recovers |
| [Roadmap](docs/ROADMAP.md) | Completed foundations and planned feature roadmap |
| [Release Checklist](docs/RELEASE_CHECKLIST.md) | Pre-release test, `.icns`, `.app`, and `.dmg` verification steps |

---

## 🙏 Credits & Acknowledgments

TailDroid is built by **[Bhavesh (`Bvesroy`)](https://github.com/Bvesroy)** and stands on the shoulders of these open-source projects and tools:

- **[`Genymobile/scrcpy`](https://github.com/Genymobile/scrcpy)** — Low-latency Android screen mirroring, audio forwarding (`--audio-source`), camera/audio-only modes, and the original `AudioPolicy` shell loopback discussion ([`scrcpy#3880`](https://github.com/Genymobile/scrcpy/issues/3880) by `yume-chan`).
- **[Tailscale](https://tailscale.com)** — Zero-config private WireGuard mesh networking and peer discovery (`tailscale status` / `tailscale ping`).
- **[Android Platform Tools (`adb`)](https://developer.android.com/tools/adb) & [Google R8/D8](https://r8.googlesource.com/r8)** — Device discovery, wireless debugging, `adb reverse` tunneling, and DEX compilation for `taildroid-mic.dex`.
- **[`IndiTheo/VirtuMic`](https://github.com/IndiTheo/VirtuMic) & [`Otunchi523/VirtualSoundCard`](https://github.com/Otunchi523/VirtualSoundCard)** — Open-source references for rootless Android 13+ `AudioPolicy` / `RULE_MATCH_ATTRIBUTE_CAPTURE_PRESET` virtual microphone injection.
- **Apple macOS Frameworks** — `SwiftUI`, `CryptoKit`, `Security` (Keychain), `CoreAudio`, `AVFoundation`, `Network` (`NWPathMonitor`), `LocalAuthentication`, `UserNotifications`, and `Carbon`.
