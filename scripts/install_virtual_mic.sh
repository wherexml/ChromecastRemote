#!/usr/bin/env bash
# Copyright (c) 2026 Skylance. All rights reserved.
set -euo pipefail

DRIVER_NAME="SkylanceVirtualMic.driver"
HAL_DIR="/Library/Audio/Plug-Ins/HAL"
DEST="${HAL_DIR}/${DRIVER_NAME}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ $# -ge 1 ]]; then
    SRC="$1"
elif [[ -d "/Applications/ChromecastRemote.app/Contents/Resources/${DRIVER_NAME}" ]]; then
    SRC="/Applications/ChromecastRemote.app/Contents/Resources/${DRIVER_NAME}"
elif [[ -d "${ROOT_DIR}/build/${DRIVER_NAME}" ]]; then
    SRC="${ROOT_DIR}/build/${DRIVER_NAME}"
else
    echo "错误：未找到 ${DRIVER_NAME}，请先运行 ./scripts/build_and_install.sh" >&2
    exit 1
fi

if [[ ! -f "${SRC}/Contents/MacOS/SkylanceVirtualMic" ]]; then
    echo "错误：无效驱动包 ${SRC}" >&2
    exit 1
fi

echo "1/3 校验驱动签名: ${SRC}"
codesign --verify --strict --verbose=2 "${SRC}"

echo "2/3 安装到 ${DEST}（需要管理员权限）..."
if [[ "${EUID}" -eq 0 ]]; then
    mkdir -p "${HAL_DIR}"
    rm -rf "${DEST}"
    ditto "${SRC}" "${DEST}"
    chown -R root:wheel "${DEST}"
    chmod 755 "${DEST}" "${DEST}/Contents" "${DEST}/Contents/MacOS" "${DEST}/Contents/MacOS/SkylanceVirtualMic"
    chmod 644 "${DEST}/Contents/Info.plist"
    launchctl kickstart -kp system/com.apple.audio.coreaudiod
else
    sudo mkdir -p "${HAL_DIR}"
    sudo rm -rf "${DEST}"
    sudo ditto "${SRC}" "${DEST}"
    sudo chown -R root:wheel "${DEST}"
    sudo chmod 755 "${DEST}" "${DEST}/Contents" "${DEST}/Contents/MacOS" "${DEST}/Contents/MacOS/SkylanceVirtualMic"
    sudo chmod 644 "${DEST}/Contents/Info.plist"
    sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod
fi

echo "3/3 等待 coreaudiod 加载 Skylance Remote Mic..."
for _ in $(seq 1 12); do
    if system_profiler SPAudioDataType 2>/dev/null | grep -Fq "Skylance Remote Mic"; then
        echo "安装成功：系统已识别 Skylance Remote Mic（无需 BlackHole）"
        system_profiler SPAudioDataType 2>/dev/null | grep -A6 "Skylance Remote Mic" || true
        exit 0
    fi
    sleep 0.5
done

echo "提示：驱动已复制并重启 coreaudiod，如暂未显示请稍等片刻或查看 Console 中 coreaudiod 日志。" >&2
exit 1
