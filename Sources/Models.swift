// Copyright (c) 2026 Skylance. All rights reserved.
import Foundation

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case none, keyCombo, modifierTap, modifierHold, modifierChord, doubleModifier
    case media, system, toggleMouseMode, text, shell, openApp

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: "无动作"
        case .keyCombo: "按键 / 快捷键"
        case .modifierTap: "单击修饰键"
        case .modifierHold: "按住修饰键"
        case .modifierChord: "修饰键组合 (如 fn+左⇧)"
        case .doubleModifier: "双击修饰键"
        case .media: "系统媒体键"
        case .system: "系统快捷动作"
        case .toggleMouseMode: "切换飞鼠模式"
        case .text: "输入文本"
        case .shell: "运行 Shell 命令"
        case .openApp: "打开应用"
        }
    }
}

enum ModifierName: String, Codable, CaseIterable, Identifiable {
    case command, option, control, shift, fn, rightOption, rightCommand

    var id: String { rawValue }

    private var details: (symbol: String, label: String, keyCode: UInt16) {
        switch self {
        case .command: ("⌘", "⌘ Command", 55)
        case .option: ("⌥", "⌥ Option", 58)
        case .control: ("⌃", "⌃ Control", 59)
        case .shift: ("⇧", "⇧ Shift", 56)
        case .fn: ("fn", "fn 地球键", 63)
        case .rightOption: ("右⌥", "右 ⌥ Option", 61)
        case .rightCommand: ("右⌘", "右 ⌘ Command", 54)
        }
    }

    var symbol: String { details.symbol }
    var label: String { details.label }
    var keyCode: UInt16 { details.keyCode }
}

enum MediaAction: String, Codable, CaseIterable, Identifiable {
    case volumeUp = "volume_up"
    case volumeDown = "volume_down"
    case mute
    case playPause = "play_pause"
    case nextTrack = "next"
    case previousTrack = "previous"

    var id: String { rawValue }

    private var details: (label: String, nxKeyType: Int32) {
        switch self {
        case .volumeUp: ("音量加", 0)
        case .volumeDown: ("音量减", 1)
        case .mute: ("静音", 7)
        case .playPause: ("播放 / 暂停", 16)
        case .nextTrack: ("下一曲", 17)
        case .previousTrack: ("上一曲", 18)
        }
    }

    var label: String { details.label }
    var nxKeyType: Int32 { details.nxKeyType }
}

enum SystemAction: String, Codable, CaseIterable, Identifiable {
    case spotlight, missionControl, showDesktop, appSwitch, lockScreen, screenshotArea, sleepDisplay

    var id: String { rawValue }

    var label: String {
        switch self {
        case .spotlight: "聚焦搜索 (⌘Space)"
        case .missionControl: "调度中心 · F3 (⌃↑)"
        case .showDesktop: "显示桌面 (F11)"
        case .appSwitch: "切换上一应用 (⌘Tab)"
        case .lockScreen: "锁定屏幕 (⌃⌘Q)"
        case .screenshotArea: "区域截图 (⇧⌘4)"
        case .sleepDisplay: "关闭显示器"
        }
    }
}

struct MappedAction: Codable, Equatable {
    var kind: ActionKind
    var keyCode: UInt16?
    var modifiers: [String]?
    var modifier: String?
    var mediaKey: String?
    var systemAction: String?
    var payload: String?
    var repeatable: Bool

    static let none = MappedAction(kind: .none)

    init(
        kind: ActionKind = .none, keyCode: UInt16? = nil, modifiers: [String]? = nil,
        modifier: String? = nil, mediaKey: String? = nil, systemAction: String? = nil,
        payload: String? = nil, repeatable: Bool = false
    ) {
        self.kind = kind
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.modifier = modifier
        self.mediaKey = mediaKey
        self.systemAction = systemAction
        self.payload = payload
        self.repeatable = repeatable
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try fields.decode(ActionKind.self, forKey: .kind),
            keyCode: try fields.decodeIfPresent(UInt16.self, forKey: .keyCode),
            modifiers: try fields.decodeIfPresent([String].self, forKey: .modifiers),
            modifier: try fields.decodeIfPresent(String.self, forKey: .modifier),
            mediaKey: try fields.decodeIfPresent(String.self, forKey: .mediaKey),
            systemAction: try fields.decodeIfPresent(String.self, forKey: .systemAction),
            payload: try fields.decodeIfPresent(String.self, forKey: .payload),
            repeatable: try fields.decodeIfPresent(Bool.self, forKey: .repeatable) ?? false
        )
    }

    var summary: String {
        let symbols = { (modifiers ?? []).compactMap(ModifierName.init(rawValue:)).map(\.symbol) }
        let modifierLabel = { modifier.flatMap(ModifierName.init(rawValue:))?.label }
        switch kind {
        case .none, .toggleMouseMode:
            return kind.displayName
        case .keyCombo:
            return symbols().joined() + (keyCode.map(KeyCodeNames.name(for:)) ?? "?")
        case .modifierTap:
            return "单击 \(modifierLabel() ?? "fn")"
        case .modifierHold:
            return "按住 \(modifierLabel() ?? "fn")"
        case .modifierChord:
            let chord = symbols().joined(separator: " + ")
            return chord.isEmpty ? "修饰键组合" : chord
        case .doubleModifier:
            return "双击 \(modifierLabel() ?? ModifierName.option.label)"
        case .media:
            return mediaKey.flatMap(MediaAction.init(rawValue:))?.label ?? "媒体键"
        case .system:
            return systemAction.flatMap(SystemAction.init(rawValue:))?.label ?? "系统动作"
        case .text:
            return abbreviatedPayload(prefix: "文本", empty: "输入文本（空）", limit: 16)
        case .shell:
            return abbreviatedPayload(prefix: "命令", empty: "Shell（空）", limit: 18)
        case .openApp:
            let path = payload?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !path.isEmpty else { return "打开应用（未选）" }
            let leaf = (path as NSString).lastPathComponent
            return "打开: \(leaf.hasSuffix(".app") ? String(leaf.dropLast(4)) : leaf)"
        }
    }

    private func abbreviatedPayload(prefix: String, empty: String, limit: Int) -> String {
        let trimmed = payload?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return empty }
        let preview = trimmed.prefix(limit + 1)
        if preview.count <= limit { return "\(prefix): \(preview)" }
        return "\(prefix): \(preview.prefix(limit))…"
    }
}

struct ButtonBinding: Codable, Equatable, Identifiable {
    var code: String
    var label: String
    var symbol: String
    var press: MappedAction
    var longPress: MappedAction?

    var id: String { code }
}

struct AppConfig: Codable, Equatable {
    var version: Int
    var enabled: Bool
    var mouseModeEnabled: Bool
    var longPressMs: Int
    var micBridgeEnabled: Bool
    var micAutoHandsFree: Bool
    var micHighNibbleFirst: Bool
    var micGain: Float
    var autoSwitchDefaultInput: Bool
    var fallbackInputDeviceName: String
    var bindings: [ButtonBinding]

    init(
        version: Int = 1, enabled: Bool = true, mouseModeEnabled: Bool = false,
        longPressMs: Int = 550, micBridgeEnabled: Bool = true, micAutoHandsFree: Bool = true,
        micHighNibbleFirst: Bool = true, micGain: Float = 1.8, autoSwitchDefaultInput: Bool = true,
        fallbackInputDeviceName: String = "", bindings: [ButtonBinding]
    ) {
        self.version = version
        self.enabled = enabled
        self.mouseModeEnabled = mouseModeEnabled
        self.longPressMs = longPressMs
        self.micBridgeEnabled = micBridgeEnabled
        self.micAutoHandsFree = micAutoHandsFree
        self.micHighNibbleFirst = micHighNibbleFirst
        self.micGain = micGain
        self.autoSwitchDefaultInput = autoSwitchDefaultInput
        self.fallbackInputDeviceName = fallbackInputDeviceName
        self.bindings = bindings
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppConfig(bindings: [])
        self.init(
            version: try fields.decodeIfPresent(Int.self, forKey: .version) ?? defaults.version,
            enabled: try fields.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled,
            mouseModeEnabled: try fields.decodeIfPresent(Bool.self, forKey: .mouseModeEnabled) ?? defaults.mouseModeEnabled,
            longPressMs: try fields.decodeIfPresent(Int.self, forKey: .longPressMs) ?? defaults.longPressMs,
            micBridgeEnabled: try fields.decodeIfPresent(Bool.self, forKey: .micBridgeEnabled) ?? defaults.micBridgeEnabled,
            micAutoHandsFree: try fields.decodeIfPresent(Bool.self, forKey: .micAutoHandsFree) ?? defaults.micAutoHandsFree,
            micHighNibbleFirst: try fields.decodeIfPresent(Bool.self, forKey: .micHighNibbleFirst) ?? defaults.micHighNibbleFirst,
            micGain: try fields.decodeIfPresent(Float.self, forKey: .micGain) ?? defaults.micGain,
            autoSwitchDefaultInput: try fields.decodeIfPresent(Bool.self, forKey: .autoSwitchDefaultInput) ?? defaults.autoSwitchDefaultInput,
            fallbackInputDeviceName: try fields.decodeIfPresent(String.self, forKey: .fallbackInputDeviceName) ?? defaults.fallbackInputDeviceName,
            bindings: try fields.decode([ButtonBinding].self, forKey: .bindings)
        )
    }

    static func defaultConfig() -> AppConfig {
        AppConfig(bindings: RemoteButtonCatalog.defaultBindings())
    }
}

struct ActionPreset: Identifiable {
    let id: String
    let title: String
    let action: MappedAction
}

struct BatchProfile: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let makeBindings: () -> [ButtonBinding]
}

enum RemoteButtonCatalog {
    static let chromecastVID = 0x18D1
    static let chromecastPID = 0x9450

    static let report1IndexToUsage: [UInt8: UInt16] = [
        1: 0x019E, 2: 0x00CD, 3: 0x0042, 4: 0x0043, 5: 0x0044, 6: 0x0045,
        7: 0x0041, 8: 0x00E2, 9: 0x0221, 10: 0x0223, 11: 0x0224, 12: 0x00E9,
        13: 0x00EA, 14: 0x0077, 15: 0x0078, 16: 0x0079, 17: 0x0089
    ]

    static func normalizeUsageCode(_ usage: UInt16) -> String {
        switch usage {
        case 0x0089: "0x0189"
        case 0x0030: "0x019E"
        default: String(format: "0x%04X", UInt32(usage))
        }
    }

    private static func key(
        _ code: UInt16, _ modifiers: [ModifierName] = [], repeats: Bool = false
    ) -> MappedAction {
        MappedAction(kind: .keyCombo, keyCode: code, modifiers: modifiers.map(\.rawValue), repeatable: repeats)
    }

    private static func media(_ action: MediaAction, repeats: Bool = false) -> MappedAction {
        MappedAction(kind: .media, mediaKey: action.rawValue, repeatable: repeats)
    }

    private static func system(_ action: SystemAction) -> MappedAction {
        MappedAction(kind: .system, systemAction: action.rawValue)
    }

    private static func modifier(_ kind: ActionKind, _ modifier: ModifierName) -> MappedAction {
        MappedAction(kind: kind, modifier: modifier.rawValue)
    }

    private static let mouse = MappedAction(kind: .toggleMouseMode)

    static func defaultBindings() -> [ButtonBinding] {
        let rows: [(String, String, String, MappedAction, MappedAction?)] = [
            ("voice", "语音键 (Assistant)", "mic.fill", modifier(.modifierTap, .fn), nil),
            ("0x0042", "上方向键", "chevron.up.circle", key(126, repeats: true), nil),
            ("0x0043", "下方向键", "chevron.down.circle", key(125, repeats: true), nil),
            ("0x0044", "左方向键", "chevron.left.circle", key(123, repeats: true), nil),
            ("0x0045", "右方向键", "chevron.right.circle", key(124, repeats: true), nil),
            ("0x0041", "确认键 (OK)", "circle.inset.filled", key(36), nil),
            ("0x0224", "返回键 (Back)", "arrow.uturn.backward.circle", key(53), nil),
            ("0x0223", "主页键 (Home)", "house.circle", key(49), nil),
            ("0x00E9", "音量加", "speaker.plus", media(.volumeUp, repeats: true), nil),
            ("0x00EA", "音量减", "speaker.minus", media(.volumeDown, repeats: true), nil),
            ("0x00E2", "静音键", "speaker.slash", media(.mute), nil),
            ("0x0077", "YouTube 键", "play.rectangle", media(.previousTrack), nil),
            ("0x0078", "Netflix 键", "film", media(.nextTrack), nil),
            ("0x0189", "信号源键 (Input)", "rectangle.on.rectangle", mouse, nil),
            ("0x019E", "电源键", "power.circle", media(.playPause), system(.lockScreen))
        ]
        return rows.map {
            ButtonBinding(code: $0.0, label: $0.1, symbol: $0.2, press: $0.3, longPress: $0.4)
        }
    }

    static let presets: [ActionPreset] = {
        let rows: [(String, String, MappedAction)] = [
            ("none", "无动作（禁用）", .none),
            ("fn-tap", "单击 fn（MagicSpeak 听写）", modifier(.modifierTap, .fn)),
            ("fn-hold", "按住 fn（按住说话）", modifier(.modifierHold, .fn)),
            ("fn-lshift", "fn + 左⇧（MagicSpeak 翻译）", .init(kind: .modifierChord, modifiers: ["fn", "shift"])),
            ("opt-a", "⌥A（MagicSpeak 指哪说哪）", key(0, [.option])),
            ("ropt-tap", "单击 右 ⌥ Option", modifier(.modifierTap, .rightOption)),
            ("ropt-hold", "按住 右 ⌥ Option", modifier(.modifierHold, .rightOption)),
            ("dbl-opt", "双击 ⌥ Option", modifier(.doubleModifier, .option)),
            ("dbl-cmd", "双击 ⌘ Command", modifier(.doubleModifier, .command)),
            ("dbl-fn", "双击 fn", modifier(.doubleModifier, .fn)),
            ("up", "上方向键 ↑", key(126, repeats: true)),
            ("down", "下方向键 ↓", key(125, repeats: true)),
            ("left", "左方向键 ←", key(123, repeats: true)),
            ("right", "右方向键 →", key(124, repeats: true)),
            ("return", "回车 Return ↩", key(36)),
            ("cmd-return", "发送 ⌘Return", key(36, [.command])),
            ("esc", "退出 Escape ⎋", key(53)),
            ("space", "空格 Space", key(49)),
            ("copy", "复制 ⌘C", key(8, [.command])),
            ("paste", "粘贴 ⌘V", key(9, [.command])),
            ("undo", "撤销 ⌘Z", key(6, [.command])),
            ("vol-up", MediaAction.volumeUp.label, media(.volumeUp, repeats: true)),
            ("vol-down", MediaAction.volumeDown.label, media(.volumeDown, repeats: true)),
            ("mute", MediaAction.mute.label, media(.mute)),
            ("play", MediaAction.playPause.label, media(.playPause)),
            ("prev", MediaAction.previousTrack.label, media(.previousTrack)),
            ("next", MediaAction.nextTrack.label, media(.nextTrack)),
            ("mouse-mode", "切换方向键飞鼠模式", mouse),
            ("app-switch", SystemAction.appSwitch.label, system(.appSwitch)),
            ("spotlight", SystemAction.spotlight.label, system(.spotlight)),
            ("mission", SystemAction.missionControl.label, system(.missionControl)),
            ("desktop", SystemAction.showDesktop.label, system(.showDesktop)),
            ("shot", SystemAction.screenshotArea.label, system(.screenshotArea)),
            ("lock", SystemAction.lockScreen.label, system(.lockScreen)),
            ("sleep-display", SystemAction.sleepDisplay.label, system(.sleepDisplay))
        ]
        return rows.map { ActionPreset(id: $0.0, title: $0.1, action: $0.2) }
    }()

    static func parsePmsetBatteryPercent(_ output: String, deviceName: String) -> Int? {
        for line in output.split(whereSeparator: \.isNewline) {
            guard line.range(of: "Chromecast", options: .caseInsensitive) != nil
                    || (!deviceName.isEmpty && line.range(of: deviceName, options: .caseInsensitive) != nil)
            else { continue }
            let bytes = line.utf8
            for percent in bytes.indices where bytes[percent] == 37 {
                var start = percent
                var digits = 0
                while start > bytes.startIndex {
                    let previous = bytes.index(before: start)
                    guard (48...57).contains(bytes[previous]) else { break }
                    start = previous
                    digits += 1
                    if digits == 4 { break }
                }
                if (1...3).contains(digits) {
                    let value = bytes[start..<percent].reduce(0) { $0 * 10 + Int($1 - 48) }
                    if value <= 100 { return value }
                }
            }
        }
        return nil
    }

    private static func overriding(_ actions: [String: (MappedAction, MappedAction?)]) -> [ButtonBinding] {
        defaultBindings().map { binding in
            guard let (press, longPress) = actions[binding.code] else { return binding }
            var result = binding
            result.press = press
            result.longPress = longPress
            return result
        }
    }

    static let batchProfiles: [BatchProfile] = [
        BatchProfile(id: "default", title: "默认 · 日常通用",
                     subtitle: "语音=单击 fn · 方向/回车/Esc/空格 · 音量媒体 · 信号源切飞鼠",
                     makeBindings: defaultBindings),
        BatchProfile(id: "magicspeak-toggle", title: "MagicSpeak 听写办公（单击切换）",
                     subtitle: "语音=单击 fn · OK=回车(长按⌘↩发送) · 返回=Esc取消 · YT=撤销 · NF=粘贴") {
            overriding([
                "voice": (modifier(.modifierTap, .fn), nil), "0x0041": (key(36), key(36, [.command])),
                "0x0224": (key(53), nil), "0x0223": (key(8, [.command]), nil),
                "0x0077": (key(6, [.command]), nil), "0x0078": (key(9, [.command]), nil),
                "0x0189": (system(.appSwitch), mouse)
            ])
        },
        BatchProfile(id: "magicspeak-ptt", title: "MagicSpeak 按住说话 (PTT)",
                     subtitle: "语音=按住 fn 松手停 · OK=⌘↩发送 · 返回=Esc取消 · YT=撤销 · NF=粘贴") {
            overriding([
                "voice": (modifier(.modifierHold, .fn), nil), "0x0041": (key(36, [.command]), key(36)),
                "0x0224": (key(53), nil), "0x0223": (key(8, [.command]), nil),
                "0x0077": (key(6, [.command]), nil), "0x0078": (key(9, [.command]), nil)
            ])
        },
        BatchProfile(id: "media-present", title: "影音 / 演示遥控",
                     subtitle: "OK=空格播放暂停 · 左右=切页/快进 · 主页=调度中心 · 电源=熄屏") {
            overriding([
                "voice": (system(.spotlight), nil), "0x0041": (key(49), nil), "0x0224": (key(53), nil),
                "0x0223": (system(.missionControl), nil), "0x0077": (media(.previousTrack), nil),
                "0x0078": (media(.nextTrack), nil), "0x0189": (mouse, nil),
                "0x019E": (media(.playPause), system(.sleepDisplay))
            ])
        },
        BatchProfile(id: "clear-all", title: "全部清空（均设为无动作）",
                     subtitle: "保留全部 15 颗按键行，清空单击与长按动作") {
            defaultBindings().map {
                var binding = $0
                binding.press = .none
                binding.longPress = nil
                return binding
            }
        }
    ]
}

enum KeyCodeNames {
    private static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B",
        12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U", 34: "I", 35: "P",
        37: "L", 38: "J", 40: "K", 45: "N", 46: "M",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 25: "9", 26: "7", 28: "8", 29: "0",
        24: "=", 27: "-", 30: "]", 33: "[", 39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 50: "`",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 115: "Home", 116: "PgUp", 117: "⌦",
        119: "End", 121: "PgDn", 123: "←", 124: "→", 125: "↓", 126: "↑",
        54: "右⌘", 55: "⌘", 56: "⇧", 57: "⇪", 58: "⌥", 59: "⌃", 60: "右⇧", 61: "右⌥", 62: "右⌃", 63: "fn",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15"
    ]

    static func name(for keyCode: UInt16) -> String { names[keyCode] ?? "Key(\(keyCode))" }
}

enum SignalChannel: String {
    case iohid = "IOHID"
    case btleLog = "BTLEServer"
    case atvv = "ATVV"
    case system = "System"
}

struct SignalLogEntry: Identifiable {
    let id = UUID()
    let timestamp: Date
    let channel: SignalChannel
    let code: String
    let rawHex: String
    let event: String
    let actionSummary: String
    let isWarning: Bool
}

struct RemoteDeviceInfo: Equatable {
    var connected = false
    var name = "Chromecast Remote"
    var manufacturer = ""
    var versionNumber = 0
    var firmware = ""
    var serial = ""
    var address = ""
    var batteryPercent: Int? = nil

    var versionHex: String {
        versionNumber > 0 ? String(format: "0x%04llX", UInt64(versionNumber)) : "—"
    }

    var isKnownShortPacketBatch: Bool {
        let revision = firmware.trimmingCharacters(in: .whitespacesAndNewlines)
        return versionNumber == 0x011B || manufacturer.lowercased() == "zhuhai_jieli"
            || revision == "26.0" || revision == "26.7"
    }
}

final class ConfigStore {
    private static let lock = NSLock()
    let fileURL: URL

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
            let directory = appSupport.appendingPathComponent("ChromecastRemote", isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let target = directory.appendingPathComponent("mappings.json")
            let legacy = appSupport.appendingPathComponent("ChromecastRemoteBar/mappings.json")
            if !FileManager.default.fileExists(atPath: target.path),
               FileManager.default.fileExists(atPath: legacy.path) {
                try? FileManager.default.copyItem(at: legacy, to: target)
            }
            self.fileURL = target
        }
    }

    func load() -> AppConfig {
        Self.lock.withLock { loadOrRestoreDefaults() }
    }

    func save(_ config: AppConfig) {
        Self.lock.withLock { write(config) }
    }

    private func loadOrRestoreDefaults() -> AppConfig {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            let defaults = AppConfig.defaultConfig()
            if (error as NSError).domain == NSCocoaErrorDomain,
               (error as NSError).code == NSFileReadNoSuchFileError {
                write(defaults)
            }
            return defaults
        }

        if let config = try? JSONDecoder().decode(AppConfig.self, from: data), !config.bindings.isEmpty {
            return config
        }
        let defaults = AppConfig.defaultConfig()
        write(defaults)
        return defaults
    }

    private func write(_ config: AppConfig) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(config) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}

enum BluetoothLogProfileDetector {
    static let subsystemPlistPath = "/Library/Preferences/Logging/Subsystems/com.apple.bluetooth.plist"
    static let managedLoggingPlistPath = "/Library/Managed Preferences/com.apple.system.logging.plist"

    static func isInstalled() -> Bool {
        let sub = NSDictionary(contentsOfFile: subsystemPlistPath)
        let managed = NSDictionary(contentsOfFile: managedLoggingPlistPath)
        return hasDebugPrivateData(subsystemPlist: sub, managedPlist: managed)
    }

    static func hasDebugPrivateData(subsystemPlist: NSDictionary?, managedPlist: NSDictionary?) -> Bool {
        if let subsystemPlist, optionsEnableDebugPrivate(subsystemPlist["DEFAULT-OPTIONS"] as? NSDictionary) {
            return true
        }
        if let managedPlist,
           let subsystems = managedPlist["Subsystems"] as? NSDictionary,
           let bt = subsystems["com.apple.bluetooth"] as? NSDictionary,
           optionsEnableDebugPrivate(bt["DEFAULT-OPTIONS"] as? NSDictionary) {
            return true
        }
        return false
    }

    private static func optionsEnableDebugPrivate(_ options: NSDictionary?) -> Bool {
        guard let options else { return false }
        let priv = (options["Enable-Private-Data"] as? NSNumber)?.boolValue ?? false
        guard priv else { return false }
        guard let level = options["Level"] as? NSDictionary,
              let enable = level["Enable"] as? String else { return false }
        return enable.caseInsensitiveCompare("Debug") == .orderedSame
    }
}
