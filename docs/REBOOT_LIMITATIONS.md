# Android Reboot Limitations & Recovery

## Why Wireless ADB Does Not Survive an Android Reboot

On standard, unrooted Android devices, **wireless ADB does not persist across a device reboot**. This is a deliberate Android OS security boundary, not a TailDroid bug:

- **`adb tcpip 5555`**: Instructs `adbd` (the Android Debug Bridge daemon) to listen on TCP port `5555` for the current boot session only. When Android reboots, `adbd` restarts in USB-only mode (`persist.adb.tcp.port` is not persisted across reboots on stock builds).
- **Android 11+ Wireless Debugging**: Even when paired via Android's built-in *Wireless Debugging* (`adb pair`), Android disables the Wireless Debugging toggle and randomizes the listening port after a reboot (or when switching untrusted networks on some OEMs).

> **Note:** The only way wireless ADB starts automatically on boot is on a **rooted** Android device with a boot script or property override (e.g., `setprop service.adb.tcp.port 5555` + restarting `adbd`), which is outside TailDroid's scope and not required for normal use.

---

## How TailDroid Detects a Reboot

TailDroid tracks each device's kernel boot session and port responsiveness so it can distinguish a temporary network drop from an Android reboot:

1. **Kernel Boot ID (`lastBootID`)**:
   - During a healthy connection, `ADBClient.getBootID(target:)` reads `/proc/sys/kernel/random/boot_id` on the Android device and stores it in `PairedDevice.lastBootID`.
   - On reconnect, if ADB connects and returns a different `boot_id`, TailDroid knows the device rebooted.
2. **Port State / Connection Refused After Previously Working Session**:
   - If a previously paired wireless device stops responding on its ADB port (e.g., connection refused on port `5555`) while its Tailscale peer is online and reachable via `tailscale ping`, TailDroid infers that `adbd` is no longer listening on TCP due to a reboot or disabled Wireless Debugging.
3. **State Transition**:
   - `ConnectionManager` transitions the device to `DeviceConnectionState.rebootDetected(recoveryRequired: true)` (or `.debuggingDisabled(instructions:)`), pauses aggressive reconnection attempts, and surfaces recovery instructions in the Menu Bar UI.

---

## Step-by-Step Recovery Flow

When TailDroid reports **"Device rebooted — wireless debugging recovery required"**, choose either recovery path below:

### Option A: Manual Re-enable on Android (No Cable Required for Android 11+)

1. On your Android device, open **Settings -> System -> Developer Options**.
2. Toggle **Wireless debugging** **ON**.
3. If your device uses Android 11+ randomized ports (rather than `5555`):
   - Tap **Wireless debugging** to view the current IP & port (or pair code if needed).
   - Update the port or re-pair in TailDroid's setup/device options.
4. In the TailDroid menu bar, click **Reconnect** on the device. TailDroid will verify device identity, update `lastBootID`, and resume mirroring.

### Option B: Optional USB Recovery (Recommended for `tcpip 5555`)

If your device relies on `adb tcpip 5555` (or Wireless Debugging is unavailable):

1. **Plug your Android device into your Mac via USB**.
2. TailDroid's `ConnectionPriorityResolver` immediately detects the authorized USB connection (`.usb` priority).
3. Run `adb tcpip 5555` (or re-run the wireless ADB step in TailDroid).
4. **Unplug the USB cable**. TailDroid automatically falls back to Local Wi-Fi or Tailscale and updates `lastBootID`.
