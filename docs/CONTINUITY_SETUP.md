# TailDroid Continuity Hub Setup & Reference

The **Continuity Hub** extends TailDroid with five macOS ↔ Android continuity workflows: **App Bubbles**, **ADB Macros (`⌘⇧M`)**, **Universal Link Handoff (`⌘⇧L`)**, **Remote Hotspot**, and **TailDroid Camera** (Virtual Webcam).

---

## 1. App Bubbles (`scrcpy` Virtual Displays)

`AppBubbleManager` launches individual Android apps in independent floating macOS windows backed by `scrcpy` virtual displays:

```text
scrcpy --serial <target> \
  --new-display=<width>x<height>/<dpi> \
  --start-app=<packageName> \
  --window-title=<displayName> \
  --max-fps=<fps> \
  [--always-on-top] [--window-borderless] \
  [--window-x=X --window-y=Y --window-width=W --window-height=H] \
  [--no-audio]
```

### Presets & Persistence
- **`BubbleWindowPreset`**:
  - `compact`: `1080x1920` @ `420` dpi (window `420x760`)
  - `wide`: `1440x1920` @ `400` dpi (window `560x760`)
  - `mini`: `720x1280` @ `320` dpi (window `320x560`)
- Per-device bubble preferences are persisted in `~/Library/Application Support/TailDroid/app_bubbles.json`.
- Active sessions are deduplicated per `(deviceID, packageName)` when `.running`.

### Unsupported-App Fallback
Some Android apps (or OEM ROMs) restrict launching on virtual displays. If `scrcpy` exits immediately or reports a virtual-display failure, `AppBubbleManager` marks the session `.unsupported` / `.failed` and surfaces:
> *"App may not support virtual display; try main screen mirror."*

---

## 2. ADB Macros (`⌘⇧M`)

`MacroRepository`, `MacroRecorder`, and `MacroRunner` let you record, edit, import/export, and replay multi-step ADB sequences (`launchApp`, `tap`, `swipe`, `longPress`, `inputText`, `keyEvent`, `wait`, `screenshot`, `waitForFocus`).

### Normalized Coordinates
- Touch coordinates are stored as `[0.0, 1.0]` `NormalizedPoint` values rather than hardcoded pixels, with automatic scaling and 90° clockwise rotation handling for landscape windows (`convertWindowPointToNormalized(point:windowFrame:isLandscape:)`).
- At playback time, `MacroRunner` maps normalized points to the target device's current `displayWidth × displayHeight` pixels.
- Macros are stored in `~/Library/Application Support/TailDroid/macros.json`.

### Accessibility Permissions (`CGEventTap`) vs. Manual Editor
- **With macOS Accessibility Permission (`AXIsProcessTrusted() == true`)**: `MacroRecorder` arms a scoped, listen-only `CGEventTap` (`kCGHeadInsertEventTap`) restricted to the target window frame to capture clicks, long-presses (`>= 500 ms`), and drags (`distance > 12 pt`) as `tap`, `longPress`, and `swipe` steps.
- **Without Accessibility Permission**: TailDroid does **not** require Accessibility to use macros. `accessibilityGranted` reports `false`, and you can build or edit macros directly via `recordManualStep(_:)` in the Continuity Hub Macro Editor.

### Safety Safeguards
- **Sensitive Input Blocking**: `MacroRunner.containsSensitivePattern(_:)` rejects `inputText` steps matching OTP, 2FA/MFA, password, passcode, PIN, CVV/CVC, credit/debit card, Apple/Google Pay, or payment/login auto-approval patterns.
- **Input Sanitization**: `ADBClient.inputText(target:text:)` strips NUL bytes and ASCII control characters, encodes spaces as `%s`, and shell-quotes the payload so arbitrary shell commands cannot be injected.
- **Cancellation**: `MacroRunner.stop()` cancels playback immediately and transitions `playbackState` to `.cancelled`.

---

## 3. Universal Link Handoff (`⌘⇧L`)

`HandoffService` enables bidirectional `http`/`https` URL handoff between macOS and Android.

### Mac → Android (`⌘⇧L`)
1. Press **`⌘⇧L`** (or click **Send Active Tab** in the Continuity Hub).
2. `HandoffService.extractActiveBrowserTab()` queries the frontmost browser (**Safari** or **Google Chrome**) via `NSAppleScript` for its active tab URL and title.
3. **macOS Automation Permission**: The first time you trigger `⌘⇧L` while Safari or Chrome is frontmost, macOS prompts for **Automation** permission (`System Settings → Privacy & Security → Automation → TailDroid → Safari / Google Chrome`). If denied, `extractActiveBrowserTab()` returns `nil` cleanly without crashing, and you can still paste/send any `http`/`https` URL manually.
4. TailDroid validates the URL (`http`/`https` with non-empty host) and opens it on the phone via `adb shell am start -a android.intent.action.VIEW -d <url>`.

### Android → Mac (`android-companion` + HMAC over Tailscale)
1. Install **`android-companion/`** on your Android device and configure your **Mac Tailscale IP** and **Shared Secret** in `MainActivity` (`CompanionConfig`).
2. Share any link from an Android app to **TailDroid** (`ShareHandoffActivity`, which handles `Intent.ACTION_SEND` for `text/plain`).
3. `HandoffClient` extracts a valid `http`/`https` URL, builds a JSON payload, computes an **HMAC-SHA256** signature over `"<timestamp>.<body>"` (or `X-TailDroid-Signature`), and POSTs it over TCP port **`28766`** (`HANDOFF_TCP_PORT`) to your Mac over Tailscale.
4. `HandoffService.startAuthenticatedListener(port: 28766)` accepts connections **only** from Tailscale (`100.64.0.0/10`, `fd7a:115c:a1e0::/48`), private RFC1918 LAN, or loopback addresses, verifies the HMAC-SHA256 signature in constant time, and enforces a **5-minute (`300s`) replay window**.

---

## 4. Remote Hotspot Capability Probe & Fallback

`HotspotController` and `ADBClient` (`probeHotspotState` / `setHotspotEnabled` / `openTetheringSettings`) inspect and manage Android Wi-Fi hotspot state:

1. **Capability Probe**: Runs `adb shell cmd wifi status`, `adb shell dumpsys wifi`, and `adb shell settings get global tether_dun_required` to determine whether SoftAP is `.enabled`, `.disabled`, `.unsupported`, or `.permissionRequired`.
2. **Programmatic Toggle**: When supported, TailDroid attempts `adb shell cmd wifi start-softap` / `stop-softap` and re-probes to verify the resulting state.
3. **Honest OEM / Android Fallback**: Most unrooted Android builds and OEMs restrict programmatic `start-softap` over ADB. When `.unsupported` or `.permissionRequired` is detected, TailDroid automatically launches Android's tethering screen (`adb shell am start -a android.settings.TETHER_SETTINGS`) and reports that manual activation on the phone is required.

---

## 5. Virtual Webcam (`TailDroid Camera`)

TailDroid's Virtual Webcam turns your Android phone's camera into a native macOS video device (**`TailDroid Camera`**) available in FaceTime, Photo Booth, QuickTime, Zoom, and browsers.

### Architecture
- **Android Companion (`android-companion/CameraStreamService.kt`)**: Captures frames using **AndroidX CameraX** (`ProcessCameraProvider` + `ImageAnalysis`, `720p30` or `1080p30`, front or rear lens), encodes H.264 via hardware `MediaCodec`, prepends a 17-byte big-endian `CameraFramePacketHeader` (`sequenceNumber`, `timestampUs`, `isKeyframe`, `payloadLength`), and streams UDP packets to `<Mac Tailscale IP>:28767` (`CAMERA_UDP_PORT`). Also monitors battery temperature and warns at `>= 48.0 °C`.
- **macOS Receiver (`CameraStreamManager`)**: Listens on UDP port **`28767`**, maintains a `BoundedFrameQueue(capacity: 2)` that evicts stale frames so latency never accumulates, and tracks live FPS, latency, and dropped-frame telemetry.
- **macOS CoreMediaIO Extension (`TailDroidCameraExtension/`)**: Native `CMIOExtension` (`com.taildroid.app.camera-extension`) exposing `1920x1080` and `1280x720` @ `30fps` (`NV12` / `BGRA`). Receives decoded frames from the host app via the App Group Unix datagram socket (`<group.com.taildroid.app>/taildroid-camera.sock`) or loopback UDP (`127.0.0.1:28766`), falling back to SMPTE color bars when idle.

### Xcode Signing, `/Applications` Install & System Settings Approval
Swift Package Manager (`Package.swift`) cannot sign or embed `.systemextension` bundles. To activate `TailDroid Camera`:

1. **Generate & Sign in Xcode**:
   ```bash
   brew install xcodegen
   cd TailDroidCameraExtension
   xcodegen generate
   open TailDroid.xcodeproj
   ```
   Configure your **Apple Developer Program** Team ID with **Developer ID Application** signing, **System Extension** (`com.apple.developer.system-extension.install`), and **App Groups** (`group.com.taildroid.app`) entitlements for both `com.taildroid.app` and `com.taildroid.app.camera-extension`, then archive, export, notarize, and staple `TailDroid.app` (see [TailDroidCameraExtension/README.md](../TailDroidCameraExtension/README.md) for full `xcodebuild` / `notarytool` commands).
2. **Install in `/Applications`**: macOS requires apps calling `OSSystemExtensionManager` to reside in `/Applications/TailDroid.app`.
3. **Activate & Approve**: Trigger Camera Extension activation in TailDroid's Continuity Hub, then open **System Settings → General → Login Items & Extensions → Camera Extensions** (or **Privacy & Security**) and approve **TailDroid Camera**.
4. **Verify**: Check QuickTime Player, Photo Booth, or `system_profiler SPCameraDataType`.

---

## 6. Third-Party Notices & Licenses

TailDroid integrates or depends on the following open-source software:

| Project | Role in TailDroid | License |
| :--- | :--- | :--- |
| **[`Genymobile/scrcpy`](https://github.com/Genymobile/scrcpy)** | Screen mirroring, audio forwarding, and `--new-display` / `--start-app` virtual display App Bubbles | **Apache-2.0** |
| **[`AndroidX CameraX`](https://developer.android.com/training/camerax)** | Camera capture & `ImageAnalysis` pipeline in `android-companion` | **Apache-2.0** |
| **[`Swift`](https://swift.org)** | Core macOS application, `TailDroidCore`, `TailDroidAgent`, and `TailDroidCameraExtension` | **Apache-2.0** |
