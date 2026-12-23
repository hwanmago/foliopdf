#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PDFIUM_TAG="chromium/8218"
PLATFORM="${1:-}"

if [[ -z "${PLATFORM}" ]]; then
    case "$(uname -s)-$(uname -m)" in
        Darwin-arm64) PLATFORM="mac-arm64" ;;
        Darwin-x86_64) PLATFORM="mac-x64" ;;
        Linux-x86_64) PLATFORM="linux-x64" ;;
        MINGW*|MSYS*|CYGWIN*) PLATFORM="win-x64" ;;
        *)
            echo "ERROR: Unsupported host platform $(uname -s)-$(uname -m). Specify mac-arm64 or win-x64." >&2
            exit 1
            ;;
    esac
fi

CACHE_DIR="${PROJECT_DIR}/windows/.pdfium-cache/${PLATFORM}"
ARCHIVE_NAME="pdfium-${PLATFORM}.tgz"
URL="https://github.com/bblanchon/pdfium-binaries/releases/download/${PDFIUM_TAG}/${ARCHIVE_NAME}"

mkdir -p "${CACHE_DIR}"

case "${PLATFORM}" in
    win-x64) LIB_REL="bin/pdfium.dll" ;;
    mac-*) LIB_REL="lib/libpdfium.dylib" ;;
    linux-*) LIB_REL="lib/libpdfium.so" ;;
    *)
        echo "ERROR: Unknown PDFium platform '${PLATFORM}'" >&2
        exit 1
        ;;
esac

if [[ ! -f "${CACHE_DIR}/${LIB_REL}" ]]; then
    echo "Downloading PDFium ${PDFIUM_TAG} (${PLATFORM})..." >&2
    TMP_TGZ="${CACHE_DIR}/${ARCHIVE_NAME}"
    curl -fSL "${URL}" -o "${TMP_TGZ}"
    tar -xzf "${TMP_TGZ}" -C "${CACHE_DIR}"
    rm -f "${TMP_TGZ}"
fi

if [[ ! -f "${CACHE_DIR}/${LIB_REL}" ]]; then
    echo "ERROR: Expected PDFium library not found at ${CACHE_DIR}/${LIB_REL}" >&2
    exit 1
fi

echo "${CACHE_DIR}/${LIB_REL}"
