#!/usr/bin/env bash
# Copyright (c) 2026 Skylance. All rights reserved.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BIN="/Applications/ChromecastRemote.app/Contents/MacOS/ChromecastRemote"
SECONDS_WAIT="${1:-25}"

echo "=== 1. 应用与日志流进程 ==="
pgrep -fl ChromecastRemote || echo "⚠ ChromecastRemote 未运行（可执行 open -a ChromecastRemote）"
APP_PID="$(pgrep -x ChromecastRemote | head -n1 || true)"
if [[ -n "${APP_PID}" ]]; then
    pgrep -P "${APP_PID}" -fl || echo "⚠ 未发现 log stream 子进程"
fi

echo ""
echo "=== 2. 虚拟麦克风驱动状态 ==="
if [[ -d "/Library/Audio/Plug-Ins/HAL/SkylanceVirtualMic.driver" ]]; then
    echo "✓ 已安装自研驱动: /Library/Audio/Plug-Ins/HAL/SkylanceVirtualMic.driver"
else
    echo "• 未安装自研驱动（可执行 ./scripts/install_virtual_mic.sh 或在 App 设置页一键安装）"
fi
system_profiler SPAudioDataType 2>/dev/null | grep -E 'Skylance Remote Mic:|BlackHole 2ch:|Input Channels:|Output Channels:|Default Input Device:' || true

echo ""
echo "=== 3. CoreAudio 实时回环音频实测（440 Hz IMA-ADPCM 16k→48k） ==="
TMP_BIN="/tmp/cc_loopback_verify_$$"
swiftc -target arm64-apple-macosx14.0 -O \
  -framework CoreAudio -framework AudioToolbox -framework Foundation \
  "${ROOT_DIR}/Sources/AudioBridge.swift" \
  "${ROOT_DIR}/Tests/verify_audio_loopback.swift" \
  -o "${TMP_BIN}"
"${TMP_BIN}"
rm -f "${TMP_BIN}"

echo ""
echo "=== 4. 实体遥控器即时状态 ==="
system_profiler SPBluetoothDataType 2>/dev/null | grep -A6 -i 'Chromecast' || echo "未检测到已配对的 Chromecast Remote"
pmset -g accps | grep -i 'Chromecast' || echo "（遥控器当前休眠中，按任意键即可唤醒）"

echo ""
echo "=== 5. 监听 ${SECONDS_WAIT} 秒实时按键报文（请现在按一下方向键 / OK / 语音键） ==="
/usr/bin/log stream --style compact --level debug --timeout "${SECONDS_WAIT}s" \
  --predicate 'subsystem == "com.apple.bluetooth" AND (eventMessage CONTAINS "Updated input report for ID #" OR eventMessage CONTAINS "AB5E")' \
  || true
echo "验收脚本结束。"
