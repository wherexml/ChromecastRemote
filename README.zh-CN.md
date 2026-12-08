<p align="center">
  <img src="assets/app-icon-512.png" width="128" height="128" alt="ChromecastRemote 应用图标" />
</p>

<h1 align="center">ChromecastRemote</h1>

<p align="center">
  原生 macOS 菜单栏工具，将 Google TV / Chromecast 蓝牙遥控器（G9N9N）变为桌面效率控制器：15 颗按键自由映射、60 Hz 方向键飞鼠、以及内置零依赖自研虚拟麦克风驱动。
</p>

<p align="center">
  <a href="https://chromecastremote.pages.dev/zh/">中文官网</a> ·
  <a href="https://chromecastremote.pages.dev">English Site</a> ·
  <a href="https://github.com/wherexml/ChromecastRemote/releases/latest">下载已公证 DMG</a> ·
  <a href="README.md">English README</a>
</p>

---

## 核心特性

- **液态玻璃控制中心交互**：2×2 Bento 触感磁贴弹窗、实时逐键亮灯的缩微 G9N9N 遥控器、可折叠「速查图 / 实时信号」双抽屉、5 状态矢量菜单栏图标与 4 页交互式主窗口。
- **三通道采集机制（`VID 0x18D1 / PID 0x9450`）**：
  1. **CoreBluetooth ATVV（`AB5E0001..0004`）**：授予蓝牙权限即可开箱使用语音键与遥控器收音，**无需描述文件**。
  2. **原生 `IOHID`**：适配 Google 原厂 `0x0110 / 26.2` 完整报告批次。
  3. **`BTLEServer` 统一日志恢复**：恢复 `0x011B`（`zhuhai_jieli`）与 `26.0 / 26.7` 被 macOS 丢弃的短报文，解锁全部 14 颗普通键，并内置松开无 `dispatch` 防卡键保护。
- **内置零依赖虚拟麦克风驱动（`SkylanceVirtualMic.driver`）**：
  - 仅 `80 KB` 纯 C11 `AudioServerPlugIn`（`Driver/SkylanceVirtualMic.c`），MIT 开源协议，零第三方代码。
  - 无锁 64 位原子 128 KB 立体声环形缓冲，通过 **ASan / UBSan / TSan** 全量测试（0 数据竞争）。
  - 输出端强制 `CanBeDefaultDevice = 0`，**绝不误切系统扬声器**。
  - 应用内「设置 → 麦克风与声卡」一键安装/卸载，同时向后兼容用户已装的 `BlackHole 2ch`。
- **智能语音工作流**：开麦自动切换默认输入、基于 macOS 14.2+ CoreAudio Process Object API 监听外部录音结束自动停麦（无需麦克风 TCC 权限、无常驻橙点）、自动恢复桌面麦，并对 `0x011B` 60 秒硬件断流自动分段续流。

## 快速安装

前往 [中文官网](https://chromecastremote.pages.dev/zh/) 或 [GitHub Releases](https://github.com/wherexml/ChromecastRemote/releases/latest) 下载经 **Developer ID 签名与 Apple 公证** 的 `ChromecastRemote-1.0.0-arm64.dmg`，拖入 **应用程序（Applications）** 即可运行。

配置文件位于 `~/Library/Application Support/ChromecastRemote/mappings.json`（首次启动若检测到旧版 `ChromecastRemoteBar/mappings.json` 会自动复制迁移，保留原文件）。

## 源码构建与常用脚本

```bash
# 编译、签名并安装到 /Applications/ChromecastRemote.app
./scripts/build_and_install.sh

# 命令行安装 / 卸载内置虚拟麦驱动
./scripts/install_virtual_mic.sh
./scripts/uninstall_virtual_mic.sh

# 端到端音频回环与实体遥控器按键实时验收
./scripts/verify_remote_live.sh

# 构建正式签名 + Apple 公证 DMG
NOTARY_PROFILE=<notarytool钥匙串配置名> \
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
./scripts/release_dmg.sh
```

## 开源协议与声明

基于 [MIT License](LICENSE) 开源。Copyright © 2026 Skylance LLC。

> *本项目为独立开源工具，与 Google LLC 无任何隶属、赞助或背书关系。Chromecast 与 Google TV 为 Google LLC 的注册商标。*
