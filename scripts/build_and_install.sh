#!/usr/bin/env bash
# Copyright (c) 2026 Skylance LLC. All rights reserved.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="ChromecastRemote"
BUNDLE_ID="cc.skylance.chromecast-remote"
APP_BUNDLE="/Applications/${APP_NAME}.app"
BUILD_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
DRIVER_BUILD="${ROOT_DIR}/build/SkylanceVirtualMic.driver"

# Prefer explicit SIGN_IDENTITY; otherwise auto-detect Developer ID or Apple Development.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    AUTO_DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Developer ID Application" | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    AUTO_APPLE_DEV="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Apple Development" | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    SIGN_IDENTITY="${AUTO_DEV_ID:-${AUTO_APPLE_DEV:--}}"
fi

SIGN_FLAGS=(--force --sign "${SIGN_IDENTITY}")
if [[ "${SIGN_IDENTITY}" == Developer\ ID\ Application:* ]]; then
    SIGN_FLAGS=(--force --options runtime --timestamp --sign "${SIGN_IDENTITY}")
fi

echo "1/5 Compiling built-in virtual mic driver SkylanceVirtualMic.driver (arm64)..."
mkdir -p "${ROOT_DIR}/build"
touch "${ROOT_DIR}/build/.metadata_never_index"
rm -rf "${DRIVER_BUILD}"
mkdir -p "${DRIVER_BUILD}/Contents/MacOS"
clang \
    -std=c11 \
    -O2 \
    -Wall -Wextra -Werror \
    -target arm64-apple-macosx14.0 \
    -bundle \
    -fvisibility=hidden \
    -framework CoreFoundation \
    -framework CoreAudio \
    "${ROOT_DIR}/Driver/SkylanceVirtualMic.c" \
    -o "${DRIVER_BUILD}/Contents/MacOS/SkylanceVirtualMic"
cp "${ROOT_DIR}/Driver/Info.plist" "${DRIVER_BUILD}/Contents/Info.plist"
plutil -lint "${DRIVER_BUILD}/Contents/Info.plist" >/dev/null
codesign "${SIGN_FLAGS[@]}" "${DRIVER_BUILD}"
codesign --verify --strict --verbose=2 "${DRIVER_BUILD}"

echo "2/5 Compiling ${APP_NAME} (arm64)..."
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}/Contents/MacOS"
mkdir -p "${BUILD_DIR}/Contents/Resources"

swiftc \
    -target arm64-apple-macosx14.0 \
    -O \
    -framework AppKit \
    -framework SwiftUI \
    -framework CoreBluetooth \
    -framework CoreAudio \
    -framework AudioToolbox \
    -framework IOKit \
    -framework ApplicationServices \
    -framework ServiceManagement \
    -framework UniformTypeIdentifiers \
    "${ROOT_DIR}/Sources/Models.swift" \
    "${ROOT_DIR}/Sources/AudioBridge.swift" \
    "${ROOT_DIR}/Sources/InputMonitors.swift" \
    "${ROOT_DIR}/Sources/ActionDispatcher.swift" \
    "${ROOT_DIR}/Sources/KeyHoldScheduler.swift" \
    "${ROOT_DIR}/Sources/GlisseTheme.swift" \
    "${ROOT_DIR}/Sources/RemoteBrandIcon.swift" \
    "${ROOT_DIR}/Sources/KeymapGuideView.swift" \
    "${ROOT_DIR}/Sources/Views.swift" \
    "${ROOT_DIR}/Sources/AppDelegate.swift" \
    "${ROOT_DIR}/Sources/main.swift" \
    -o "${BUILD_DIR}/Contents/MacOS/${APP_NAME}"

cp "${ROOT_DIR}/Resources/Info.plist" "${BUILD_DIR}/Contents/Info.plist"
if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
    cp "${ROOT_DIR}/Resources/AppIcon.icns" "${BUILD_DIR}/Contents/Resources/AppIcon.icns"
fi
cp "${ROOT_DIR}/Resources/ChromecastRemote-BluetoothLogging.mobileconfig" \
   "${BUILD_DIR}/Contents/Resources/ChromecastRemote-BluetoothLogging.mobileconfig"
ditto "${DRIVER_BUILD}" "${BUILD_DIR}/Contents/Resources/SkylanceVirtualMic.driver"
if [[ -f "${ROOT_DIR}/assets/keymap-guide.png" ]]; then
    cp "${ROOT_DIR}/assets/keymap-guide.png" "${BUILD_DIR}/Contents/Resources/keymap-guide.png"
fi
if [[ -f "${ROOT_DIR}/assets/keymap-guide.svg" ]]; then
    cp "${ROOT_DIR}/assets/keymap-guide.svg" "${BUILD_DIR}/Contents/Resources/keymap-guide.svg"
fi

echo "3/5 Signing inside-out (${SIGN_IDENTITY})..."
codesign "${SIGN_FLAGS[@]}" "${BUILD_DIR}/Contents/Resources/SkylanceVirtualMic.driver"
if [[ "${SIGN_IDENTITY}" == Developer\ ID\ Application:* ]]; then
    codesign "${SIGN_FLAGS[@]}" --entitlements "${ROOT_DIR}/Resources/ChromecastRemote.entitlements" "${BUILD_DIR}"
else
    codesign "${SIGN_FLAGS[@]}" "${BUILD_DIR}"
fi
codesign --verify --strict --verbose=2 "${BUILD_DIR}/Contents/Resources/SkylanceVirtualMic.driver"
codesign --verify --strict --deep --verbose=2 "${BUILD_DIR}"

if [[ "${BUILD_ONLY:-0}" == "1" ]]; then
    echo "Build complete (BUILD_ONLY=1): ${BUILD_DIR}"
    exit 0
fi

echo "4/5 Installing to ${APP_BUNDLE}..."
for old_proc in "${APP_NAME}" "ChromecastRemoteBar"; do
    if pgrep -x "${old_proc}" >/dev/null 2>&1; then
        osascript -e "tell application id \"${BUNDLE_ID}\" to quit" >/dev/null 2>&1 || true
        sleep 0.4
        pkill -x "${old_proc}" >/dev/null 2>&1 || true
        sleep 0.2
    fi
done
rm -rf "${APP_BUNDLE}"
ditto "${BUILD_DIR}" "${APP_BUNDLE}"
touch "${APP_BUNDLE}"
codesign --verify --strict --verbose=2 "${APP_BUNDLE}/Contents/Resources/SkylanceVirtualMic.driver"
codesign --verify --strict --deep --verbose=2 "${APP_BUNDLE}"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ "${KEEP_BUILD_APP:-0}" != "1" ]]; then
    "${LSREGISTER}" -u "${BUILD_DIR}" >/dev/null 2>&1 || true
    rm -rf "${BUILD_DIR}"
fi
if [[ -x "${LSREGISTER}" ]]; then
    "${LSREGISTER}" -f "${APP_BUNDLE}" >/dev/null 2>&1 || true
fi

if [[ "${NO_LAUNCH:-0}" != "1" ]]; then
    echo "5/5 Launching ${APP_BUNDLE}..."
    open -a "${APP_BUNDLE}"
    sleep 1
    pgrep -fl "${APP_NAME}" || true
fi

echo "Done: ${APP_BUNDLE}"
