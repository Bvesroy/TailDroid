# TailDroid CoreMediaIO Camera Extension

This directory contains the native macOS CoreMediaIO (`CMIOExtension`) virtual camera extension (`com.taildroid.app.camera-extension`) that exposes **"TailDroid Camera"** (`1920x1080` and `1280x720` @ 30fps, `NV12` / `BGRA`) to FaceTime, Photo Booth, QuickTime, Zoom, Chrome, and any other macOS video app.

## Why an Xcode Build Is Required

Swift Package Manager (`Package.swift`) cannot build, sign, or embed `.systemextension` bundles inside `Contents/Library/SystemExtensions/`. Use [XcodeGen](https://github.com/yonaskolb/XcodeGen) with `project.yml` to generate `TailDroid.xcodeproj` for building, signing, and notarizing.

## Prerequisites

1. **Apple Developer Program** account with:
   - A **Developer ID Application** certificate installed in Keychain.
   - **System Extension** (`com.apple.developer.system-extension.install`) and **App Groups** (`group.com.taildroid.app`) capabilities enabled for `com.taildroid.app` and `com.taildroid.app.camera-extension`.
   - Provisioning profiles for both targets (or Xcode Automatic Signing with a Team ID).
2. **Xcode 16+** and **XcodeGen**:
   ```bash
   brew install xcodegen
   ```

## Generating & Building in Xcode

```bash
cd TailDroidCameraExtension
xcodegen generate
open TailDroid.xcodeproj
```

To build from the command line:

```bash
xcodebuild \
  -project TailDroid.xcodeproj \
  -scheme TailDroidApp \
  -configuration Release \
  -archivePath build/TailDroid.xcarchive \
  archive
```

Export the signed `.app` (with Hardened Runtime and Developer ID signing) using Xcode Organizer or `xcodebuild -exportArchive`.

## Notarization & Stapling

1. Zip or package `TailDroid.app`:
   ```bash
   ditto -c -k --keepParent TailDroid.app TailDroid.zip
   ```
2. Submit to Apple Notary Service:
   ```bash
   xcrun notarytool submit TailDroid.zip \
     --keychain-profile "AC_PASSWORD" \
     --wait
   ```
3. Staple the notarization ticket:
   ```bash
   xcrun stapler staple TailDroid.app
   ```

## Installation in `/Applications`

macOS requires apps that install System Extensions via `OSSystemExtensionManager` to reside in `/Applications`:

1. Copy `TailDroid.app` to `/Applications/TailDroid.app`.
2. Launch `/Applications/TailDroid.app`.
3. Trigger Camera Extension installation from TailDroid's Camera / Continuity settings.
4. Open **System Settings → General → Login Items & Extensions → Camera Extensions** (or **Privacy & Security**) and approve **TailDroid Camera**.
5. Verify the virtual camera appears in QuickTime Player, Photo Booth, or `system_profiler SPCameraDataType`.

## Frame Delivery Protocol (`group.com.taildroid.app`)

`CameraProvider.swift` listens for decoded frames from the host app on:
- App Group Unix datagram socket: `<group.com.taildroid.app>/taildroid-camera.sock`
- Loopback UDP fallback: `127.0.0.1:28766`

Each packet starts with a 24-byte big-endian header (`"TDCM"` magic, `width`, `height`, `pixelFormat`, `timestampUs`) followed by tightly packed BGRA or NV12 pixel data. When no frames are arriving, the extension repeats the last frame briefly on underrun and falls back to 30fps SMPTE color bars.
