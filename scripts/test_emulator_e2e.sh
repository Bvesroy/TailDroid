#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APK_PATH="${PROJECT_ROOT}/android-companion/app/build/outputs/apk/debug/app-debug.apk"
PACKAGE_NAME="com.taildroid.companion"
MAIN_ACTIVITY="${PACKAGE_NAME}/.MainActivity"
KEEPALIVE_SERVICE="${PACKAGE_NAME}/.CompanionKeepAliveService"
KEEPALIVE_ACTION="${PACKAGE_NAME}.action.START_BRIDGE"

echo "==> Checking for running Android emulator..."
EMULATOR_SERIAL="$(adb devices | grep -E '^emulator-[0-9]+[[:space:]]+device$' | head -n 1 | awk '{print $1}' || true)"
if [[ -z "${EMULATOR_SERIAL}" ]]; then
    echo "error: No running Android emulator found (adb devices | grep emulator-)." >&2
    echo "Start an AVD first, e.g.: emulator -avd <avd_name> -no-snapshot-load" >&2
    exit 1
fi
echo "    Using emulator: ${EMULATOR_SERIAL}"

if [[ ! -f "${APK_PATH}" ]]; then
    echo "error: Companion debug APK not found at ${APK_PATH}" >&2
    echo "Build it first with: (cd \"${PROJECT_ROOT}/android-companion\" && ./gradlew assembleDebug)" >&2
    exit 1
fi

echo "==> Installing Companion APK with runtime permissions (-r -g)..."
adb -s "${EMULATOR_SERIAL}" install -r -g "${APK_PATH}"

echo "==> Granting WRITE_SECURE_SETTINGS, deviceidle whitelist, and appops..."
adb -s "${EMULATOR_SERIAL}" shell pm grant "${PACKAGE_NAME}" android.permission.WRITE_SECURE_SETTINGS
adb -s "${EMULATOR_SERIAL}" shell dumpsys deviceidle whitelist "+${PACKAGE_NAME}"
adb -s "${EMULATOR_SERIAL}" shell cmd appops set "${PACKAGE_NAME}" RUN_IN_BACKGROUND allow || true
adb -s "${EMULATOR_SERIAL}" shell cmd appops set "${PACKAGE_NAME}" RUN_ANY_IN_BACKGROUND allow || true

echo "==> Launching ${MAIN_ACTIVITY} with auto_start_bridge=true..."
adb -s "${EMULATOR_SERIAL}" shell am start -n "${MAIN_ACTIVITY}" --ez auto_start_bridge true
sleep 3

echo "==> Verifying device and UI rendering via phone-cli..."
npx --yes phone-cli devices
SNAPSHOT_OUTPUT="$(npx --yes phone-cli snapshot)"
echo "${SNAPSHOT_OUTPUT}"

if [[ -z "${SNAPSHOT_OUTPUT}" ]]; then
    echo "error: phone-cli snapshot returned empty output" >&2
    exit 1
fi

echo "==> Emulator E2E verification passed for ${PACKAGE_NAME} on ${EMULATOR_SERIAL}"
