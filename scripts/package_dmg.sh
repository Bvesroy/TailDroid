#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${PROJECT_ROOT}/build"
APP_BUNDLE="${BUILD_DIR}/TailDroid.app"
STAGING_DIR="${BUILD_DIR}/dmg-staging"
VERSION="${VERSION:-1.1.0}"
DMG_PATH="${BUILD_DIR}/TailDroid-${VERSION}.dmg"
SHA256_PATH="${DMG_PATH}.sha256"

if [[ ! -d "${APP_BUNDLE}" || "${FORCE_BUILD:-0}" == "1" ]]; then
    if [[ ! -f "${PROJECT_ROOT}/Resources/AppIcon.icns" ]] && command -v swift >/dev/null 2>&1; then
        echo "==> Generating AppIcon.icns..."
        swift "${SCRIPT_DIR}/generate_icon.swift" || echo "Warning: icon generation skipped"
    fi

    echo "==> Building TailDroid.app..."
    "${SCRIPT_DIR}/build_app.sh"
fi

echo "==> Preparing DMG staging directory..."
rm -rf "${STAGING_DIR}" "${DMG_PATH}" "${SHA256_PATH}"
mkdir -p "${STAGING_DIR}"
cp -R "${APP_BUNDLE}" "${STAGING_DIR}/TailDroid.app"
ln -s /Applications "${STAGING_DIR}/Applications"

echo "==> Creating ${DMG_PATH}..."
hdiutil create \
    -volname "TailDroid" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

rm -rf "${STAGING_DIR}"

echo "==> Ad-hoc signing ${DMG_PATH}..."
codesign --force --sign - "${DMG_PATH}"

(cd "${BUILD_DIR}" && shasum -a 256 "$(basename "${DMG_PATH}")") > "${SHA256_PATH}"

echo "==> DMG ready: ${DMG_PATH}"
echo "==> SHA-256: $(cat "${SHA256_PATH}")"
