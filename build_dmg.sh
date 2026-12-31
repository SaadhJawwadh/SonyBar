#!/usr/bin/env bash
# SonyBar — Automated Apple Silicon (arm64) Build & Installer Generator (.dmg / .pkg)
# Usage:
#   ./build_dmg.sh              -> Runs tests, builds dist/SonyBar.app, and creates installer (.dmg or .pkg)
#   ./build_dmg.sh --install    -> Also installs SonyBar.app into /Applications and launches it
#   ./build_dmg.sh --skip-tests             -> Skips unit tests (e.g. when CI already ran swift test)
#   ./build_dmg.sh --require-ota-signature  -> Fails if no Ed25519 OTA signing key is available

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
CHECKSUMS_SIG_PATH="${DIST_DIR}/SHA256SUMS.txt.sig"

INSTALL_AFTER=false
SKIP_TESTS=false
REQUIRE_OTA_SIGNATURE=false
for arg in "$@"; do
  case "${arg}" in
    --install)
      INSTALL_AFTER=true
      ;;
    --skip-tests)
      SKIP_TESTS=true
      ;;
    --require-ota-signature)
      REQUIRE_OTA_SIGNATURE=true
      ;;
    *)
      echo "ERROR: Unknown argument '${arg}'. Expected --install, --skip-tests, or --require-ota-signature." >&2
      exit 1
      ;;
  esac
done

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/sonybar-build.XXXXXX")"
trap 'rm -rf "${WORK_TMP}"' EXIT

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

echo "==> [2/6] Checking unit tests..."
cd "${ROOT_DIR}"
if [[ "${SKIP_TESTS}" == "true" ]]; then
  echo "    Skipping unit tests (--skip-tests)."
else
  DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
  if [[ "${DEV_DIR}" == *".app/"* ]]; then
    swift test
  elif [[ -d "${DEV_DIR}/Library/Developer/Frameworks/Testing.framework" ]]; then
    swift test --disable-xctest --enable-swift-testing \
      -Xswiftc -F -Xswiftc "${DEV_DIR}/Library/Developer/Frameworks" \
      -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
      -Xlinker -F -Xlinker "${DEV_DIR}/Library/Developer/Frameworks" \
      -Xlinker -rpath -Xlinker "${DEV_DIR}/Library/Developer/Frameworks"
  else
    echo "    Skipping SwiftPM tests (Swift Testing framework not found under ${DEV_DIR})."
  fi
fi

echo "==> [3/6] Compiling ${APP_NAME} ${VERSION} (Release, arm64)..."
swift build -c release --arch arm64
BIN_PATH="$(swift build -c release --arch arm64 --show-bin-path)/${APP_NAME}"

echo "==> [4/6] Assembling ${APP_NAME}.app bundle..."
rm -rf "${APP_BUNDLE}" "${DMG_STAGING}" "${DIST_DIR}/${APP_NAME}-"*.zip "${DIST_DIR}/${APP_NAME}-"*.dmg "${DIST_DIR}/${APP_NAME}-"*.pkg "${CHECKSUMS_PATH}" "${CHECKSUMS_SIG_PATH}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
plutil -lint "${APP_BUNDLE}/Contents/Info.plist" >/dev/null

if [[ -f "${ROOT_DIR}/Assets/AppIcon.png" ]]; then
  ICONSET_DIR="${WORK_TMP}/AppIcon.iconset"
  ICNS_OUT="${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
  mkdir -p "${ICONSET_DIR}"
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
  PKG_ROOT="${WORK_TMP}/pkg_root"
  PKG_SCRIPTS="${WORK_TMP}/pkg_scripts"
  mkdir -p "${PKG_ROOT}" "${PKG_SCRIPTS}"
  cp -R "${APP_BUNDLE}" "${PKG_ROOT}/"
  printf '#!/bin/sh\n/usr/bin/killall SonyBar 2>/dev/null || true\nexit 0\n' > "${PKG_SCRIPTS}/preinstall"
  printf '#!/bin/sh\nCONSOLE_USER=$(/usr/bin/stat -f "%%Su" /dev/console 2>/dev/null || true)\nif [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then\n  /usr/bin/su - "$CONSOLE_USER" -c "/usr/bin/open /Applications/SonyBar.app" >/dev/null 2>&1 || true\nfi\nexit 0\n' > "${PKG_SCRIPTS}/postinstall"
  chmod +x "${PKG_SCRIPTS}/preinstall" "${PKG_SCRIPTS}/postinstall"
  pkgbuild --root "${PKG_ROOT}" --scripts "${PKG_SCRIPTS}" --install-location /Applications --identifier "${BUNDLE_ID}" --version "${VERSION}" "${PKG_PATH}"
  INSTALLER_PATH="${PKG_PATH}"
  echo "  Installer  : ${PKG_PATH}"
fi

(
  cd "${DIST_DIR}"
  shasum -a 256 "$(basename "${ZIP_PATH}")" "$(basename "${INSTALLER_PATH}")" > "SHA256SUMS.txt"
)
echo "  Checksums  : ${CHECKSUMS_PATH}"

SIGNING_KEY="${SONYBAR_OTA_SIGNING_KEY:-}"
if [[ -z "${SIGNING_KEY}" && -n "${SONYBAR_OTA_SIGNING_KEY_FILE:-}" && -r "${SONYBAR_OTA_SIGNING_KEY_FILE}" ]]; then
  SIGNING_KEY="$(tr -d '[:space:]' < "${SONYBAR_OTA_SIGNING_KEY_FILE}")"
fi
if [[ -z "${SIGNING_KEY}" ]]; then
  SIGNING_KEY="$(security find-generic-password -s "com.sonybar.ota.ed25519" -a "sonybar-release-signing" -w 2>/dev/null || true)"
fi

if [[ -n "${SIGNING_KEY}" ]]; then
  SONYBAR_OTA_SIGNING_KEY="${SIGNING_KEY}" swift "${ROOT_DIR}/scripts/ota_sign.swift" sign "${CHECKSUMS_PATH}" "${CHECKSUMS_SIG_PATH}"
  unset SIGNING_KEY
  PINNED_PUB_KEY="$(python3 -c 'import re, sys; m = re.search(r"pinnedOTAPublicKeyBase64\s*=\s*\"([^\"]+)\"", open(sys.argv[1], "r", encoding="utf-8").read()); print(m.group(1) if m else "")' "${ROOT_DIR}/Sources/SonyBar/Services/UpdateService+Verification.swift")"
  if [[ -z "${PINNED_PUB_KEY}" ]]; then
    echo "ERROR: Could not extract pinnedOTAPublicKeyBase64 from UpdateService+Verification.swift." >&2
    exit 1
  fi
  swift "${ROOT_DIR}/scripts/ota_sign.swift" verify "${CHECKSUMS_PATH}" "${CHECKSUMS_SIG_PATH}" "${PINNED_PUB_KEY}" >/dev/null
  echo "  Signature  : ${CHECKSUMS_SIG_PATH} (Ed25519 verified)"
elif [[ "${REQUIRE_OTA_SIGNATURE}" == "true" ]]; then
  echo "ERROR: --require-ota-signature was passed, but no SONYBAR_OTA_SIGNING_KEY, SONYBAR_OTA_SIGNING_KEY_FILE, or Keychain key was found." >&2
  exit 1
else
  echo "  Signature  : skipped (no SONYBAR_OTA_SIGNING_KEY or Keychain key found)"
fi

if [[ "${INSTALL_AFTER}" == "true" ]]; then
  killall "${APP_NAME}" 2>/dev/null || true
  rm -rf "/Applications/${APP_NAME}.app"
  cp -R "${APP_BUNDLE}" "/Applications/${APP_NAME}.app"
  open "/Applications/${APP_NAME}.app"
fi
