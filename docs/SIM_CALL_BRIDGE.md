# Cellular SIM Call Mic Bridge (macOS -> Unrooted Android)

While TailDroid's rootless `AudioPolicy` helper (`taildroid-mic.dex`) injects your Mac microphone into **Voice Recorder** and **VoIP apps** (WhatsApp, Google Meet, Discord) over ADB, **cellular SIM calls** route uplink audio directly through the phone's hardware baseband DSP, bypassing `AudioFlinger`.

To use your Mac headphones and mic for **cellular SIM calls** on unrooted Android:

## Option A: Wireless Bluetooth HFP-HF Bridge (Recommended)
Because macOS `IOBluetooth` restricts HFP-HF peripheral SCO audio on Apple Silicon, pass a **$5–$10 USB Bluetooth dongle** to a lightweight Linux VM running **PipeWire 1.4+ + BlueZ**:

1. Run `./scripts/setup_bt_hfp_bridge.sh` on your Mac to prevent macOS from claiming external USB Bluetooth controllers:
   ```bash
   sudo nvram bluetoothHostControllerSwitchBehavior="never"
   ```
2. Attach the USB Bluetooth dongle to a Linux VM (UTM / Apple `Virtualization.framework`).
3. Run PipeWire 1.4+ with BlueZ (`hfp_hf` role) and pair your Android device once.
4. Every cellular SIM call will automatically route audio + mic through your Mac's headphones.

## Option B: Zero-Latency USB-C Audio Cable Bridge
1. Plug a **USB-C to 3.5mm headset DAC (with mic input)** into your Android device.
2. Connect the Mac's headphone output to the TRRS mic line via a CTIA splitter and inline attenuator/ground-loop isolator.
3. Android treats it as a native USB headset for all cellular SIM calls and recordings.
