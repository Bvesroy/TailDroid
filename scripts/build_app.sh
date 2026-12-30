#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${PROJECT_ROOT}/build"
APP_BUNDLE="${BUILD_DIR}/TailDroid.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

SWIFT_FLAGS=()
if [[ -n "${SWIFT_BUILD_FLAGS:-}" ]]; then
    read -r -a SWIFT_FLAGS <<< "${SWIFT_BUILD_FLAGS}"
fi

echo "==> Building TailDroid release binaries..."
cd "${PROJECT_ROOT}"
swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c release

BIN_DIR="$(swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c release --show-bin-path)"
APP_BIN="${BIN_DIR}/TailDroidApp"
AGENT_BIN="${BIN_DIR}/TailDroidAgent"

if [[ ! -f "${APP_BIN}" ]]; then
    echo "error: Missing release binary at ${APP_BIN}" >&2
    exit 1
fi

if [[ ! -f "${AGENT_BIN}" ]]; then
    echo "error: Missing release binary at ${AGENT_BIN}" >&2
    exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${APP_BIN}" "${MACOS_DIR}/TailDroid"
cp "${AGENT_BIN}" "${MACOS_DIR}/TailDroidAgent"
chmod +x "${MACOS_DIR}/TailDroid" "${MACOS_DIR}/TailDroidAgent"

cp "${PROJECT_ROOT}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"
cp "${PROJECT_ROOT}/Resources/com.taildroid.agent.plist" "${RESOURCES_DIR}/com.taildroid.agent.plist"
if [[ -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]]; then
    cp "${PROJECT_ROOT}/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
if [[ -f "${PROJECT_ROOT}/Resources/taildroid-mic.dex" ]]; then
    cp "${PROJECT_ROOT}/Resources/taildroid-mic.dex" "${RESOURCES_DIR}/taildroid-mic.dex"
fi
if [[ -f "${PROJECT_ROOT}/Resources/taildroid-companion.apk" ]]; then
    cp "${PROJECT_ROOT}/Resources/taildroid-companion.apk" "${RESOURCES_DIR}/taildroid-companion.apk"
fi

echo "==> Ad-hoc code signing ${APP_BUNDLE}..."
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "==> Build complete: ${APP_BUNDLE}"
