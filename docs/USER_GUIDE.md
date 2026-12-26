# TailDroid User Guide

## Initial Setup Wizard (9 Steps)

Click the **TailDroid** menu bar icon and choose **Add Device** (or **Setup Wizard**) to launch `SetupWizardCoordinator`. Follow the 9 steps in order:

1. **Detect USB (`detectUSB`)**
   - Connect your Android phone to your Mac with a USB data cable and enable **USB Debugging** in Android **Settings -> Developer Options**.
   - TailDroid polls `adb devices -l` until a USB device (`!isWireless`) is detected.
2. **Verify Authorization (`verifyAuthorization`)**
   - Check your phone's screen for the **"Allow USB debugging?"** prompt and tap **Allow** (check *Always allow from this computer*).
   - TailDroid waits until `ADBAuthState` becomes `.authorized`.
3. **Verify Tailscale (`verifyTailscale`)**
   - Ensure Tailscale is running on both your Mac and your Android phone on the same tailnet.
   - TailDroid checks `tailscale status --json` (`isRunning == true`) and lists your Android Tailscale peers. Select your device from the list.
4. **Wireless Pairing (`wirelessPairing`)**
   - Choose one of two wireless setup methods:
     - **USB TCP/IP Mode (Recommended)**: TailDroid runs `adb -s <serial> tcpip 5555` over the active USB connection.
     - **Android 11+ Wireless Pairing**: Enter the IP, pairing port, and 6-digit pairing code from **Developer Options -> Wireless debugging -> Pair device with pairing code** (`adb pair <ip>:<port> <code>`).
5. **Configure Wireless ADB (`configureWirelessADB`)**
   - TailDroid validates the target Tailscale IP (`100.64.0.0/10` or `fd7a:115c:a1e0::/48`), runs `adb connect <tailscaleIP>:<port>`, and verifies device identity (`ro.serialno` / `ro.product.model`).
6. **Save Configuration (`saveConfiguration`)**
   - Saves the `PairedDevice` profile (serials, Tailscale hostname/IP, local Wi-Fi IP if available, port, and `DisplayPreferences`) into `EncryptedConfigStore` (`devices.enc`).
7. **Verify `scrcpy` (`verifyScrcpy`)**
   - Launches `scrcpy` against the new wireless target to confirm video/input streaming works cleanly.
8. **Verify Wireless Without USB (`verifyWirelessWithoutUSB`)**
   - Prompts you to **unplug the USB cable**.
   - Confirms the USB transport disappears while the wireless Tailscale ADB target continues responding to `adb get-state`.
9. **Complete (`complete`)**
   - Marks the device as paired (`isPaired = true`) and hands it off to `ConnectionManager` for ongoing monitoring and menu-bar control.

---

## Menu Bar Controls

Click the **TailDroid** icon in the macOS menu bar to manage all paired devices:

### Connection & Multi-Device Management
- **Multi-Device List**: View all paired Android devices simultaneously with their live `DeviceConnectionState` (`USB`, `Local Wi-Fi`, `Tailscale`, `Reconnecting`, `Reboot Detected`, or `Disconnected`).
- **Connect / Disconnect**: Manually connect or disconnect a specific device.
- **Auto-Connect Toggle**: Enable or disable background connection maintenance (`autoConnect`) per device.
- **Open Screen**: Launch `scrcpy` for the active device (deduplicated — clicking again will not spawn a second window).
- **Revoke Pairing**: Disconnect active wireless sessions and remove the device from encrypted storage.

### Display & Input Preferences (`DisplayPreferences`)
Configurable per device and applied automatically when `scrcpy` launches:

- **Resolution (`maxSize`)**: Cap max video dimension (e.g., `1920`, `1280`, or `nil` for native resolution).
- **Frame Rate (`maxFPS`)**: Target FPS cap (e.g., `30`, `60`, `90`).
- **Bitrate (`videoBitRateMbps`)**: Video bitrate in Mbps (e.g., `4`, `8`, `16`).
- **Stay Awake (`stayAwake`)**: Keep the Android screen awake while connected.
- **Turn Screen Off (`turnScreenOff`)**: Keep the physical phone screen off while mirroring in `scrcpy`.
- **Show Touches (`showTouches`)**: Display touch indicators on the Android screen.
- **Audio (`audioEnabled`)**: Stream device audio to your Mac (passes `--no-audio` when disabled).
- **Keyboard & Mouse Input (`keyboardInput`, `mouseInput`)**: Control whether Mac input events are forwarded.

### Continuity Hub
Open the **Continuity** tab (or use global shortcuts) to access:
- **App Bubbles**: Launch individual Android apps in floating `scrcpy` virtual displays (`compact`, `wide`, `mini`) with automatic fallback guidance for unsupported apps.
- **Macros (`⌘⇧M`)**: Record normalized-coordinate ADB workflows via `CGEventTap` (with Accessibility) or the manual step editor, with built-in OTP/password/payment blocking.
- **Universal Link Handoff (`⌘⇧L`)**: Send the active Safari or Chrome tab to Android over ADB, or receive links from `android-companion/` via Android's Share sheet.
- **Hotspot**: Probe Android SoftAP state and open Android Tethering settings when OEM/unrooted policies block programmatic toggling.
- **TailDroid Camera**: Stream CameraX/MediaCodec H.264 video from `android-companion/` over UDP (`28767`) into the `TailDroidCameraExtension` CoreMediaIO virtual webcam.

See [Continuity Hub Setup & Reference](CONTINUITY_SETUP.md) for permissions, Xcode signing, and protocol details.

### Device Utilities
- **Clipboard Sync (`clipboardSync`)**: Sync clipboard automatically during `scrcpy` sessions, or manually push/pull clipboard text (`syncClipboardToDevice` / `pullClipboardFromDevice`).
- **File Transfer**:
  - **Push File**: Send a file from macOS to `/sdcard/Download/` (or a chosen remote path) via `adb push`.
  - **Pull File**: Download a file from your Android device to your Mac via `adb pull`.
- **Screenshot**: Capture a PNG screenshot directly from the device (`adb exec-out screencap -p`).
- **Screen Recording**: Start a `scrcpy --record <path>` session to save an MP4/MKV recording locally.

---

## Troubleshooting

### `Required tool 'adb' / 'scrcpy' / 'tailscale' was not found`
TailDroid searches `/opt/homebrew/bin/`, `/usr/local/bin/`, and `/usr/bin/`. Install missing tools via Homebrew:
```bash
brew install android-platform-tools scrcpy tailscale
```

### `ADB device is unauthorized`
Unlock your Android phone and accept the **"Allow USB debugging?"** dialog. If no prompt appears, toggle **USB Debugging** off and back on in **Developer Options**, or run `adb kill-server && adb start-server`.

### `Tailscale is not running` or `Tailscale peer is offline`
- Open the Tailscale app on your Mac and verify you are connected.
- Open the Tailscale app on your Android phone and ensure it is signed into the **same tailnet** and not battery-optimized/killed by Android.

### `Device rebooted — wireless debugging recovery required`
Android resets wireless ADB on reboot. See [Reboot Limitations & Recovery](REBOOT_LIMITATIONS.md) for the quick USB or Android 11+ Wireless Debugging recovery steps.

### `LaunchAgent` Logs
If background auto-connect behaves unexpectedly, inspect the `TailDroidAgent` log:
```bash
tail -f ~/Library/Logs/TailDroid/agent.log
```
