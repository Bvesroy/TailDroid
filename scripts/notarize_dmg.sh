#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_BUNDLE="${PROJECT_ROOT}/build/TailDroid.app"
DMG_PATH="${PROJECT_ROOT}/build/TailDroid-1.0.0.dmg"

if [[ -z "${DEVELOPER_ID_APP:-}" ]] || [[ -z "${NOTARY_PROFILE:-}" ]]; then
    cat <<EOF
Usage:
  DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)" \\
  NOTARY_PROFILE="your-notarytool-keychain-profile" \\
  ./scripts/notarize_dmg.sh

Create a notarytool profile once with:
  xcrun notarytool store-credentials "your-notarytool-keychain-profile" \\
    --apple-id "you@example.com" --team-id "TEAMID" --password "app-specific-password"
EOF
    exit 1
fi

"${SCRIPT_DIR}/build_app.sh"

echo "==> Signing ${APP_BUNDLE} with ${DEVELOPER_ID_APP}..."
codesign --force --deep --options runtime --timestamp --sign "${DEVELOPER_ID_APP}" "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

"${SCRIPT_DIR}/package_dmg.sh"

echo "==> Signing ${DMG_PATH} with ${DEVELOPER_ID_APP}..."
codesign --force --timestamp --sign "${DEVELOPER_ID_APP}" "${DMG_PATH}"

echo "==> Submitting ${DMG_PATH} for Apple notarization..."
xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_PROFILE}" --wait

echo "==> Stapling notarization ticket..."
xcrun stapler staple "${DMG_PATH}"
xcrun stapler validate "${DMG_PATH}"
echo "==> Notarized DMG ready: ${DMG_PATH}"
