<p align="center">
  <img src="assets/app-icon-512.png" width="128" height="128" alt="ChromecastRemote app icon" />
</p>

<h1 align="center">ChromecastRemote</h1>

<p align="center">
  Turn the Google TV / Chromecast Bluetooth remote (G9N9N) into a native macOS Control Center companion — 15 remappable buttons, 60 Hz air-mouse, and a built-in zero-dependency CoreAudio virtual microphone driver.
</p>

<p align="center">
  <a href="https://chromecastremote.pages.dev">Website</a> ·
  <a href="https://chromecastremote.pages.dev/zh/">中文官网</a> ·
  <a href="https://github.com/wherexml/ChromecastRemote/releases/latest">Download DMG (Notarized)</a> ·
  <a href="README.zh-CN.md">简体中文文档</a>
</p>

<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/macOS-14.0%2B%20(Apple%20silicon)-111526?style=flat-square" />
  <img alt="Signed" src="https://img.shields.io/badge/Apple-Signed%20%26%20Notarized-218358?style=flat-square" />
  <img alt="Dependencies" src="https://img.shields.io/badge/Dependencies-0%20external%20packages-525AE0?style=flat-square" />
  <img alt="License" src="https://img.shields.io/badge/License-MIT-3B4252?style=flat-square" />
</p>

---

## Highlights

- **Bespoke macOS Liquid Glass UI**: Control Center–style 2×2 Bento menu-bar popover with a live-illuminating miniature G9N9N silhouette, expandable keymap / telemetry drawers, a custom 5-state CoreGraphics menu-bar icon, and a 4-page interactive main window.
- **Triple-Channel Capture (`VID 0x18D1 / PID 0x9450`)**:
  1. **CoreBluetooth ATVV (`AB5E0001..0004`)**: Voice button & ADPCM microphone streaming out of the box (no configuration profile needed).
  2. **Native `IOHID`**: Supports original Google `0x0110 / 26.2` full-length HID reports.
  3. **`BTLEServer` Unified Log Recovery**: Recovers all 14 standard keys on `0x011B` (`zhuhai_jieli`) and `26.0 / 26.7` short-packet batches dropped by macOS HID length validation, including release-without-dispatch stuck-key protection.
- **Built-in Virtual Microphone Driver (`SkylanceVirtualMic.driver`)**:
  - 80 KB pure C11 CoreAudio `AudioServerPlugIn` (`Driver/SkylanceVirtualMic.c`), **MIT licensed**, zero external code.
  - Lock-free 64-bit atomic 128 KB stereo ring buffer; verified under **ASan, UBSan, and TSan (0 races)**.
  - Sets `CanBeDefaultDevice = 0` on output scope so macOS **never** routes your system speakers into the virtual mic.
  - One-click install/uninstall right inside **Settings → Audio**, plus automatic fallback compatibility with existing `BlackHole 2ch` installations.
- **Smart Voice Workflow**: Auto-switches macOS default input on mic open, detects active external recording clients via macOS 14.2+ CoreAudio Process Object API (no microphone TCC prompt or persistent orange dot), restores your prior desktop mic when done, and automatically renews `0x011B` 60-second hardware cutoffs.
- **Clean-Room & Zero Dependencies**: Pure Swift + C11 linking only Apple system frameworks (`AppKit`, `SwiftUI`, `CoreBluetooth`, `CoreAudio`, `AudioToolbox`, `IOKit`, `ApplicationServices`, `ServiceManagement`, `UniformTypeIdentifiers`, `CoreFoundation`).

## Screenshots

<p align="center">
  <img src="website/assets/mainwindow-overview.png" width="49%" alt="Main interactive keymap window" />
  <img src="website/assets/popover-dark.png" width="49%" alt="Control Center menu-bar popover (dark mode)" />
</p>

## Install

Download the signed & Apple-notarized **`ChromecastRemote-1.0.0-arm64.dmg`** from [chromecastremote.pages.dev](https://chromecastremote.pages.dev) or [GitHub Releases](https://github.com/wherexml/ChromecastRemote/releases/latest), drag **ChromecastRemote.app** to **Applications**, and launch.

### First-Run Permissions

1. **Accessibility** — required to dispatch keyboard shortcuts, modifier chords, media keys, and 60 Hz air-mouse cursor movement.
2. **Bluetooth** — required for the ATVV voice button and remote microphone audio stream.
3. **Optional Virtual Mic Driver** — click **Install** inside the menu-bar popover or **Settings → Microphone & Audio** (or run `./scripts/install_virtual_mic.sh`).
4. **Optional Bluetooth Logging Profile** *(only needed on `0x011B / 26.0 / 26.7` short-packet remotes for the 14 standard keys)* — click **Install Profile…** in **Settings → Permissions** to open `ChromecastRemote-BluetoothLogging.mobileconfig` (scoped strictly to `com.apple.bluetooth`).

## Supported Hardware

| Remote Batch | HID Version / Firmware | Voice Button & Mic (ATVV) | 14 Standard Keys |
| --- | --- | --- | --- |
| Google G9N9N (Original) | `0x0110` / `26.2` | Native BLE (no profile) | Native `IOHID` |
| Google G9N9N (Updated FW) | `26.0` / `26.7` | Native BLE (no profile) | `BTLEServer` log profile |
| Compatible G9N9N (`zhuhai_jieli`) | `0x011B` / `0.0.1` | Native BLE + auto 54s renewal | `BTLEServer` log profile |

## Build from Source

Requires macOS 14.0+ (Apple silicon) and Xcode Command Line Tools (`swiftc`, `clang`).

```bash
# Build, sign (auto-detects local certificate), and install to /Applications
./scripts/build_and_install.sh

# Install / uninstall the bundled SkylanceVirtualMic.driver into /Library/Audio/Plug-Ins/HAL/
./scripts/install_virtual_mic.sh
./scripts/uninstall_virtual_mic.sh

# Build an official Developer ID signed + Apple-notarized DMG
NOTARY_PROFILE=<your-notarytool-profile> \
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
./scripts/release_dmg.sh
```

### Run Automated Tests

```bash
# Swift parser & config regression suite (12 checks)
swiftc -target arm64-apple-macosx14.0 -O -warnings-as-errors \
  -framework AppKit -framework CoreBluetooth -framework CoreAudio \
  -framework AudioToolbox -framework IOKit -framework ApplicationServices \
  Sources/Models.swift Sources/AudioBridge.swift Sources/InputMonitors.swift \
  Tests/verify_parser.swift -o /tmp/verify_parser && /tmp/verify_parser

# Clean-room core unit test suite (30 checks)
swiftc -target arm64-apple-macosx14.0 -O -warnings-as-errors \
  -framework AppKit -framework CoreBluetooth -framework CoreAudio \
  -framework AudioToolbox -framework IOKit -framework ApplicationServices \
  Sources/Models.swift Sources/AudioBridge.swift Sources/InputMonitors.swift \
  Sources/ActionDispatcher.swift Sources/KeyHoldScheduler.swift \
  Tests/CleanRoomTests.swift -o /tmp/cleanroom_tests && /tmp/cleanroom_tests

# AudioServerPlugIn C host verification suite (15 checks, supports ASan/UBSan/TSan)
clang -std=c11 -O2 -Wall -Wextra -Werror -target arm64-apple-macosx14.0 \
  -framework CoreFoundation -framework CoreAudio \
  Tests/DriverHostTests.c -o /tmp/driver_host_tests && \
  /tmp/driver_host_tests /Applications/ChromecastRemote.app/Contents/Resources/SkylanceVirtualMic.driver
```

Configuration is stored at `~/Library/Application Support/ChromecastRemote/mappings.json` (automatically copies legacy `ChromecastRemoteBar/mappings.json` on first launch if present).

## License & Disclaimer

Released under the [MIT License](LICENSE). Copyright © 2026 Skylance LLC.

Hardware interoperability relies exclusively on published specifications: USB-IF HID Consumer Page Usage Tables, Android TV Voice Service (ATVV) BLE GATT service constants, 1992 IMA-ADPCM differential audio coding, and Apple's `AudioServerPlugIn` API.

> *ChromecastRemote is an independent open-source utility and is not affiliated with, sponsored by, or endorsed by Google LLC. Chromecast and Google TV are trademarks of Google LLC.*
