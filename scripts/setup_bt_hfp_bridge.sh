#!/usr/bin/env bash
set -euo pipefail

echo "==> Configuring macOS NVRAM so external USB Bluetooth dongles can be passed through to a Linux HFP-HF VM..."
echo "    Current setting:"
nvram bluetoothHostControllerSwitchBehavior 2>/dev/null || echo "    (not set)"

if [[ "${1:-}" == "--apply" ]]; then
    sudo nvram bluetoothHostControllerSwitchBehavior="never"
    echo "==> Applied! Reboot your Mac once, then plug in a USB Bluetooth dongle and attach it to a PipeWire 1.4+ / BlueZ VM."
else
    echo "Run with --apply to set: sudo nvram bluetoothHostControllerSwitchBehavior=\"never\""
fi
