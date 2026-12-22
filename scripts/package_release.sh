#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="FolioPDF"
VERSION="1.1.1"
ARCH="$(uname -m)"
INSTALL_BUNDLE="${HOME}/Applications/${APP_NAME}.app"
DIST_DIR="${PROJECT_DIR}/dist"
ARCHIVE_NAME="${APP_NAME}-v${VERSION}-macos-${ARCH}.zip"
ARCHIVE_PATH="${DIST_DIR}/${ARCHIVE_NAME}"

bash "${PROJECT_DIR}/scripts/build_app.sh"

# Mandatory privacy gate before packaging release artifact
BIN_FILE="${INSTALL_BUNDLE}/Contents/MacOS/${APP_NAME}"
PLIST_FILE="${INSTALL_BUNDLE}/Contents/Info.plist"
if LC_ALL=C grep -aqiE "/Users/|@gmail|BEGIN .* PRIVATE KEY|gh[pous]_|AIza[0-9A-Za-z_-]{20,}|AKIA[0-9A-Z]{16}|xox[baprs]-" "${BIN_FILE}"; then
    echo "ERROR: Personal path or secret pattern detected in release binary!" >&2
    exit 1
fi
if LC_ALL=C grep -aqiE "/Users/|@" "${PLIST_FILE}"; then
    echo "ERROR: Personal path or email pattern detected in Info.plist!" >&2
    exit 1
fi

mkdir -p "${DIST_DIR}"
rm -f "${ARCHIVE_PATH}"

ditto -c -k --sequesterRsrc --keepParent "${INSTALL_BUNDLE}" "${ARCHIVE_PATH}"

echo "Privacy gate passed: zero personal paths or secrets in binary/Info.plist."
echo "Release archive ready: ${ARCHIVE_PATH}"
shasum -a 256 "${ARCHIVE_PATH}"
