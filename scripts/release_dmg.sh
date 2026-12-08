#!/usr/bin/env bash
# Copyright (c) 2026 Skylance LLC. All rights reserved.
# Build, Developer ID sign (Hardened Runtime), Apple notarize, staple, and verify ChromecastRemote DMG.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ChromecastRemote"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${ROOT_DIR}/Resources/Info.plist")"
ARCH="arm64"
DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
DIST_DIR="${ROOT_DIR}/dist"
STAGE_DIR="${ROOT_DIR}/build/release-stage"
APP_PATH="${ROOT_DIR}/build/${APP_NAME}.app"
DMG_PATH="${DIST_DIR}/${DMG_NAME}"

SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Skylance LLC (Apps) (T695TT4HT9)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
DMGBUILD_PYTHON="${DMGBUILD_PYTHON:-python3}"

if [[ "${SIGN_IDENTITY}" != Developer\ ID\ Application:* ]]; then
    echo "ERROR: Official release requires a Developer ID Application certificate." >&2
    exit 1
fi
if [[ -z "${NOTARY_PROFILE}" ]]; then
    echo "ERROR: Set NOTARY_PROFILE=<xcrun notarytool keychain profile name>." >&2
    exit 1
fi

rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}" "${DIST_DIR}"
touch "${ROOT_DIR}/build/.metadata_never_index"

echo "=== Step 1/5: Build & Hardened Runtime Developer ID sign ==="
BUILD_ONLY=1 SIGN_IDENTITY="${SIGN_IDENTITY}" "${ROOT_DIR}/scripts/build_and_install.sh"

echo "=== Step 2/5: Submit ${APP_NAME}.app for Apple notarization & staple ==="
APP_ZIP="${STAGE_DIR}/${APP_NAME}-${VERSION}-app-notary.zip"
ditto -c -k --sequesterRsrc --keepParent "${APP_PATH}" "${APP_ZIP}"
T0=$(date +%s)
xcrun notarytool submit "${APP_ZIP}" \
    --keychain-profile "${NOTARY_PROFILE}" \
    --wait \
    --output-format json > "${STAGE_DIR}/app-notary.json"
T1=$(date +%s)
echo "App notarization finished in $((T1 - T0))s"
cat "${STAGE_DIR}/app-notary.json"
APP_STATUS="$(python3 -c "import json; print(json.load(open('${STAGE_DIR}/app-notary.json'))['status'])")"
if [[ "${APP_STATUS}" != "Accepted" ]]; then
    echo "ERROR: App notarization failed with status=${APP_STATUS}" >&2
    SUB_ID="$(python3 -c "import json; print(json.load(open('${STAGE_DIR}/app-notary.json'))['id'])")"
    xcrun notarytool log "${SUB_ID}" --keychain-profile "${NOTARY_PROFILE}" "${STAGE_DIR}/app-notary-log.json" || true
    cat "${STAGE_DIR}/app-notary-log.json" >&2 || true
    exit 1
fi
xcrun stapler staple -v "${APP_PATH}"
xcrun stapler validate -v "${APP_PATH}"

echo "=== Step 3/5: Build Retina Finder DMG ==="
rm -f "${DMG_PATH}" "${DMG_PATH}.sha256"
sips -z 512 768 "${ROOT_DIR}/Resources/dmg-background@2x.png" --out "${STAGE_DIR}/background.png" >/dev/null
ditto "${ROOT_DIR}/Resources/dmg-background@2x.png" "${STAGE_DIR}/background@2x.png"

"${DMGBUILD_PYTHON}" - "${APP_PATH}" "${DMG_PATH}" "${STAGE_DIR}/background.png" "${ROOT_DIR}/Resources/AppIcon.icns" <<'PY'
import sys, dmgbuild
app_path, dmg_path, bg_1x, vol_icon = sys.argv[1:5]
settings = {
    "format": "UDZO",
    "filesystem": "HFS+",
    "files": [app_path],
    "symlinks": {"Applications": "/Applications"},
    "icon": vol_icon,
    "background": bg_1x,
    "window_rect": ((200, 200), (768, 512)),
    "icon_size": 144,
    "text_size": 12,
    "grid_spacing": 100,
    "icon_locations": {
        "ChromecastRemote.app": (228, 224),
        "Applications": (540, 224),
    },
    "hide_extensions": [],
    "show_status_bar": False,
    "show_toolbar": False,
    "show_sidebar": False,
    "show_pathbar": False,
}
dmgbuild.build_dmg(dmg_path, "ChromecastRemote", settings=settings)
PY

hdiutil verify "${DMG_PATH}"
codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG_PATH}"
codesign --verify --verbose=2 "${DMG_PATH}"

echo "=== Step 4/5: Submit DMG for Apple notarization & staple ==="
T2=$(date +%s)
xcrun notarytool submit "${DMG_PATH}" \
    --keychain-profile "${NOTARY_PROFILE}" \
    --wait \
    --output-format json > "${STAGE_DIR}/dmg-notary.json"
T3=$(date +%s)
echo "DMG notarization finished in $((T3 - T2))s"
cat "${STAGE_DIR}/dmg-notary.json"
DMG_STATUS="$(python3 -c "import json; print(json.load(open('${STAGE_DIR}/dmg-notary.json'))['status'])")"
if [[ "${DMG_STATUS}" != "Accepted" ]]; then
    echo "ERROR: DMG notarization failed with status=${DMG_STATUS}" >&2
    SUB_ID="$(python3 -c "import json; print(json.load(open('${STAGE_DIR}/dmg-notary.json'))['id'])")"
    xcrun notarytool log "${SUB_ID}" --keychain-profile "${NOTARY_PROFILE}" "${STAGE_DIR}/dmg-notary-log.json" || true
    cat "${STAGE_DIR}/dmg-notary-log.json" >&2 || true
    exit 1
fi
xcrun stapler staple -v "${DMG_PATH}"
xcrun stapler validate -v "${DMG_PATH}"

echo "=== Step 5/5: Gatekeeper & Mounted App Verification ==="
spctl --assess --type open --context context:primary-signature --verbose=4 "${DMG_PATH}"
MNT_DIR="${STAGE_DIR}/mnt"
mkdir -p "${MNT_DIR}"
hdiutil attach -nobrowse -readonly -mountpoint "${MNT_DIR}" "${DMG_PATH}" >/dev/null
cleanup_mnt() { hdiutil detach "${MNT_DIR}" -quiet >/dev/null 2>&1 || true; }
trap cleanup_mnt EXIT
codesign --verify --strict --deep --verbose=2 "${MNT_DIR}/${APP_NAME}.app"
codesign --verify --strict --verbose=2 "${MNT_DIR}/${APP_NAME}.app/Contents/Resources/SkylanceVirtualMic.driver"
xcrun stapler validate -v "${MNT_DIR}/${APP_NAME}.app"
spctl --assess --type execute --verbose=4 "${MNT_DIR}/${APP_NAME}.app"
cleanup_mnt
trap - EXIT

(cd "${DIST_DIR}" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")
echo "=== RELEASE ARTIFACT READY ==="
ls -lh "${DMG_PATH}" "${DMG_PATH}.sha256"
cat "${DMG_PATH}.sha256"
