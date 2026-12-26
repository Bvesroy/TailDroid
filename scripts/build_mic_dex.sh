#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
SRC_DIR="${PROJECT_ROOT}/android-mic-helper/src"
OUT_DIR="${PROJECT_ROOT}/android-mic-helper/build"
DEX_OUT="${PROJECT_ROOT}/Resources/taildroid-mic.dex"
R8_JAR="${R8_JAR:-/tmp/r8.jar}"

if [[ ! -f "${R8_JAR}" ]]; then
    echo "==> Downloading R8/D8 compiler..."
    curl -fsSL -o "${R8_JAR}" "https://dl.google.com/dl/android/maven2/com/android/tools/r8/8.7.18/r8-8.7.18.jar"
fi

rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}/classes" "${OUT_DIR}/dex"

echo "==> Compiling MicInjector.java..."
javac --release 8 -d "${OUT_DIR}/classes" "${SRC_DIR}/com/taildroid/MicInjector.java"

echo "==> Building taildroid-mic.dex..."
java -cp "${R8_JAR}" com.android.tools.r8.D8 \
    --min-api 29 \
    --output "${OUT_DIR}/dex" \
    "${OUT_DIR}/classes/com/taildroid/MicInjector.class"

cp "${OUT_DIR}/dex/classes.dex" "${DEX_OUT}"
echo "==> Built ${DEX_OUT} ($(wc -c < "${DEX_OUT}" | tr -d ' ') bytes)"
