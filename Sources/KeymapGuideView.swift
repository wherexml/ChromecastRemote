import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Bundled Guide Asset Loader

enum KeymapGuideAsset {
    static var pngURL: URL? {
        if let res = Bundle.main.url(forResource: "keymap-guide", withExtension: "png") {
            return res
        }
        let fallback = URL(fileURLWithPath: "/Applications/ChromecastRemote.app/Contents/Resources/keymap-guide.png")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    static var svgURL: URL? {
        if let res = Bundle.main.url(forResource: "keymap-guide", withExtension: "svg") {
            return res
        }
        let fallback = URL(fileURLWithPath: "/Applications/ChromecastRemote.app/Contents/Resources/keymap-guide.svg")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    static let cachedPNG: NSImage? = {
        guard let url = pngURL else { return nil }
        return NSImage(contentsOf: url)
    }()

    static func openInPreview() {
        guard let url = pngURL else { return }
        NSWorkspace.shared.open(url)
    }

    static func exportPNG() {
        guard let src = pngURL else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "chromecast-remote-keymap.png"
        guard panel.runModal() == .OK, let dst = panel.url else { return }
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: src, to: dst)
    }

    static func exportSVG() {
        guard let src = svgURL else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.nameFieldStringValue = "chromecast-remote-keymap.svg"
        guard panel.runModal() == .OK, let dst = panel.url else { return }
        try? FileManager.default.removeItem(at: dst)
        try? FileManager.default.copyItem(at: src, to: dst)
    }
}

// MARK: - Keymap Category (tuned to MagicSpeak Glisse luminous indigo + mint + amber)

enum KeymapCategory: String, CaseIterable, Identifiable {
    case magicSpeak
    case navigation
    case media
    case system

    var id: String { rawValue }

    var label: String {
        switch self {
        case .magicSpeak: return "MagicSpeak 核心"
        case .navigation: return "导航与确认"
        case .media: return "媒体与音量"
        case .system: return "系统与飞鼠"
        }
    }

    func accent(_ p: GlissePalette) -> Color {
        switch self {
        case .magicSpeak: return p.accent
        case .navigation: return p.dark ? Color(glisseHex: 0x8B95A8) : Color(glisseHex: 0x5B6476)
        case .media: return p.dark ? p.mint : Color(glisseHex: 0x0F9D85)
        case .system: return p.dark ? Color(glisseHex: 0xF5B53B) : Color(glisseHex: 0xC97A08)
        }
    }

    func eyebrowColor(_ p: GlissePalette) -> Color {
        switch self {
        case .magicSpeak: return p.accentSoftFg
        case .navigation: return p.inkMuted
        case .media: return p.mintFg
        case .system: return p.dark ? Color(glisseHex: 0xFCD373) : Color(glisseHex: 0x9F6000)
        }
    }

    func cardStroke(_ p: GlissePalette, strong: Bool) -> Color {
        if strong {
            return accent(p).opacity(p.dark ? 0.92 : 0.85)
        }
        if p.highContrast { return p.cardBorder }
        switch self {
        case .magicSpeak: return p.accent.opacity(p.dark ? 0.56 : 0.42)
        case .navigation: return p.cardBorder
        case .media: return accent(p).opacity(p.dark ? 0.34 : 0.30)
        case .system: return accent(p).opacity(p.dark ? 0.36 : 0.34)
        }
    }

    func pillFill(_ p: GlissePalette) -> Color {
        switch self {
        case .magicSpeak: return p.accentSoft.opacity(p.dark ? 0.82 : 0.90)
        case .navigation: return p.fieldBg
        case .media: return p.mintBg.opacity(p.dark ? 0.85 : 0.92)
        case .system: return p.warningBg.opacity(p.dark ? 0.78 : 0.88)
        }
    }

    func pillText(_ p: GlissePalette) -> Color {
        switch self {
        case .magicSpeak: return p.accentSoftFg
        case .navigation: return p.inkSecondary
        case .media: return p.mintFg
        case .system: return p.warning
        }
    }
}

// MARK: - Semantic Callout Formatter

struct KeymapCalloutInfo: Identifiable {
    let id: String
    let codes: [String]
    let eyebrow: String
    let tagText: String?
    let tagSolidBlack: Bool
    let codeLabel: String
    let title: String
    let keycaps: [String]
    let badgeSolid: Bool
    let subtitle: String
    let category: KeymapCategory
    let side: Side
    let dashedLine: Bool

    enum Side { case left, right }
}

struct KeymapEditGroup: Identifiable {
    let id: String
    let title: String
    let codes: [String]
}

enum KeymapFormatter {
    static func isMagicSpeakAction(_ action: MappedAction) -> Bool {
        switch action.kind {
        case .modifierTap, .modifierHold, .doubleModifier:
            return action.modifier == ModifierName.fn.rawValue
        case .modifierChord:
            return (action.modifiers ?? []).contains(ModifierName.fn.rawValue)
        case .keyCombo:
            let mods = Set(action.modifiers ?? [])
            return action.keyCode == 0 && mods == [ModifierName.option.rawValue]
        default:
            return false
        }
    }

    static func friendlyPress(_ action: MappedAction) -> (title: String, keycaps: [String]) {
        switch action.kind {
        case .none:
            return ("未绑定", ["无"])
        case .modifierTap where action.modifier == ModifierName.fn.rawValue:
            return ("MagicSpeak 听写", ["fn"])
        case .modifierHold where action.modifier == ModifierName.fn.rawValue:
            return ("MagicSpeak 按住说话", ["fn"])
        case .doubleModifier where action.modifier == ModifierName.fn.rawValue:
            return ("MagicSpeak 双击听写", ["fn", "×2"])
        case .modifierChord:
            let mods = action.modifiers ?? []
            if mods.contains("fn") && mods.contains("shift") {
                return ("MagicSpeak 翻译", ["fn", "左⇧"])
            }
            return (action.summary, mods.compactMap { ModifierName(rawValue: $0)?.symbol })
        case .keyCombo:
            let mods = Set(action.modifiers ?? [])
            switch (action.keyCode, mods) {
            case (0, ["option"]):
                return ("指哪说哪", ["⌥", "A"])
            case (36, []):
                return ("回车确认", ["↩"])
            case (36, ["command"]):
                return ("强制发送", ["⌘", "↩"])
            case (53, []):
                return ("取消 / 退弹窗", ["⎋"])
            case (49, []):
                return ("空格 / 播放暂停", ["Space"])
            case (6, ["command"]):
                return ("撤销上一步", ["⌘", "Z"])
            case (8, ["command"]):
                return ("复制", ["⌘", "C"])
            case (9, ["command"]):
                return ("粘贴", ["⌘", "V"])
            default:
                var caps = (action.modifiers ?? []).compactMap { ModifierName(rawValue: $0)?.symbol }
                if let kc = action.keyCode {
                    caps.append(KeyCodeNames.name(for: kc))
                }
                return (action.summary, caps.isEmpty ? [action.summary] : caps)
            }
        case .media:
            switch action.mediaKey.flatMap({ MediaAction(rawValue: $0) }) {
            case .mute: return ("系统静音", ["MUTE"])
            case .playPause: return ("播放 / 暂停", ["⏯"])
            case .nextTrack: return ("下一曲", ["⏭"])
            case .previousTrack: return ("上一曲", ["⏮"])
            case .volumeUp: return ("音量加", ["VOL +"])
            case .volumeDown: return ("音量减", ["VOL −"])
            case nil: return (action.summary, ["媒体"])
            }
        case .system:
            switch action.systemAction.flatMap({ SystemAction(rawValue: $0) }) {
            case .sleepDisplay: return ("关闭显示器", ["熄屏"])
            case .lockScreen: return ("锁定屏幕", ["⌃", "⌘", "Q"])
            case .missionControl: return ("调度中心", ["⌃", "↑"])
            case .showDesktop: return ("显示桌面", ["F11"])
            case .appSwitch: return ("切上一应用", ["⌘", "Tab"])
            case .spotlight: return ("聚焦搜索", ["⌘", "Space"])
            case .screenshotArea: return ("区域截图", ["⇧", "⌘", "4"])
            case nil: return (action.summary, ["系统"])
            }
        case .toggleMouseMode:
            return ("切换飞鼠模式", ["飞鼠"])
        case .modifierTap, .modifierHold, .doubleModifier:
            let sym = action.modifier.flatMap { ModifierName(rawValue: $0)?.symbol } ?? "fn"
            return (action.summary, [sym])
        case .text:
            return (action.summary.replacingOccurrences(of: "文本: ", with: ""), ["文本"])
        case .shell:
            return (action.summary.replacingOccurrences(of: "命令: ", with: ""), ["Shell"])
        case .openApp:
            return (action.summary, ["App"])
        }
    }

    static func friendlyLongPress(_ action: MappedAction?, fallback: String) -> String {
        guard let action, action.kind != .none else { return fallback }
        switch action.kind {
        case .keyCombo:
            let mods = Set(action.modifiers ?? [])
            switch (action.keyCode, mods) {
            case (36, ["command"]): return "长按 ⌘↩ 强制发送 · 飞鼠左键"
            case (53, []): return "长按 ⎋ Esc 取消 · 飞鼠右键"
            case (6, ["command"]): return "长按 ⌘Z 撤销"
            default: return "长按 \(action.summary)"
            }
        case .media:
            switch action.mediaKey.flatMap({ MediaAction(rawValue: $0) }) {
            case .previousTrack: return "长按 上一曲"
            case .nextTrack: return "长按 下一曲"
            case .playPause: return "长按 播放 / 暂停"
            default: return "长按 \(action.summary)"
            }
        case .system:
            switch action.systemAction.flatMap({ SystemAction(rawValue: $0) }) {
            case .missionControl: return "长按 ⌃↑ 调度中心 (F3)"
            case .showDesktop: return "长按 F11 显示桌面"
            case .appSwitch: return "长按 ⌘Tab 切上一应用"
            case .lockScreen: return "长按 ⌃⌘Q 锁定屏幕"
            case .screenshotArea: return "长按 ⇧⌘4 区域截图"
            case .sleepDisplay: return "长按 关闭显示器"
            case .spotlight: return "长按 ⌘Space 聚焦搜索"
            case nil: return "长按 \(action.summary)"
            }
        default:
            return "长按 \(action.summary)"
        }
    }

    static func category(for binding: ButtonBinding?, defaultCat: KeymapCategory) -> KeymapCategory {
        guard let b = binding else { return defaultCat }
        if isMagicSpeakAction(b.press) { return .magicSpeak }
        if b.press.kind == .toggleMouseMode { return .system }
        if b.press.kind == .media { return .media }
        if b.press.kind == .system { return .system }
        return defaultCat
    }

    static func defaultCategory(for code: String) -> KeymapCategory {
        switch code {
        case "voice": return .magicSpeak
        case "0x0041", "0x0042", "0x0043", "0x0044", "0x0045": return .navigation
        case "0x00E9", "0x00EA", "0x00E2", "0x0077", "0x0078": return .media
        case "0x019E", "0x0189": return .system
        default: return .navigation
        }
    }

    static func shortBadge(for binding: ButtonBinding?) -> String {
        guard let b = binding else { return "—" }
        return friendlyPress(b.press).keycaps.joined(separator: " ")
    }

    static func shortRole(for binding: ButtonBinding?) -> String {
        guard let b = binding else { return "未绑定" }
        let p = b.press
        if p.kind == .modifierTap && p.modifier == "fn" { return "听写" }
        if p.kind == .modifierHold && p.modifier == "fn" { return "按住说话" }
        if p.kind == .modifierChord && (p.modifiers ?? []).contains("fn") && (p.modifiers ?? []).contains("shift") {
            return "翻译"
        }
        if p.kind == .keyCombo && p.keyCode == 0 && Set(p.modifiers ?? []) == ["option"] {
            return "指哪说哪"
        }
        return p.summary
    }
}

// MARK: - Keymap Guide Stage (Seamless over Glisse Aurora)

struct KeymapGuideStageView: View {
    @ObservedObject var vm: RemoteBarViewModel
    let palette: GlissePalette
    var onJumpToList: ((String) -> Void)?

    @State private var hoveredID: String?
    @State private var editingGroup: KeymapEditGroup?

    private func binding(for code: String) -> ButtonBinding? {
        vm.config.bindings.first { $0.code == code }
    }

    private func buildCallouts() -> [String: KeymapCalloutInfo] {
        let up = binding(for: "0x0042")
        let down = binding(for: "0x0043")
        let left = binding(for: "0x0044")
        let right = binding(for: "0x0045")
        let standardArrows = up?.press.keyCode == 126 && down?.press.keyCode == 125 && left?.press.keyCode == 123 && right?.press.keyCode == 124

        let volUp = binding(for: "0x00E9")
        let volDown = binding(for: "0x00EA")
        let standardVol = volUp?.press.mediaKey == MediaAction.volumeUp.rawValue && volDown?.press.mediaKey == MediaAction.volumeDown.rawValue

        let back = binding(for: "0x0224")
        let home = binding(for: "0x0223")
        let yt = binding(for: "0x0077")
        let power = binding(for: "0x019E")
        let ok = binding(for: "0x0041")
        let voice = binding(for: "voice")
        let mute = binding(for: "0x00E2")
        let nf = binding(for: "0x0078")
        let input = binding(for: "0x0189")

        let backPress = KeymapFormatter.friendlyPress(back?.press ?? .none)
        let homePress = KeymapFormatter.friendlyPress(home?.press ?? .none)
        let ytPress = KeymapFormatter.friendlyPress(yt?.press ?? .none)
        let powerPress = KeymapFormatter.friendlyPress(power?.press ?? .none)
        let okPress = KeymapFormatter.friendlyPress(ok?.press ?? .none)
        let voicePress = KeymapFormatter.friendlyPress(voice?.press ?? .none)
        let mutePress = KeymapFormatter.friendlyPress(mute?.press ?? .none)
        let nfPress = KeymapFormatter.friendlyPress(nf?.press ?? .none)
        let inputPress = KeymapFormatter.friendlyPress(input?.press ?? .none)

        let micTarget = vm.blackHoleDeviceName ?? "Skylance Remote Mic"
        let voiceSub: String = {
            if let lp = voice?.longPress, lp.kind != .none {
                return KeymapFormatter.friendlyLongPress(lp, fallback: "")
            }
            if vm.config.micBridgeEnabled {
                return "联动 \(micTarget) · \(vm.config.autoSwitchDefaultInput ? "自动切麦" : "手动切麦")"
            }
            return "ATVV 语音键"
        }()

        let items: [KeymapCalloutInfo] = [
            KeymapCalloutInfo(
                id: "dpad",
                codes: ["0x0042", "0x0043", "0x0044", "0x0045"],
                eyebrow: "方向环",
                tagText: vm.config.mouseModeEnabled ? "飞鼠中" : nil,
                tagSolidBlack: false,
                codeLabel: "0x0042–45",
                title: vm.config.mouseModeEnabled
                    ? "飞鼠光标移动"
                    : (standardArrows ? "方向键连发" : "自定义方向键"),
                keycaps: vm.config.mouseModeEnabled ? ["60fps"] : (standardArrows ? ["↑↓←→"] : ["自定义"]),
                badgeSolid: false,
                subtitle: vm.config.mouseModeEnabled
                    ? "按信号源键切回方向键"
                    : (standardArrows
                        ? "飞鼠模式 · 60fps 平滑光标"
                        : "↑\(up?.press.summary ?? "无") ↓\(down?.press.summary ?? "无") ←\(left?.press.summary ?? "无") →\(right?.press.summary ?? "无")"),
                category: vm.config.mouseModeEnabled ? .system : .navigation,
                side: .left,
                dashedLine: true
            ),
            KeymapCalloutInfo(
                id: "back",
                codes: ["0x0224"],
                eyebrow: "返回键 (Back)",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x0224",
                title: backPress.title,
                keycaps: backPress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(back?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: back, defaultCat: .navigation),
                side: .left,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "home",
                codes: ["0x0223"],
                eyebrow: "主页键 (Home)",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x0223",
                title: homePress.title,
                keycaps: homePress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(home?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: home, defaultCat: .navigation),
                side: .left,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "youtube",
                codes: ["0x0077"],
                eyebrow: "YouTube 键",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x0077",
                title: ytPress.title,
                keycaps: ytPress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(yt?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: yt, defaultCat: .media),
                side: .left,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "power",
                codes: ["0x019E"],
                eyebrow: "电源键 (Power)",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x019E",
                title: powerPress.title,
                keycaps: powerPress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(power?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: power, defaultCat: .system),
                side: .left,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "ok",
                codes: ["0x0041"],
                eyebrow: "确认键 (OK)",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x0041",
                title: okPress.title,
                keycaps: okPress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(ok?.longPress, fallback: "飞鼠模式 · 鼠标左键"),
                category: KeymapFormatter.category(for: ok, defaultCat: .navigation),
                side: .right,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "volume",
                codes: ["0x00E9", "0x00EA"],
                eyebrow: "右侧边 · 音量",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x00E9/EA",
                title: vm.config.mouseModeEnabled
                    ? "滚轮上 / 下"
                    : (standardVol ? "系统音量 ±" : "+\(volUp?.press.summary ?? "无") / −\(volDown?.press.summary ?? "无")"),
                keycaps: vm.config.mouseModeEnabled ? ["SCROLL"] : (standardVol ? ["VOL ±"] : ["自定义"]),
                badgeSolid: false,
                subtitle: vm.config.mouseModeEnabled ? "飞鼠滚轮已激活" : "按住连发 · 飞鼠滚轮",
                category: KeymapFormatter.category(for: volUp, defaultCat: .media),
                side: .right,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "voice",
                codes: ["voice"],
                eyebrow: "语音键 (Assistant)",
                tagText: "黑圆键",
                tagSolidBlack: true,
                codeLabel: "ATVV",
                title: voicePress.title,
                keycaps: voicePress.keycaps,
                badgeSolid: KeymapFormatter.isMagicSpeakAction(voice?.press ?? .none),
                subtitle: voiceSub,
                category: KeymapFormatter.category(for: voice, defaultCat: .magicSpeak),
                side: .right,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "mute",
                codes: ["0x00E2"],
                eyebrow: "静音键 (Mute)",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x00E2",
                title: mutePress.title,
                keycaps: mutePress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(mute?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: mute, defaultCat: .media),
                side: .right,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "netflix",
                codes: ["0x0078"],
                eyebrow: "Netflix 键",
                tagText: nil,
                tagSolidBlack: false,
                codeLabel: "0x0078",
                title: nfPress.title,
                keycaps: nfPress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(nf?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: nf, defaultCat: .media),
                side: .right,
                dashedLine: false
            ),
            KeymapCalloutInfo(
                id: "input",
                codes: ["0x0189"],
                eyebrow: "信号源键 (Input)",
                tagText: vm.config.mouseModeEnabled ? "已开启" : nil,
                tagSolidBlack: false,
                codeLabel: "0x0189",
                title: inputPress.title,
                keycaps: inputPress.keycaps,
                badgeSolid: false,
                subtitle: KeymapFormatter.friendlyLongPress(input?.longPress, fallback: "无长按"),
                category: KeymapFormatter.category(for: input, defaultCat: .system),
                side: .right,
                dashedLine: false
            ),
        ]
        return Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    private func isCardActive(_ info: KeymapCalloutInfo) -> Bool {
        if let active = vm.lastActiveCode, info.codes.contains(active) { return true }
        return hoveredID == info.id
    }

    private func isPhysicallyPressed(_ codes: [String]) -> Bool {
        guard let active = vm.lastActiveCode else { return false }
        return codes.contains(active)
    }

    private func openEditor(for info: KeymapCalloutInfo) {
        editingGroup = KeymapEditGroup(id: info.id, title: info.eyebrow, codes: info.codes)
    }

    var body: some View {
        interactiveCanvas
            .sheet(item: $editingGroup) { group in
                KeymapQuickEditorSheet(
                    vm: vm,
                    palette: palette,
                    group: group,
                    onJumpToList: { code in
                        editingGroup = nil
                        onJumpToList?(code)
                    },
                    onClose: { editingGroup = nil }
                )
            }
    }

    // MARK: - Interactive Live Diagram (Zero Double Header, Transparent over Aurora)

    private var interactiveCanvas: some View {
        let map = buildCallouts()
        return VStack(spacing: 10) {
            diagramBody(map: map)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            legendBar
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
    }

    private func diagramBody(map: [String: KeymapCalloutInfo]) -> some View {
        GeometryReader { geo in
            let W = geo.size.width
            let H = geo.size.height
            let cx = W / 2
            let rH = max(350, min(H - 12, 504))
            let s = rH / 856.0
            let rW = 248.0 * s
            let rTop = max(4, (H - rH) / 2)

            let rx: (CGFloat) -> CGFloat = { svgX in cx + (svgX - 900.0) * s }
            let ry: (CGFloat) -> CGFloat = { svgY in rTop + (svgY - 168.0) * s }

            // Right-side profile zoom inset
            let insetW = max(44, 88.0 * s)
            let insetH = max(80, 164.0 * s)
            let insetLeft = rx(1032) + max(10, 24.0 * s)
            let insetRight = insetLeft + insetW
            let insetCY = ry(340)

            // Equal symmetrical left & right card widths
            let rightLineMin = max(18, 40.0 * s)
            let availRight = W - (insetRight + rightLineMin)
            let availLeft = rx(776) - max(24, 58.0 * s)
            let cardW = max(210, min(334, min(availRight, availLeft)))
            let leftCardX: CGFloat = 0
            let leftCardRight = leftCardX + cardW
            let rightCardX = W - cardW

            let rowPitch = 122.0 * s
            let cardH = max(52, min(64, rowPitch - 7.5))

            let dpadCY = ry(308)
            let backCY = ry(478)
            let homeCY = ry(600)
            let ytCY = ry(722)
            let powerCY = ry(844)

            let okCY = max(cardH / 2 + 2, min(ry(206), insetCY - cardH - 8))
            let volCY = insetCY
            let voiceCY = ry(478)
            let muteCY = ry(600)
            let nfCY = ry(722)
            let inputCY = ry(844)

            ZStack(alignment: .topLeading) {
                // Soft luminous studio halo behind remote
                if !palette.highContrast {
                    Ellipse()
                        .fill(palette.dark ? Color(glisseHex: 0x4C5B88, alpha: 0.20) : Color.white.opacity(0.72))
                        .frame(width: rW * 2.15, height: rH * 0.94)
                        .blur(radius: palette.dark ? 28 : 16)
                        .position(x: cx, y: rTop + rH * 0.5)
                }

                // Ceramic white G9N9N physical remote
                remoteHardwareView(
                    map: map,
                    s: s,
                    rW: rW,
                    rH: rH,
                    rTop: rTop,
                    cx: cx,
                    rx: rx,
                    ry: ry
                )

                // Right-side profile zoom inset for Volume rocker
                if let volInfo = map["volume"] {
                    sideVolumeInset(
                        info: volInfo,
                        width: insetW,
                        height: insetH,
                        active: isCardActive(volInfo),
                        pressed: isPhysicallyPressed(volInfo.codes)
                    )
                    .position(x: insetLeft + insetW / 2, y: insetCY)
                    .onHover { hoveredID = $0 ? volInfo.id : (hoveredID == volInfo.id ? nil : hoveredID) }
                    .onTapGesture { openEditor(for: volInfo) }
                }

                // Leader lines & white-ring anchor dots
                Canvas { ctx, _ in
                    func drawLine(
                        points: [CGPoint],
                        color: Color,
                        width: CGFloat,
                        dashed: Bool,
                        anchor: CGPoint?,
                        active: Bool
                    ) {
                        var p = Path()
                        guard let first = points.first else { return }
                        p.move(to: first)
                        for pt in points.dropFirst() { p.addLine(to: pt) }
                        let style = StrokeStyle(
                            lineWidth: active ? width + 0.9 : width,
                            lineCap: .round,
                            lineJoin: .round,
                            dash: dashed ? [4, 4] : []
                        )
                        ctx.stroke(p, with: .color(color.opacity(active ? 1.0 : 0.72)), style: style)

                        if let a = anchor {
                            let rad: CGFloat = active ? 4.2 : 3.3
                            let circle = Path(ellipseIn: CGRect(x: a.x - rad, y: a.y - rad, width: rad * 2, height: rad * 2))
                            ctx.fill(circle, with: .color(color))
                            ctx.stroke(circle, with: .color(.white), lineWidth: 1.5)
                        }
                    }

                    if let info = map["dpad"] {
                        drawLine(
                            points: [CGPoint(x: leftCardRight, y: dpadCY), CGPoint(x: rx(800), y: dpadCY)],
                            color: info.category.accent(palette),
                            width: 1.4,
                            dashed: true,
                            anchor: CGPoint(x: rx(800), y: dpadCY),
                            active: isCardActive(info)
                        )
                    }
                    for (id, svgAnchorX, cy) in [
                        ("back", CGFloat(806), backCY),
                        ("home", CGFloat(806), homeCY),
                        ("youtube", CGFloat(806), ytCY),
                        ("power", CGFloat(818), powerCY),
                    ] {
                        if let info = map[id] {
                            let isMagic = info.category == .magicSpeak
                            drawLine(
                                points: [CGPoint(x: leftCardRight, y: cy), CGPoint(x: rx(svgAnchorX), y: cy)],
                                color: info.category.accent(palette),
                                width: isMagic ? 1.85 : 1.35,
                                dashed: false,
                                anchor: CGPoint(x: rx(svgAnchorX), y: cy),
                                active: isCardActive(info)
                            )
                        }
                    }

                    if let info = map["ok"] {
                        let okAnchor = CGPoint(x: rx(928), y: ry(280))
                        let elbow = CGPoint(x: rx(952), y: okCY)
                        drawLine(
                            points: [okAnchor, elbow, CGPoint(x: rightCardX, y: okCY)],
                            color: info.category.accent(palette),
                            width: 1.4,
                            dashed: false,
                            anchor: okAnchor,
                            active: isCardActive(info)
                        )
                    }
                    if let info = map["volume"] {
                        let active = isCardActive(info)
                        let col = info.category.accent(palette)
                        drawLine(
                            points: [CGPoint(x: rx(1032), y: insetCY), CGPoint(x: insetLeft, y: insetCY)],
                            color: col,
                            width: 1.2,
                            dashed: true,
                            anchor: nil,
                            active: active
                        )
                        drawLine(
                            points: [CGPoint(x: insetRight, y: volCY), CGPoint(x: rightCardX, y: volCY)],
                            color: col,
                            width: 1.4,
                            dashed: false,
                            anchor: CGPoint(x: insetRight, y: volCY),
                            active: active
                        )
                    }
                    for (id, svgAnchorX, cy) in [
                        ("voice", CGFloat(994), voiceCY),
                        ("mute", CGFloat(994), muteCY),
                        ("netflix", CGFloat(994), nfCY),
                        ("input", CGFloat(982), inputCY),
                    ] {
                        if let info = map[id] {
                            let isMagic = info.category == .magicSpeak
                            drawLine(
                                points: [CGPoint(x: rx(svgAnchorX), y: cy), CGPoint(x: rightCardX, y: cy)],
                                color: info.category.accent(palette),
                                width: isMagic ? 1.85 : 1.35,
                                dashed: false,
                                anchor: CGPoint(x: rx(svgAnchorX), y: cy),
                                active: isCardActive(info)
                            )
                        }
                    }
                }
                .allowsHitTesting(false)

                // Left cards
                ForEach([
                    ("dpad", dpadCY),
                    ("back", backCY),
                    ("home", homeCY),
                    ("youtube", ytCY),
                    ("power", powerCY),
                ], id: \.0) { id, cy in
                    if let info = map[id] {
                        calloutCard(info: info, width: cardW, height: cardH)
                            .position(x: leftCardX + cardW / 2, y: cy)
                    }
                }

                // Right cards
                ForEach([
                    ("ok", okCY),
                    ("volume", volCY),
                    ("voice", voiceCY),
                    ("mute", muteCY),
                    ("netflix", nfCY),
                    ("input", inputCY),
                ], id: \.0) { id, cy in
                    if let info = map[id] {
                        calloutCard(info: info, width: cardW, height: cardH)
                            .position(x: rightCardX + cardW / 2, y: cy)
                    }
                }
            }
        }
    }

    // MARK: - Bottom Quiet Summary & Legend Strip

    private var legendBar: some View {
        let voice = binding(for: "voice")
        let back = binding(for: "0x0224")
        let home = binding(for: "0x0223")

        return HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(KeymapCategory.allCases) { cat in
                    HStack(spacing: 4.5) {
                        Circle()
                            .fill(cat.accent(palette))
                            .frame(width: 6, height: 6)
                        Text(cat.label)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(palette.inkSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(palette.subBg))
                    .overlay(Capsule().stroke(palette.cardHairline, lineWidth: palette.hairline))
                }
            }
            .fixedSize()

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Text("黑键")
                    .foregroundStyle(palette.inkMuted)
                HStack(spacing: 2.5) {
                    ForEach(Array(KeymapFormatter.friendlyPress(voice?.press ?? .none).keycaps.enumerated()), id: \.offset) { _, cap in
                        GlisseKeycap(palette: palette, text: cap, fontSize: 9.2, height: 17)
                    }
                }
                Text(KeymapFormatter.shortRole(for: voice))
                    .foregroundStyle(palette.inkSecondary)

                Text("·").foregroundStyle(palette.inkMuted.opacity(0.6))

                Text("返回")
                    .foregroundStyle(palette.inkMuted)
                HStack(spacing: 2.5) {
                    ForEach(Array(KeymapFormatter.friendlyPress(back?.press ?? .none).keycaps.enumerated()), id: \.offset) { _, cap in
                        GlisseKeycap(palette: palette, text: cap, fontSize: 9.2, height: 17)
                    }
                }
                Text(KeymapFormatter.shortRole(for: back))
                    .foregroundStyle(palette.inkSecondary)

                Text("·").foregroundStyle(palette.inkMuted.opacity(0.6))

                Text("主页")
                    .foregroundStyle(palette.inkMuted)
                HStack(spacing: 2.5) {
                    ForEach(Array(KeymapFormatter.friendlyPress(home?.press ?? .none).keycaps.enumerated()), id: \.offset) { _, cap in
                        GlisseKeycap(palette: palette, text: cap, fontSize: 9.2, height: 17)
                    }
                }
                Text(KeymapFormatter.shortRole(for: home))
                    .foregroundStyle(palette.inkSecondary)
            }
            .font(.system(size: 10.5))
            .lineLimit(1)
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glisseCard(palette, radius: 13, elevated: false)
    }

    // MARK: - Ceramic White G9N9N Hardware Vector

    @ViewBuilder
    private func remoteHardwareView(
        map: [String: KeymapCalloutInfo],
        s: CGFloat,
        rW: CGFloat,
        rH: CGFloat,
        rTop: CGFloat,
        cx: CGFloat,
        rx: (CGFloat) -> CGFloat,
        ry: (CGFloat) -> CGFloat
    ) -> some View {
        let modelTag = vm.deviceInfo.versionNumber > 0
            ? "G9N9N · \(vm.deviceInfo.versionHex)"
            : "G9N9N · 0x011B"

        ZStack(alignment: .topLeading) {
            // Side volume bump
            RoundedRectangle(cornerRadius: 6 * s, style: .continuous)
                .fill(Color(glisseHex: 0xE2E7F0))
                .overlay(RoundedRectangle(cornerRadius: 6 * s, style: .continuous).stroke(Color(glisseHex: 0xCBD4E1), lineWidth: 0.8))
                .overlay(Rectangle().fill(Color(glisseHex: 0xB6C0D0)).frame(height: 0.8).padding(.horizontal, 2))
                .frame(width: 12 * s, height: 120 * s)
                .position(x: rx(1026), y: ry(340))

            // Main ceramic pill shell
            RoundedRectangle(cornerRadius: rW / 2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white, Color(glisseHex: 0xF7F8FB), Color(glisseHex: 0xEAEEF5)],
                        startPoint: UnitPoint(x: 0.15, y: 0),
                        endPoint: UnitPoint(x: 0.85, y: 1)
                    )
                )
                .overlay(RoundedRectangle(cornerRadius: rW / 2, style: .continuous).stroke(Color(glisseHex: 0xD4DBE6), lineWidth: 1.3))
                .overlay(
                    RoundedRectangle(cornerRadius: (rW - 8 * s) / 2, style: .continuous)
                        .stroke(Color.white.opacity(0.88), lineWidth: 1.2)
                        .padding(4 * s)
                )
                .shadow(color: palette.dark ? Color.black.opacity(0.55) : Color(glisseHex: 0x1E2952, alpha: 0.15), radius: 18, x: 0, y: 12)
                .shadow(color: Color(glisseHex: 0x1E293B, alpha: 0.07), radius: 4, x: 0, y: 3)
                .frame(width: rW, height: rH)
                .position(x: cx, y: rTop + rH / 2)

            // D-Pad outer circular ring
            if let dpadInfo = map["dpad"] {
                let active = isCardActive(dpadInfo)
                let pressed = isPhysicallyPressed(dpadInfo.codes)
                let accent = dpadInfo.category.accent(palette)
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Color.white, Color(glisseHex: 0xF1F4F9), Color(glisseHex: 0xE4E9F2)],
                                center: UnitPoint(x: 0.45, y: 0.35),
                                startRadius: 2,
                                endRadius: 112 * s
                            )
                        )
                        .overlay(Circle().stroke(pressed || active ? accent : Color(glisseHex: 0xD6DCE6), lineWidth: pressed || active ? 1.8 : 1.1))
                        .overlay(Circle().stroke(Color.white.opacity(0.76), lineWidth: 1).padding(2.5 * s))

                    Image(systemName: "chevron.up")
                        .font(.system(size: max(8, 12 * s), weight: .semibold))
                        .foregroundStyle(vm.lastActiveCode == "0x0042" ? palette.accent : Color(glisseHex: 0x94A3B8))
                        .offset(y: -78 * s)
                    Image(systemName: "chevron.down")
                        .font(.system(size: max(8, 12 * s), weight: .semibold))
                        .foregroundStyle(vm.lastActiveCode == "0x0043" ? palette.accent : Color(glisseHex: 0x94A3B8))
                        .offset(y: 78 * s)
                    Image(systemName: "chevron.left")
                        .font(.system(size: max(8, 12 * s), weight: .semibold))
                        .foregroundStyle(vm.lastActiveCode == "0x0044" ? palette.accent : Color(glisseHex: 0x94A3B8))
                        .offset(x: -78 * s)
                    Image(systemName: "chevron.right")
                        .font(.system(size: max(8, 12 * s), weight: .semibold))
                        .foregroundStyle(vm.lastActiveCode == "0x0045" ? palette.accent : Color(glisseHex: 0x94A3B8))
                        .offset(x: 78 * s)
                }
                .frame(width: 204 * s, height: 204 * s)
                .position(x: cx, y: ry(308))
                .contentShape(Circle())
                .onHover { hoveredID = $0 ? "dpad" : (hoveredID == "dpad" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: dpadInfo) }
            }

            // Center OK button
            if let okInfo = map["ok"] {
                whiteRoundButton(
                    diameter: 80 * s,
                    haloColor: okInfo.category == .magicSpeak ? okInfo.category.accent(palette) : nil,
                    active: isCardActive(okInfo),
                    pressed: isPhysicallyPressed(okInfo.codes),
                    activeColor: okInfo.category.accent(palette)
                ) {
                    Text("OK")
                        .font(.system(size: max(8, 13 * s), weight: .semibold))
                        .foregroundStyle(Color(glisseHex: 0x64748B))
                }
                .position(x: cx, y: ry(308))
                .onHover { hoveredID = $0 ? "ok" : (hoveredID == "ok" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: okInfo) }
            }

            // ROW 1 Left: Back
            if let backInfo = map["back"] {
                whiteRoundButton(
                    diameter: 74 * s,
                    haloColor: backInfo.category == .magicSpeak ? backInfo.category.accent(palette) : nil,
                    active: isCardActive(backInfo),
                    pressed: isPhysicallyPressed(backInfo.codes),
                    activeColor: backInfo.category.accent(palette)
                ) {
                    Image(systemName: "arrow.left")
                        .font(.system(size: max(11, 21 * s), weight: .semibold))
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                }
                .position(x: rx(846), y: ry(478))
                .onHover { hoveredID = $0 ? "back" : (hoveredID == "back" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: backInfo) }
            }

            // ROW 1 Right: Voice Assistant black button with 4 Google dots
            if let voiceInfo = map["voice"] {
                let active = isCardActive(voiceInfo)
                let pressed = isPhysicallyPressed(voiceInfo.codes)
                let streaming = vm.isMicStreaming
                let d = 74 * s
                let haloCol = streaming ? palette.live : voiceInfo.category.accent(palette)
                ZStack {
                    if voiceInfo.category == .magicSpeak || active || streaming {
                        Circle()
                            .stroke(haloCol, lineWidth: (active || pressed || streaming) ? 2.4 : 1.9)
                            .frame(width: d + 7.5 * s, height: d + 7.5 * s)
                            .shadow(color: haloCol.opacity(0.45), radius: 4.5)
                    }
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Color(glisseHex: 0x2A2D34), Color(glisseHex: 0x111317)],
                                startPoint: UnitPoint(x: 0.2, y: 0),
                                endPoint: UnitPoint(x: 0.8, y: 1)
                            )
                        )
                        .overlay(Circle().stroke(Color(glisseHex: 0x0F172A), lineWidth: 1))
                        .shadow(color: Color.black.opacity(0.22), radius: 2.5, x: 0, y: 1.5)
                        .frame(width: d, height: d)

                    ZStack {
                        Circle().fill(Color(glisseHex: 0x4285F4)).frame(width: 17 * s, height: 17 * s).offset(x: -10 * s, y: -5 * s)
                        Circle().fill(Color(glisseHex: 0xEA4335)).frame(width: 9.6 * s, height: 9.6 * s).offset(x: 7 * s, y: -1 * s)
                        Circle().fill(Color(glisseHex: 0xFBBC05)).frame(width: 11.6 * s, height: 11.6 * s).offset(x: 7 * s, y: 11 * s)
                        Circle().fill(Color(glisseHex: 0x34A853)).frame(width: 5.6 * s, height: 5.6 * s).offset(x: 15 * s, y: -6 * s)
                    }
                }
                .scaleEffect(pressed ? 0.93 : 1.0)
                .animation(.easeOut(duration: 0.12), value: pressed)
                .position(x: rx(954), y: ry(478))
                .contentShape(Circle())
                .onHover { hoveredID = $0 ? "voice" : (hoveredID == "voice" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: voiceInfo) }
            }

            // ROW 2 Left: Home
            if let homeInfo = map["home"] {
                whiteRoundButton(
                    diameter: 74 * s,
                    haloColor: homeInfo.category == .magicSpeak ? homeInfo.category.accent(palette) : nil,
                    active: isCardActive(homeInfo),
                    pressed: isPhysicallyPressed(homeInfo.codes),
                    activeColor: homeInfo.category.accent(palette)
                ) {
                    Image(systemName: "house.fill")
                        .font(.system(size: max(10, 19 * s), weight: .semibold))
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                }
                .position(x: rx(846), y: ry(600))
                .onHover { hoveredID = $0 ? "home" : (hoveredID == "home" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: homeInfo) }
            }

            // ROW 2 Right: Mute
            if let muteInfo = map["mute"] {
                whiteRoundButton(
                    diameter: 74 * s,
                    haloColor: muteInfo.category == .magicSpeak ? muteInfo.category.accent(palette) : nil,
                    active: isCardActive(muteInfo),
                    pressed: isPhysicallyPressed(muteInfo.codes),
                    activeColor: muteInfo.category.accent(palette)
                ) {
                    Image(systemName: "speaker.slash.fill")
                        .font(.system(size: max(10, 18 * s), weight: .semibold))
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                }
                .position(x: rx(954), y: ry(600))
                .onHover { hoveredID = $0 ? "mute" : (hoveredID == "mute" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: muteInfo) }
            }

            // ROW 3 Left: YouTube
            if let ytInfo = map["youtube"] {
                whiteRoundButton(
                    diameter: 74 * s,
                    haloColor: ytInfo.category == .magicSpeak ? ytInfo.category.accent(palette) : nil,
                    active: isCardActive(ytInfo),
                    pressed: isPhysicallyPressed(ytInfo.codes),
                    activeColor: ytInfo.category.accent(palette)
                ) {
                    Text("YouTube")
                        .font(.system(size: max(6.8, 12.8 * s), weight: .heavy))
                        .tracking(-0.3)
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .position(x: rx(846), y: ry(722))
                .onHover { hoveredID = $0 ? "youtube" : (hoveredID == "youtube" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: ytInfo) }
            }

            // ROW 3 Right: NETFLIX
            if let nfInfo = map["netflix"] {
                whiteRoundButton(
                    diameter: 74 * s,
                    haloColor: nfInfo.category == .magicSpeak ? nfInfo.category.accent(palette) : nil,
                    active: isCardActive(nfInfo),
                    pressed: isPhysicallyPressed(nfInfo.codes),
                    activeColor: nfInfo.category.accent(palette)
                ) {
                    Text("NETFLIX")
                        .font(.system(size: max(6.4, 11.8 * s), weight: .heavy))
                        .tracking(0.2)
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .position(x: rx(954), y: ry(722))
                .onHover { hoveredID = $0 ? "netflix" : (hoveredID == "netflix" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: nfInfo) }
            }

            // ROW 4: Recessed pill island (Power + LED + Input)
            Capsule()
                .fill(Color(glisseHex: 0xEDF0F6))
                .overlay(Capsule().stroke(Color(glisseHex: 0xD5DCE7), lineWidth: 1))
                .frame(width: 176 * s, height: 60 * s)
                .position(x: cx, y: ry(844))

            Capsule()
                .fill(vm.isMicStreaming ? palette.live : Color(glisseHex: 0x334155))
                .frame(width: 18 * s, height: 6 * s)
                .position(x: cx, y: ry(844))

            if let powerInfo = map["power"] {
                whiteRoundButton(
                    diameter: 48 * s,
                    haloColor: powerInfo.category == .magicSpeak ? powerInfo.category.accent(palette) : nil,
                    active: isCardActive(powerInfo),
                    pressed: isPhysicallyPressed(powerInfo.codes),
                    activeColor: powerInfo.category.accent(palette)
                ) {
                    Image(systemName: "power")
                        .font(.system(size: max(8.5, 14.5 * s), weight: .semibold))
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                }
                .position(x: rx(846), y: ry(844))
                .onHover { hoveredID = $0 ? "power" : (hoveredID == "power" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: powerInfo) }
            }

            if let inputInfo = map["input"] {
                whiteRoundButton(
                    diameter: 48 * s,
                    haloColor: vm.config.mouseModeEnabled ? KeymapCategory.system.accent(palette) : nil,
                    active: isCardActive(inputInfo),
                    pressed: isPhysicallyPressed(inputInfo.codes),
                    activeColor: inputInfo.category.accent(palette)
                ) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .font(.system(size: max(8, 13.5 * s), weight: .semibold))
                        .foregroundStyle(Color(glisseHex: 0x1E293B))
                }
                .position(x: rx(954), y: ry(844))
                .onHover { hoveredID = $0 ? "input" : (hoveredID == "input" ? nil : hoveredID) }
                .onTapGesture { openEditor(for: inputInfo) }
            }

            // Etched model label
            Text(modelTag)
                .font(.system(size: max(7, 11 * s), weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(Color(glisseHex: 0x94A3B8))
                .position(x: cx, y: ry(964))
        }
    }

    private func whiteRoundButton<Content: View>(
        diameter: CGFloat,
        haloColor: Color?,
        active: Bool,
        pressed: Bool,
        activeColor: Color,
        @ViewBuilder label: () -> Content
    ) -> some View {
        ZStack {
            if let halo = haloColor {
                Circle()
                    .stroke(halo, lineWidth: (active || pressed) ? 2.2 : 1.7)
                    .frame(width: diameter + 4.5, height: diameter + 4.5)
                    .shadow(color: halo.opacity(0.35), radius: 3.5)
            } else if active || pressed {
                Circle()
                    .stroke(activeColor, lineWidth: 1.8)
                    .frame(width: diameter + 4, height: diameter + 4)
                    .shadow(color: activeColor.opacity(0.28), radius: 3)
            }
            Circle()
                .fill(
                    LinearGradient(
                        colors: pressed ? [Color(glisseHex: 0xE2E8F0), Color(glisseHex: 0xCBD5E1)] : [Color.white, Color(glisseHex: 0xF1F3F8)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    Circle().stroke(
                        haloColor != nil ? Color(glisseHex: 0xC7D2FE) : Color(glisseHex: 0xD1D8E4),
                        lineWidth: 1.0
                    )
                )
                .shadow(color: Color(glisseHex: 0x0F172A, alpha: 0.09), radius: 2, x: 0, y: 1.2)
                .frame(width: diameter, height: diameter)
            label()
        }
        .scaleEffect(pressed ? 0.93 : 1.0)
        .animation(.easeOut(duration: 0.12), value: pressed)
        .contentShape(Circle())
    }

    private func sideVolumeInset(info: KeymapCalloutInfo, width: CGFloat, height: CGFloat, active: Bool, pressed: Bool) -> some View {
        let accent = info.category.accent(palette)
        return VStack(spacing: 4) {
            ZStack {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white, Color(glisseHex: 0xEAEEF5)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay(Capsule().stroke(Color(glisseHex: 0xCBD5E1), lineWidth: 1))
                    .frame(width: width * 0.44, height: height * 0.68)

                Capsule()
                    .fill(pressed ? accent.opacity(0.20) : Color.white)
                    .overlay(Capsule().stroke(accent, lineWidth: active ? 1.8 : 1.3))
                    .frame(width: width * 0.22, height: height * 0.52)
                    .offset(x: width * 0.08)
                    .overlay(
                        VStack(spacing: 0) {
                            Text("+")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(glisseHex: 0x0F766E))
                                .frame(maxHeight: .infinity)
                            Rectangle().fill(Color(glisseHex: 0x94A3B8)).frame(width: width * 0.2, height: 0.7)
                            Text("−")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(Color(glisseHex: 0x0F766E))
                                .frame(maxHeight: .infinity)
                        }
                        .frame(height: height * 0.50)
                        .offset(x: width * 0.08)
                    )
            }
            Text("侧边键")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(palette.mintFg)
                .lineLimit(1)
        }
        .frame(width: width, height: height)
        .glisseCard(palette, radius: 12, elevated: false, hovered: active)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(active ? accent : info.category.cardStroke(palette, strong: false), lineWidth: active ? 1.4 : palette.hairline)
        )
        .scaleEffect(pressed ? 0.96 : 1.0)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Frosted Glisse Callout Card

    private func calloutCard(info: KeymapCalloutInfo, width: CGFloat, height: CGFloat) -> some View {
        let active = isCardActive(info)
        let pressed = isPhysicallyPressed(info.codes)
        let isMagic = info.category == .magicSpeak
        let accent = info.category.accent(palette)
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)

        return ZStack(alignment: info.side == .left ? .leading : .trailing) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    if let tag = info.tagText {
                        Text(tag)
                            .font(.system(size: 8.2, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.2)
                            .background(Capsule().fill(info.tagSolidBlack ? Color(glisseHex: 0x181B22) : accent))
                    }
                    Text(info.eyebrow)
                        .font(.system(size: 9.8, weight: .medium))
                        .foregroundStyle(info.category.eyebrowColor(palette))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(info.codeLabel)
                        .font(.system(size: 8.8, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.inkMuted.opacity(0.85))
                        .lineLimit(1)
                }

                HStack(alignment: .center, spacing: 6) {
                    Text(info.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        ForEach(Array(info.keycaps.enumerated()), id: \.offset) { _, cap in
                            GlisseKeycap(
                                palette: palette,
                                text: cap,
                                tone: info.badgeSolid ? .solidAccent : (isMagic ? .live : .normal),
                                fontSize: 9.6,
                                height: 19
                            )
                        }
                    }
                }

                Text(info.subtitle)
                    .font(.system(size: 9.6))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.leading, info.side == .left ? 13 : 11)
            .padding(.trailing, info.side == .right ? 13 : 11)
            .padding(.vertical, 5)
            .frame(width: width, height: height, alignment: .leading)
            .background {
                ZStack {
                    if pressed {
                        shape.fill(accent.opacity(palette.dark ? 0.24 : 0.14))
                    } else if isMagic {
                        shape.fill(
                            LinearGradient(
                                colors: palette.dark
                                    ? [.glisseRGBA(255, 255, 255, active ? 0.095 : 0.065), Color(glisseHex: 0x262B5A, alpha: active ? 0.56 : 0.40)]
                                    : [.glisseRGBA(255, 255, 255, active ? 0.84 : 0.68), Color(glisseHex: 0xEEF0FE, alpha: active ? 0.90 : 0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    } else {
                        shape.fill(active ? palette.cardHover : palette.cardBg)
                    }

                    if !palette.highContrast {
                        shape
                            .stroke(
                                LinearGradient(
                                    colors: [palette.cardTopHighlight, .clear],
                                    startPoint: .top,
                                    endPoint: UnitPoint(x: 0.5, y: 0.28)
                                ),
                                lineWidth: 0.9
                            )
                            .clipShape(shape)
                    }
                }
            }
            .overlay(
                shape.stroke(
                    info.category.cardStroke(palette, strong: active || pressed),
                    lineWidth: (active || pressed) ? 1.4 : (isMagic ? 1.0 : palette.hairline)
                )
            )
            .overlay(
                shape.stroke((palette.highContrast || active || pressed) ? .clear : palette.cardHairline, lineWidth: 0.5)
            )
            .shadow(
                color: palette.highContrast ? .clear : (
                    (active || pressed)
                        ? accent.opacity(palette.dark ? 0.30 : 0.18)
                        : palette.shadow.opacity(palette.dark ? 0.7 : 0.58)
                ),
                radius: (active || pressed) ? 10 : 7,
                x: 0,
                y: (active || pressed) ? 4 : 3
            )

            // Subtle side color indicator matching the approved poster
            Capsule()
                .fill(accent.opacity(active || pressed || isMagic ? 0.95 : 0.72))
                .frame(width: isMagic ? 3.5 : 2.8, height: max(20, height - 22))
                .padding(.horizontal, 1)
        }
        .frame(width: width, height: height)
        .contentShape(shape)
        .onHover { inside in
            hoveredID = inside ? info.id : (hoveredID == info.id ? nil : hoveredID)
            if inside {
                NSCursor.pointingHand.set()
            } else if hoveredID == nil {
                NSCursor.arrow.set()
            }
        }
        .onTapGesture {
            openEditor(for: info)
        }
        .animation(.easeOut(duration: 0.12), value: active)
    }

}

// MARK: - Frosted Quick Inline Key Editor Sheet

struct KeymapQuickEditorSheet: View {
    @ObservedObject var vm: RemoteBarViewModel
    let palette: GlissePalette
    let group: KeymapEditGroup
    let onJumpToList: (String) -> Void
    let onClose: () -> Void

    @StateObject private var recorder = ShortcutRecorder()
    @State private var selectedCode: String
    @State private var customTarget: BindingEditTarget?

    init(
        vm: RemoteBarViewModel,
        palette: GlissePalette,
        group: KeymapEditGroup,
        onJumpToList: @escaping (String) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.vm = vm
        self.palette = palette
        self.group = group
        self.onJumpToList = onJumpToList
        self.onClose = onClose
        _selectedCode = State(initialValue: group.codes.first ?? "voice")
    }

    private var currentBinding: ButtonBinding {
        vm.config.bindings.first { $0.code == selectedCode }
            ?? ButtonBinding(code: selectedCode, label: selectedCode, symbol: "button.programmable", press: .none, longPress: nil)
    }

    private func shortSubKeyTitle(_ code: String) -> String {
        switch code {
        case "0x0042": return "上 ↑"
        case "0x0043": return "下 ↓"
        case "0x0044": return "左 ←"
        case "0x0045": return "右 →"
        case "0x00E9": return "音量 +"
        case "0x00EA": return "音量 −"
        default: return code
        }
    }

    var body: some View {
        let binding = currentBinding
        ZStack {
            GlisseAuroraBackground(palette: palette, showTopRim: false)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(palette.accentSoft)
                            .frame(width: 36, height: 36)
                        Image(systemName: binding.symbol)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(palette.accentSoftFg)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(binding.label)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.text)
                        Text(binding.code == "voice" ? "ATVV · AB5E0004" : binding.code)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(palette.inkMuted)
                    }
                    Spacer()
                    GlisseIconButton(palette: palette, systemImage: "xmark", helpText: "关闭", size: 28, iconSize: 12) {
                        recorder.stop()
                        onClose()
                    }
                }

                if group.codes.count > 1 {
                    GlisseSegmentedControl(
                        palette: palette,
                        selection: $selectedCode,
                        options: group.codes.map { GlisseSegmentedOption(value: $0, title: shortSubKeyTitle($0)) }
                    )
                    .onChange(of: selectedCode) { _, _ in recorder.stop() }
                }

                VStack(spacing: 0) {
                    editorRow(title: "单击", subtitle: "常规触发", binding: binding, isLongPress: false)
                    Rectangle().fill(palette.cardHairline).frame(height: palette.hairline).padding(.horizontal, 14)
                    editorRow(title: "长按", subtitle: "≥ \(vm.config.longPressMs) ms", binding: binding, isLongPress: true)
                }
                .glisseCard(palette, radius: 14, elevated: false)

                HStack {
                    GlisseGlassButton(palette: palette, title: "在映射表定位", systemImage: "list.bullet", height: 30) {
                        recorder.stop()
                        onJumpToList(binding.code)
                    }
                    Spacer()
                    GlissePrimaryPillButton(palette: palette, title: "完成", height: 30, padX: 16) {
                        recorder.stop()
                        onClose()
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 492)
        .sheet(item: $customTarget) { target in
            CustomActionEditorSheet(
                palette: palette,
                title: "\(target.binding.label) · \(target.isLongPress ? "长按" : "单击")",
                initial: target.isLongPress ? (target.binding.longPress ?? .none) : target.binding.press,
                onSave: { newAction in
                    var updated = target.binding
                    if target.isLongPress {
                        updated.longPress = (newAction.kind == .none) ? nil : newAction
                    } else {
                        updated.press = newAction
                    }
                    vm.updateBinding(updated)
                    customTarget = nil
                },
                onCancel: { customTarget = nil }
            )
        }
        .onDisappear { recorder.stop() }
        .onExitCommand {
            if recorder.targetID != nil {
                recorder.stop()
            } else {
                onClose()
            }
        }
    }

    private func editorRow(title: String, subtitle: String, binding: ButtonBinding, isLongPress: Bool) -> some View {
        let action = isLongPress ? (binding.longPress ?? .none) : binding.press
        let recID = "guide-\(binding.code)-\(isLongPress ? "long" : "press")"
        let isRecording = (recorder.targetID == recID)

        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.inkMuted)
            }
            .frame(width: 66, alignment: .leading)

            GlisseActionPickerMenu(
                palette: palette,
                binding: binding,
                isLongPress: isLongPress,
                isRecording: isRecording,
                onStartRecord: {
                    recorder.toggle(id: recID) { captured in
                        var updated = binding
                        if isLongPress { updated.longPress = captured } else { updated.press = captured }
                        vm.updateBinding(updated)
                    }
                },
                onOpenCustom: {
                    customTarget = BindingEditTarget(binding: binding, isLongPress: isLongPress)
                },
                onSelectPreset: { presetAction in
                    var updated = binding
                    if isLongPress {
                        updated.longPress = (presetAction.kind == .none) ? nil : presetAction
                    } else {
                        updated.press = presetAction
                    }
                    vm.updateBinding(updated)
                }
            )
            .frame(maxWidth: .infinity)

            GlisseGlassButton(
                palette: palette,
                title: isRecording ? "请按键…" : "录制",
                height: 28,
                padX: 10,
                fontSize: 11.5,
                highlighted: isRecording
            ) {
                recorder.toggle(id: recID) { captured in
                    var updated = binding
                    if isLongPress { updated.longPress = captured } else { updated.press = captured }
                    vm.updateBinding(updated)
                }
            }

            GlisseIconButton(
                palette: palette,
                systemImage: "play.fill",
                helpText: "模拟执行",
                size: 28,
                iconSize: 9.5,
                bordered: true,
                disabled: action.kind == .none
            ) {
                vm.onTestAction?(action)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
