#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
BUILT_APP="${PROJECT_ROOT}/build/TailDroid.app"
LAUNCH_AGENTS_DIR="${HOME}/Library/LaunchAgents"
LOGS_DIR="${HOME}/Library/Logs/TailDroid"
PLIST_DEST="${LAUNCH_AGENTS_DIR}/com.taildroid.agent.plist"
PLIST_TEMPLATE="${PROJECT_ROOT}/Resources/com.taildroid.agent.plist"
AGENT_LABEL="com.taildroid.agent"

echo "==> Checking dependencies..."
MISSING_DEPS=()
for dep in adb scrcpy tailscale; do
    if command -v "${dep}" >/dev/null 2>&1; then
        echo "  [ok] ${dep}: $(command -v "${dep}")"
    else
        echo "  [missing] ${dep}"
        MISSING_DEPS+=("${dep}")
    fi
done

if [[ ${#MISSING_DEPS[@]} -gt 0 ]]; then
    echo ""
    echo "Warning: Missing dependencies: ${MISSING_DEPS[*]}"
    echo "Install them with Homebrew before connecting devices:"
    echo "  brew install android-platform-tools scrcpy tailscale"
    echo ""
fi

if [[ ! -d "${BUILT_APP}" ]]; then
    echo "==> App bundle not found at ${BUILT_APP}; running build_app.sh..."
    "${SCRIPT_DIR}/build_app.sh"
fi

if [[ -w "/Applications" ]]; then
    INSTALL_DIR="/Applications"
else
    INSTALL_DIR="${HOME}/Applications"
    mkdir -p "${INSTALL_DIR}"
fi

DEST_APP="${INSTALL_DIR}/TailDroid.app"
AGENT_BIN="${DEST_APP}/Contents/MacOS/TailDroidAgent"

echo "==> Installing TailDroid.app to ${DEST_APP}..."
rm -rf "${DEST_APP}"
cp -R "${BUILT_APP}" "${DEST_APP}"

echo "==> Installing LaunchAgent (${PLIST_DEST})..."
mkdir -p "${LAUNCH_AGENTS_DIR}" "${LOGS_DIR}"

sed \
    -e "s|__TAILDROID_AGENT_PATH__|${AGENT_BIN}|g" \
    -e "s|__HOME__|${HOME}|g" \
    "${PLIST_TEMPLATE}" > "${PLIST_DEST}"

UID_NUM="$(id -u)"
launchctl bootout "gui/${UID_NUM}/${AGENT_LABEL}" >/dev/null 2>&1 || true
launchctl bootout "gui/${UID_NUM}" "${PLIST_DEST}" >/dev/null 2>&1 || true

if ! launchctl bootstrap "gui/${UID_NUM}" "${PLIST_DEST}" 2>/dev/null; then
    launchctl unload -w "${PLIST_DEST}" >/dev/null 2>&1 || true
    launchctl load -w "${PLIST_DEST}"
fi

echo "==> TailDroid installed!"
echo "    App:         ${DEST_APP}"
echo "    LaunchAgent: ${PLIST_DEST}"
echo "    Logs:        ${LOGS_DIR}/agent.log"
