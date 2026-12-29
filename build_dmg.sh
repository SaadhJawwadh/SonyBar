#!/usr/bin/env bash
# SonyBar — Automated Apple Silicon (arm64) Build & Installer Generator (.dmg / .pkg)
# Usage:
#   ./build_dmg.sh            -> Builds dist/SonyBar.app and installer (.dmg or .pkg)
#   ./build_dmg.sh --install  -> Also installs SonyBar.app into /Applications and launches it

set -euo pipefail

APP_NAME="SonyBar"
BUNDLE_ID="com.sonybar.macos.app"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLIST_PATH="${ROOT_DIR}/Resources/Info.plist"
if [[ ! -f "${PLIST_PATH}" ]]; then
  echo "ERROR: Info.plist not found at ${PLIST_PATH}." >&2
  exit 1
fi
if command -v /usr/libexec/PlistBuddy >/dev/null 2>&1; then
  VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${PLIST_PATH}")"
else
  VERSION="$(python3 -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb"))["CFBundleShortVersionString"])' "${PLIST_PATH}")"
fi
if [[ -z "${VERSION}" ]]; then
  echo "ERROR: Could not read CFBundleShortVersionString from ${PLIST_PATH}." >&2
  exit 1
fi
DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
DMG_STAGING="${DIST_DIR}/dmg_staging"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-arm64.zip"
DMG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-arm64.dmg"
PKG_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}-arm64.pkg"
CHECKSUMS_PATH="${DIST_DIR}/SHA256SUMS.txt"

export TMPDIR="/tmp"

INSTALL_AFTER=false
if [[ "${1:-}" == "--install" ]]; then
  INSTALL_AFTER=true
fi

echo "==> [1/6] Checking macOS & Apple Silicon toolchain..."
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "ERROR: This script must be run on macOS (Apple Silicon)." >&2
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "Xcode Command Line Tools not found. Launching installer..."
  xcode-select --install || true
  exit 1
fi

echo "    Detected macOS $(sw_vers -productVersion) on $(uname -m)"
echo "    Swift: $(swift --version | head -n 1)"

SWIFT_PM_FLAGS=(
  --disable-sandbox
  --scratch-path "/tmp/sonybar-build"
  --cache-path "/tmp/sonybar-cache"
  --config-path "/tmp/sonybar-config"
  --security-path "/tmp/sonybar-security"
)

echo "==> [2/6] Checking unit tests..."
cd "${ROOT_DIR}"
if [[ "$(xcode-select -p 2>/dev/null || true)" == *".app/"* ]]; then
  swift test "${SWIFT_PM_FLAGS[@]}"
else
  echo "    Skipping SwiftPM tests (Swift Testing requires full Xcode; Command Line Tools only is optional)."
fi

echo "==> [3/6] Compiling ${APP_NAME} ${VERSION} (Release, arm64)..."
swift build -c release --arch arm64 "${SWIFT_PM_FLAGS[@]}"
BIN_PATH="$(swift build -c release --arch arm64 "${SWIFT_PM_FLAGS[@]}" --show-bin-path)/${APP_NAME}"

echo "==> [4/6] Assembling ${APP_NAME}.app bundle..."
rm -rf "${APP_BUNDLE}" "${DMG_STAGING}" "${DIST_DIR}/${APP_NAME}-"*.zip "${DIST_DIR}/${APP_NAME}-"*.dmg "${DIST_DIR}/${APP_NAME}-"*.pkg "${CHECKSUMS_PATH}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
plutil -lint "${APP_BUNDLE}/Contents/Info.plist" >/dev/null

if [[ -f "${ROOT_DIR}/Assets/AppIcon.png" ]]; then
  ICONSET_DIR="/tmp/sonybar_iconset"
  ICNS_OUT="${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
  rm -rf "${ICONSET_DIR}" && mkdir -p "${ICONSET_DIR}"
  for size in 16 32 128 256 512; do
    sips -z "${size}" "${size}" "${ROOT_DIR}/Assets/AppIcon.png" --out "${ICONSET_DIR}/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "${double}" "${double}" "${ROOT_DIR}/Assets/AppIcon.png" --out "${ICONSET_DIR}/icon_${size}x${size}@2x.png" >/dev/null
  done
  if ! iconutil -c icns "${ICONSET_DIR}" -o "${ICNS_OUT}" 2>/dev/null; then
    python3 - "${ICONSET_DIR}" "${ICNS_OUT}" <<'PY'
import sys, struct
from pathlib import Path
src, dst = Path(sys.argv[1]), Path(sys.argv[2])
mapping = [
    (b"icp4", "icon_16x16.png"), (b"icp5", "icon_32x32.png"),
    (b"ic11", "icon_16x16@2x.png"), (b"ic12", "icon_32x32@2x.png"),
    (b"ic07", "icon_128x128.png"), (b"ic13", "icon_128x128@2x.png"),
    (b"ic08", "icon_256x256.png"), (b"ic14", "icon_256x256@2x.png"),
    (b"ic09", "icon_512x512.png"), (b"ic10", "icon_512x512@2x.png"),
]
chunks = bytearray()
for ostype, fname in mapping:
    data = (src / fname).read_bytes()
    chunks += ostype + struct.pack(">I", len(data) + 8) + data
dst.write_bytes(b"icns" + struct.pack(">I", len(chunks) + 8) + chunks)
PY
  fi
  rm -rf "${ICONSET_DIR}"
fi

echo "==> [5/6] Signing ${APP_NAME}.app..."
codesign --force --deep --sign - --identifier "${BUNDLE_ID}" "${APP_BUNDLE}"
codesign -v --deep --strict "${APP_BUNDLE}"

echo "==> [6/6] Packaging OTA archive, installer, and SHA256SUMS..."
ditto -c -k --sequesterRsrc --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"
echo "  OTA Zip    : ${ZIP_PATH}"

mkdir -p "${DMG_STAGING}"
cp -R "${APP_BUNDLE}" "${DMG_STAGING}/"
ln -s /Applications "${DMG_STAGING}/Applications"

if hdiutil create -volname "${APP_NAME} Installer" -srcfolder "${DMG_STAGING}" -ov -format UDZO "${DMG_PATH}" >/dev/null 2>&1; then
  rm -rf "${DMG_STAGING}"
  INSTALLER_PATH="${DMG_PATH}"
  echo "  Installer  : ${DMG_PATH}"
else
  rm -rf "${DMG_STAGING}"
  PKG_ROOT="/tmp/sonybar_pkg_root"
  PKG_SCRIPTS="/tmp/sonybar_pkg_scripts"
  rm -rf "${PKG_ROOT}" "${PKG_SCRIPTS}" && mkdir -p "${PKG_ROOT}" "${PKG_SCRIPTS}"
  cp -R "${APP_BUNDLE}" "${PKG_ROOT}/"
  printf '#!/bin/sh\n/usr/bin/killall SonyBar 2>/dev/null || true\nexit 0\n' > "${PKG_SCRIPTS}/preinstall"
  printf '#!/bin/sh\nCONSOLE_USER=$(/usr/bin/stat -f "%%Su" /dev/console 2>/dev/null || true)\nif [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then\n  /usr/bin/su - "$CONSOLE_USER" -c "/usr/bin/open /Applications/SonyBar.app" >/dev/null 2>&1 || true\nfi\nexit 0\n' > "${PKG_SCRIPTS}/postinstall"
  chmod +x "${PKG_SCRIPTS}/preinstall" "${PKG_SCRIPTS}/postinstall"
  pkgbuild --root "${PKG_ROOT}" --scripts "${PKG_SCRIPTS}" --install-location /Applications --identifier "${BUNDLE_ID}" --version "${VERSION}" "${PKG_PATH}"
  rm -rf "${PKG_ROOT}" "${PKG_SCRIPTS}"
  INSTALLER_PATH="${PKG_PATH}"
  echo "  Installer  : ${PKG_PATH}"
fi

(
  cd "${DIST_DIR}"
  shasum -a 256 "$(basename "${ZIP_PATH}")" "$(basename "${INSTALLER_PATH}")" > "SHA256SUMS.txt"
)
echo "  Checksums  : ${CHECKSUMS_PATH}"

if [[ "${INSTALL_AFTER}" == "true" ]]; then
  killall "${APP_NAME}" 2>/dev/null || true
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
  open "/Applications/${APP_NAME}.app"
fi
