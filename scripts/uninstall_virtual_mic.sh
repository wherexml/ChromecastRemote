#!/usr/bin/env bash
# Copyright (c) 2026 Skylance. All rights reserved.
set -euo pipefail

DEST="/Library/Audio/Plug-Ins/HAL/SkylanceVirtualMic.driver"

if [[ ! -d "${DEST}" ]]; then
    echo "未安装 ${DEST}，无需卸载。"
    exit 0
fi

echo "卸载 ${DEST} 并重启 coreaudiod（需要管理员权限）..."
if [[ "${EUID}" -eq 0 ]]; then
    rm -rf "${DEST}"
    launchctl kickstart -kp system/com.apple.audio.coreaudiod
else
    sudo rm -rf "${DEST}"
    sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod
fi
sleep 1
echo "已卸载 SkylanceVirtualMic.driver。"
