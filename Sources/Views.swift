import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Navigation Models

enum RemoteBarPage: String, CaseIterable, Identifiable {
    case overview
    case mappings
    case diagnostics
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "键位总览"
        case .mappings: return "按键映射"
        case .diagnostics: return "实时诊断"
        case .settings: return "设置"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "appletvremote.gen3"
        case .mappings: return "slider.horizontal.3"
        case .diagnostics: return "waveform.path.ecg"
        case .settings: return "gearshape"
        }
    }

    var hasSublist: Bool {
        self == .settings
    }

    static var primaryPages: [RemoteBarPage] {
        [.overview, .mappings, .diagnostics]
    }
}

enum RemoteSettingsSection: String, CaseIterable, Identifiable {
    case audio
    case controls
    case permissions
    case general

    var id: String { rawValue }

    var title: String {
        switch self {
        case .audio: return "麦克风与声卡"
        case .controls: return "飞鼠与按键"
        case .permissions: return "权限设置"
        case .general: return "通用与外观"
        }
    }

    var symbol: String {
        switch self {
        case .audio: return "mic"
        case .controls: return "cursorarrow.motionlines"
        case .permissions: return "shield"
        case .general: return "gearshape"
        }
    }

    var keywords: String {
        switch self {
        case .audio: return "麦克风 声卡 blackhole 增益 gain adpcm nibble 自动切换 回退 免提 音频"
        case .controls: return "飞鼠 按键 映射 长按 阈值 mouse delay ms"
        case .permissions: return "权限 辅助功能 蓝牙 输入监控 atvv iohid 描述文件 mobileconfig 虚拟麦 驱动 设备管理 短包 ax postevent"
        case .general: return "通用 外观 浅色 深色 主题 开机 启动 导入 导出 json 配置 恢复 默认"
        }
    }
}

enum SystemPermissionState: String {
    case granted = "已授权"
    case denied = "未授权"
    case restricted = "受限"
    case notDetermined = "未询问"
}

// MARK: - View Model

final class RemoteBarViewModel: ObservableObject {
    @Published var config: AppConfig
    @Published var deviceInfo = RemoteDeviceInfo()
    @Published var isAccessibilityTrusted = false
    @Published var isAXTrusted = false
    @Published var isPostEventTrusted = false
    @Published var bluetoothPermission: SystemPermissionState = .notDetermined
    @Published var inputMonitoringPermission: SystemPermissionState = .notDetermined
    @Published var isBluetoothLogProfileInstalled = false
    @Published var iohidOpenDenied = false
    @Published var isLogStreamRunning = false
    @Published var isLogRedacted = false
    @Published var profileVerified = false
    @Published var redactedCount = 0
    @Published var decodedLogPacketCount = 0
    @Published var iohidPacketCount = 0
    @Published var atvvState: ATVVConnectionState = .idle
    @Published var atvvCapsSummary = "待协商"
    @Published var blackHoleDeviceName: String? = nil
    @Published var currentDefaultInputName: String = "—"
    @Published var physicalInputDevices: [AudioInputDeviceOption] = []
    @Published var isMicStreaming = false
    @Published var isHandsFreeMicActive = false
    @Published var audioPacketCount = 0
    @Published var micLevel: Float = 0.0
    @Published var micDCOffset: Float = 0.0
    @Published var lastSignalText = "等待按键…"
    @Published var lastActiveCode: String? = nil
    @Published var logs: [SignalLogEntry] = []
    @Published var launchAtLogin = false
    @Published var isSkylanceDriverInstalled = false
    @Published var isSkylanceDriverActive = false
    @Published var isInstallingVirtualMic = false

    // Glisse navigation & shell state
    @Published var activePage: RemoteBarPage = .overview
    @Published var previousPage: RemoteBarPage = .overview
    @Published var settingsSection: RemoteSettingsSection = .audio
    @Published var appearanceMode: GlisseAppearanceMode = GlisseAppearanceMode.load()
    @Published var trafficLightClearance: CGFloat = GlisseMetrics.defaultClearance
    @Published var debugOpenDropdown: String? = nil
    @Published var debugPopoverDrawer: String? = nil

    var activeTab: Int {
        get {
            switch activePage {
            case .mappings: return 0
            case .overview: return 1
            case .diagnostics: return 2
            case .settings: return 3
            }
        }
        set {
            switch newValue {
            case 0: navigate(to: .mappings)
            case 1: navigate(to: .overview)
            case 2: navigate(to: .diagnostics)
            case 3: navigate(to: .settings)
            default: navigate(to: .overview)
            }
        }
    }

    var onConfigChanged: ((AppConfig) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenKeymapGuide: (() -> Void)?
    var onOpenPage: ((RemoteBarPage, RemoteSettingsSection?) -> Void)?
    var onPopoverLayoutChanged: (() -> Void)?
    var onAppearanceChanged: ((GlisseAppearanceMode) -> Void)?
    var onRestartMonitors: (() -> Void)?
    var onRequestAccessibility: (() -> Void)?
    var onOpenAccessibilitySettings: (() -> Void)?
    var onRequestInputMonitoring: (() -> Void)?
    var onOpenInputMonitoringSettings: (() -> Void)?
    var onRelaunchApp: (() -> Void)?
    var onOpenBluetoothSettings: (() -> Void)?
    var onOpenSystemBluetooth: (() -> Void)?
    var onOpenProfilesSettings: (() -> Void)?
    var onRefreshPermissions: (() -> Void)?
    var onToggleManualMic: (() -> Void)?
    var onInstallVirtualMicDriver: (() -> Void)?
    var onUninstallVirtualMicDriver: (() -> Void)?
    var onInstallMobileConfig: (() -> Void)?
    var onRevealMobileConfig: (() -> Void)?
    var onOpenConfigFile: (() -> Void)?
    var onImportConfig: (() -> Void)?
    var onExportConfig: (() -> Void)?
    var onApplyBatchProfile: ((BatchProfile) -> Void)?
    var onTestAction: ((MappedAction) -> Void)?
    var onResetDefaults: (() -> Void)?
    var onQuit: (() -> Void)?

    private static let profileVerifiedKey = "btLoggingProfileVerified"

    init(config: AppConfig) {
        self.config = config
        self.profileVerified = UserDefaults.standard.bool(forKey: Self.profileVerifiedKey)
        refreshLaunchAtLogin()
    }

    func navigate(to page: RemoteBarPage, section: RemoteSettingsSection? = nil) {
        if page == .settings && activePage != .settings {
            previousPage = activePage
        }
        if let section {
            settingsSection = section
        }
        activePage = page
    }

    func returnFromSettings() {
        guard activePage == .settings else { return }
        activePage = previousPage == .settings ? .overview : previousPage
    }

    func setAppearance(_ mode: GlisseAppearanceMode) {
        guard appearanceMode != mode else { return }
        appearanceMode = mode
        mode.save()
        onAppearanceChanged?(mode)
    }

    func toggleLightDark(currentlyDark: Bool) {
        setAppearance(currentlyDark ? .light : .dark)
    }

    func markProfileVerified(_ verified: Bool) {
        if profileVerified != verified {
            profileVerified = verified
            UserDefaults.standard.set(verified, forKey: Self.profileVerifiedKey)
        }
    }

    func appendLog(_ entry: SignalLogEntry) {
        logs.insert(entry, at: 0)
        if logs.count > 200 {
            logs.removeLast(logs.count - 200)
        }
    }

    func updateBinding(_ binding: ButtonBinding) {
        if let idx = config.bindings.firstIndex(where: { $0.code == binding.code }) {
            config.bindings[idx] = binding
        } else {
            config.bindings.append(binding)
        }
        onConfigChanged?(config)
    }

    func ensureBindingExists(code: String) -> ButtonBinding {
        if let existing = config.bindings.first(where: { $0.code == code }) {
            return existing
        }
        let added = ButtonBinding(
            code: code,
            label: "自定义按键 (\(code))",
            symbol: "button.programmable",
            press: .none,
            longPress: nil
        )
        config.bindings.append(added)
        onConfigChanged?(config)
        return added
    }

    func refreshLaunchAtLogin() {
        launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    func setLaunchAtLogin(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "—",
                rawHex: "",
                event: "开机启动设置失败: \(error.localizedDescription)",
                actionSummary: "",
                isWarning: true
            ))
        }
        refreshLaunchAtLogin()
    }

    var isBluetoothAuthorized: Bool {
        bluetoothPermission == .granted
    }

    var isBluetoothDenied: Bool {
        bluetoothPermission == .denied || bluetoothPermission == .restricted || atvvState == .unauthorized
    }

    var isInputMonitoringGranted: Bool {
        inputMonitoringPermission == .granted
    }

    var needsProfileHint: Bool {
        if isLogRedacted { return true }
        if isBluetoothLogProfileInstalled || profileVerified { return false }
        return deviceInfo.connected && deviceInfo.isKnownShortPacketBatch && decodedLogPacketCount == 0 && iohidPacketCount == 0
    }

    var needsInputMonitoringHint: Bool {
        iohidOpenDenied && !isInputMonitoringGranted && !deviceInfo.isKnownShortPacketBatch
    }

    var hasPermissionIssue: Bool {
        !isAccessibilityTrusted || isBluetoothDenied || needsProfileHint || needsInputMonitoringHint
    }

    var corePermissionsReadyCount: Int {
        (isAccessibilityTrusted ? 1 : 0) + (isBluetoothAuthorized ? 1 : 0)
    }

    var componentsReadyCount: Int {
        let keysReady = !isLogRedacted && (isBluetoothLogProfileInstalled || profileVerified || iohidPacketCount > 0)
        let micReady = isSkylanceDriverActive || blackHoleDeviceName != nil
        return (keysReady ? 1 : 0) + (micReady ? 1 : 0)
    }

    var bluetoothProfileBadgeLabel: String {
        if isLogRedacted { return "已脱敏" }
        if isBluetoothLogProfileInstalled { return "已安装" }
        if profileVerified { return "已验证" }
        return "未安装"
    }

    var normalKeyChannelLabel: String {
        if iohidPacketCount > 0 { return "IOHID 正常" }
        if decodedLogPacketCount > 0 { return "日志恢复 (\(decodedLogPacketCount))" }
        if isLogRedacted { return "已脱敏" }
        if isLogStreamRunning && (isBluetoothLogProfileInstalled || profileVerified) { return "已就绪" }
        if isBluetoothLogProfileInstalled { return "已安装" }
        if isLogStreamRunning { return "监听中" }
        return "未运行"
    }

    var isNormalKeyChannelHealthy: Bool {
        !isLogRedacted && (iohidPacketCount > 0 || decodedLogPacketCount > 0 || (isLogStreamRunning && (isBluetoothLogProfileInstalled || profileVerified)))
    }

    var accessibilityStatusLabel: String {
        if isAccessibilityTrusted { return "已授权" }
        if isAXTrusted && !isPostEventTrusted { return "需重启" }
        return "未授权"
    }

    func diagnosticSummaryText() -> String {
        let df = ISO8601DateFormatter()
        var lines: [String] = [
            "ChromecastRemote 诊断摘要 (\(df.string(from: Date())))",
            "设备: \(deviceInfo.name) | 已连接: \(deviceInfo.connected) | 厂商: \(deviceInfo.manufacturer)",
            "HID 版本: \(deviceInfo.versionHex) | 固件: \(deviceInfo.firmware) | 序列号: \(deviceInfo.serial)",
            "电量: \(deviceInfo.batteryPercent.map { "\($0)%" } ?? "未知") | 已知短包批次: \(deviceInfo.isKnownShortPacketBatch)",
            "辅助功能(AX): \(isAXTrusted) | 发送按键(PostEvent): \(isPostEventTrusted) | 蓝牙 ATVV: \(atvvState.rawValue)",
            "ATVV 能力: \(atvvCapsSummary) | 虚拟声卡: \(blackHoleDeviceName ?? "未安装") (内置驱动: \(isSkylanceDriverInstalled ? "已装" : "未装")) | 当前默认输入: \(currentDefaultInputName) | 自动切换: \(config.autoSwitchDefaultInput) (回退: \(config.fallbackInputDeviceName.isEmpty ? "自动" : config.fallbackInputDeviceName)) | 增益: \(String(format: "%.1f×", config.micGain)) | 音频包数: \(audioPacketCount) | 推流中: \(isMicStreaming) | DC偏移: \(String(format: "%.2f", micDCOffset))",
            "log stream 运行: \(isLogStreamRunning) | 描述文件曾验证: \(profileVerified) | IOHID 包数: \(iohidPacketCount) | 解码日志包: \(decodedLogPacketCount) | 脱敏包(<private>): \(redactedCount)",
            "--- 最近 30 条信号 ---",
        ]
        for item in logs.prefix(30) {
            lines.append("[\(item.channel.rawValue)] \(item.code) \(item.rawHex) -> \(item.event) \(item.actionSummary)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Inline Shortcut Recorder

final class ShortcutRecorder: ObservableObject {
    @Published var targetID: String?
    private var localMonitor: Any?
    private var lastModifier: ModifierName?
    private var lastModifierTap: Date?
    private var activeSoloMod: ModifierName?
    private var callback: ((MappedAction) -> Void)?

    func toggle(id: String, onCapture: @escaping (MappedAction) -> Void) {
        if targetID == id {
            stop()
            return
        }
        stop()
        targetID = id
        callback = onCapture
        activeSoloMod = nil
        lastModifier = nil
        lastModifierTap = nil

        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                    self.stop()
                    return nil
                }
                var mods: [String] = []
                let f = event.modifierFlags
                if f.contains(.control) { mods.append(ModifierName.control.rawValue) }
                if f.contains(.option) { mods.append(ModifierName.option.rawValue) }
                if f.contains(.shift) { mods.append(ModifierName.shift.rawValue) }
                if f.contains(.command) { mods.append(ModifierName.command.rawValue) }
                if f.contains(.function) && event.keyCode < 123 { mods.append(ModifierName.fn.rawValue) }
                let action = MappedAction(kind: .keyCombo, keyCode: event.keyCode, modifiers: mods, repeatable: false)
                self.finish(action)
                return nil
            }
            if event.type == .flagsChanged {
                guard let mod = Self.modifierFromKeyCode(event.keyCode) else { return event }
                let isDown = Self.isModifierDown(mod, flags: event.modifierFlags)
                if isDown {
                    self.activeSoloMod = mod
                } else if self.activeSoloMod == mod {
                    self.activeSoloMod = nil
                    let now = Date()
                    if self.lastModifier == mod, let prev = self.lastModifierTap, now.timeIntervalSince(prev) < 0.36 {
                        self.finish(MappedAction(kind: .doubleModifier, modifier: mod.rawValue))
                    } else {
                        self.lastModifier = mod
                        self.lastModifierTap = now
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
                            guard let self, self.targetID == id, self.lastModifier == mod,
                                  let t = self.lastModifierTap, Date().timeIntervalSince(t) >= 0.36 else { return }
                            self.finish(MappedAction(kind: .modifierTap, modifier: mod.rawValue))
                        }
                    }
                }
                return nil
            }
            return event
        }
    }

    func stop() {
        if let m = localMonitor {
            NSEvent.removeMonitor(m)
            localMonitor = nil
        }
        targetID = nil
        callback = nil
        activeSoloMod = nil
        lastModifier = nil
        lastModifierTap = nil
    }

    private func finish(_ action: MappedAction) {
        let cb = callback
        stop()
        cb?(action)
    }

    private static func modifierFromKeyCode(_ code: UInt16) -> ModifierName? {
        switch code {
        case 55: return .command
        case 54: return .rightCommand
        case 58: return .option
        case 61: return .rightOption
        case 59, 62: return .control
        case 56, 60: return .shift
        case 63: return .fn
        default: return nil
        }
    }

    private static func isModifierDown(_ mod: ModifierName, flags: NSEvent.ModifierFlags) -> Bool {
        switch mod {
        case .command, .rightCommand: return flags.contains(.command)
        case .option, .rightOption: return flags.contains(.option)
        case .control: return flags.contains(.control)
        case .shift: return flags.contains(.shift)
        case .fn: return flags.contains(.function)
        }
    }
}

// MARK: - Shared Glisse Action Picker Menu (compact, no repeated field titles)

struct GlisseActionPickerMenu: View {
    let palette: GlissePalette
    let binding: ButtonBinding
    let isLongPress: Bool
    let isRecording: Bool
    let onStartRecord: () -> Void
    let onOpenCustom: () -> Void
    let onSelectPreset: (MappedAction) -> Void

    var body: some View {
        let current = isLongPress ? (binding.longPress ?? .none) : binding.press
        let isEmpty = current.kind == .none

        GlissePopupMenu(
            palette: palette,
            style: .select,
            minWidth: 236,
            maxHeight: 330,
            entries: {
                var items: [GlisseMenuEntry] = [
                    .item(id: "rec", title: "录制快捷键 / 修饰键…", systemImage: "record.circle", action: onStartRecord),
                    .item(id: "custom", title: "自定义文本 / Shell / 应用…", systemImage: "slider.horizontal.3", action: onOpenCustom),
                    .separator(id: "sep-actions"),
                ]
                for preset in RemoteButtonCatalog.presets {
                    items.append(.item(id: preset.id, title: preset.title, checked: current == preset.action) {
                        onSelectPreset(preset.action)
                    })
                }
                return items
            }
        ) { isHovered, isOpen in
            HStack(spacing: 8) {
                Text(isRecording ? "请按键 (Esc 取消)…" : current.summary)
                    .font(.system(size: 12.5, weight: isEmpty ? .regular : .medium))
                    .foregroundStyle(isRecording ? palette.accentSoftFg : (isEmpty ? palette.inkMuted : palette.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOpen ? palette.text : palette.inkMuted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(.easeOut(duration: 0.14), value: isOpen)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: GlisseMetrics.controlRadius, style: .continuous)
                    .fill(isRecording ? palette.accentSoft : ((isHovered || isOpen) ? palette.fieldHover : palette.fieldBg))
            )
            .overlay(
                RoundedRectangle(cornerRadius: GlisseMetrics.controlRadius, style: .continuous)
                    .stroke(isRecording ? palette.accent.opacity(0.5) : (isOpen ? palette.cardBorder : palette.cardHairline), lineWidth: palette.hairline)
            )
            .contentShape(RoundedRectangle(cornerRadius: GlisseMetrics.controlRadius, style: .continuous))
        }
    }
}

// MARK: - Compact Liquid-Glass Menu Bar Popover (Glisse Proposal D)

private enum PopoverDrawerTab: String {
    case none
    case keymap
    case signals
}

struct MenuBarPopoverView: View {
    @ObservedObject var vm: RemoteBarViewModel
    @AppStorage("popoverDrawerTab") private var storedDrawerTab = PopoverDrawerTab.none.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoveringPreview = false
    @State private var hoveringQuit = false

    private var drawerTab: PopoverDrawerTab {
        if let override = vm.debugPopoverDrawer, let t = PopoverDrawerTab(rawValue: override) {
            return t
        }
        return PopoverDrawerTab(rawValue: storedDrawerTab) ?? .none
    }

    private func toggleDrawer(_ tab: PopoverDrawerTab) {
        vm.debugPopoverDrawer = nil
        let next: PopoverDrawerTab = (drawerTab == tab) ? .none : tab
        storedDrawerTab = next.rawValue
        vm.onPopoverLayoutChanged?()
    }

    private var effectiveDark: Bool {
        switch vm.appearanceMode {
        case .light: return false
        case .dark: return true
        case .system: return colorScheme == .dark
        }
    }

    private var palette: GlissePalette {
        GlissePalette(dark: effectiveDark, highContrast: contrast == .increased)
    }

    private var activeProfileShortTitle: String {
        for profile in RemoteButtonCatalog.batchProfiles {
            if profile.makeBindings() == vm.config.bindings {
                switch profile.id {
                case "default": return "日常通用"
                case "magicspeak-toggle": return "听写办公"
                case "magicspeak-ptt": return "按住说话"
                case "media-present": return "影音演示"
                case "clear-all": return "已清空"
                default: return profile.title
                }
            }
        }
        return "自定义"
    }

    private var activeProfileID: String? {
        for profile in RemoteButtonCatalog.batchProfiles {
            if profile.makeBindings() == vm.config.bindings {
                return profile.id
            }
        }
        return nil
    }

    private var isMicActive: Bool {
        vm.isMicStreaming || vm.isHandsFreeMicActive
    }

    private var currentActiveKeyLabel: String? {
        guard let code = vm.lastActiveCode else { return nil }
        return vm.config.bindings.first(where: { $0.code == code })?.label ?? code
    }

    var body: some View {
        let p = palette
        ZStack {
            if !p.highContrast {
                Image(nsImage: GlisseAmbientCache.image(dark: p.dark))
                    .resizable()
                    .interpolation(.high)
                    .opacity(p.dark ? 0.58 : 0.78)
                    .ignoresSafeArea()
            } else {
                p.background.ignoresSafeArea()
            }

            VStack(alignment: .leading, spacing: 10) {
                heroHardwareCard(p)
                bentoControlGrid(p)
                audioRouteStrip(p)

                if vm.hasPermissionIssue {
                    permissionBanner(p)
                }

                drawerSection(p)
                footerBar(p)
            }
            .padding(12)
        }
        .frame(width: 348)
        .fixedSize(horizontal: false, vertical: true)
        .preferredColorScheme(vm.appearanceMode.swiftUIColorScheme)
        .onChange(of: vm.config.micBridgeEnabled) { _, _ in vm.onPopoverLayoutChanged?() }
        .onChange(of: vm.needsProfileHint) { _, _ in vm.onPopoverLayoutChanged?() }
        .onChange(of: vm.hasPermissionIssue) { _, _ in vm.onPopoverLayoutChanged?() }
        .onChange(of: storedDrawerTab) { _, _ in vm.onPopoverLayoutChanged?() }
    }

    // MARK: - 1. Asymmetric Live Hardware Hero Card

    private func heroHardwareCard(_ p: GlissePalette) -> some View {
        HStack(spacing: 12) {
            Button {
                vm.onOpenPage?(.overview, nil)
            } label: {
                LiveMiniRemoteView(
                    palette: p,
                    connected: vm.deviceInfo.connected || vm.atvvState == .ready,
                    isStreaming: isMicActive,
                    isMouseMode: vm.config.mouseModeEnabled,
                    activeCode: vm.lastActiveCode
                )
            }
            .buttonStyle(.plain)
            .help("打开交互式键位总览")

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(vm.deviceInfo.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                HStack(spacing: 6) {
                    GlisseLiveDot(
                        color: isMicActive ? p.live : ((vm.deviceInfo.connected || vm.atvvState == .ready) ? p.success : p.inkMuted),
                        size: 6,
                        pulse: isMicActive
                    )
                    if let keyName = currentActiveKeyLabel {
                        Text(keyName)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.accentSoftFg)
                            .lineLimit(1)
                    } else if isMicActive {
                        Text("收音中")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.live)
                    } else if vm.deviceInfo.connected {
                        Text("已连接 · \(vm.deviceInfo.versionHex)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(p.inkSecondary)
                            .lineLimit(1)
                    } else if vm.atvvState == .ready {
                        Text("ATVV 待命")
                            .font(.system(size: 11))
                            .foregroundStyle(p.inkSecondary)
                    } else {
                        Text("休眠 · 按任意键唤醒")
                            .font(.system(size: 10.8))
                            .foregroundStyle(p.inkMuted)
                            .lineLimit(1)
                    }
                }

                // Compact live battery bar capsule (when available) or firmware chip
                HStack(spacing: 6) {
                    if let batt = vm.deviceInfo.batteryPercent {
                        batteryGaugeCapsule(p, percent: batt)
                    }
                    if !vm.deviceInfo.firmware.isEmpty {
                        Text("FW \(vm.deviceInfo.firmware)")
                            .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.inkMuted)
                            .padding(.horizontal, 6)
                            .frame(height: 17)
                            .background(Capsule().fill(p.fieldBg))
                    } else if vm.deviceInfo.batteryPercent == nil {
                        Text(vm.isSkylanceDriverActive ? "Skylance 驱动" : (vm.blackHoleDeviceName ?? "无虚拟麦"))
                            .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.inkMuted)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .frame(height: 17)
                            .background(Capsule().fill(p.fieldBg))
                    }
                }
            }

            VStack(spacing: 6) {
                GlisseIconButton(
                    palette: p,
                    systemImage: p.dark ? "moon.fill" : "sun.max.fill",
                    helpText: p.dark ? "切换浅色" : "切换深色",
                    size: 25,
                    iconSize: 11.2,
                    bordered: true
                ) {
                    vm.toggleLightDark(currentlyDark: p.dark)
                }

                GlissePopupMenu(
                    palette: p,
                    style: .action,
                    minWidth: 168,
                    alignTrailing: true,
                    entries: { popoverMoreEntries() }
                ) { hovered, isOpen in
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle((hovered || isOpen) ? p.text : p.inkSecondary)
                        .frame(width: 25, height: 25)
                        .background(
                            Circle().fill((hovered || isOpen) ? p.fieldHover : p.fieldBg)
                        )
                        .overlay(
                            Circle().stroke(p.cardHairline, lineWidth: p.hairline)
                        )
                }
            }
        }
        .padding(11)
        .glisseCard(p, radius: 17, elevated: true)
    }

    private func popoverMoreEntries() -> [GlisseMenuEntry] {
        [
            .item(id: "permissions", title: "权限设置…", systemImage: "shield") {
                vm.onOpenPage?(.settings, .permissions)
            },
            .item(id: "settings", title: "打开设置…", systemImage: "gearshape") {
                vm.onOpenPage?(.settings, .audio)
            },
            .item(id: "mappings", title: "编辑全部键位…", systemImage: "slider.horizontal.3") {
                vm.onOpenPage?(.mappings, nil)
            },
            .separator(id: "sep-1"),
            .item(id: "restart", title: "重启全部监听", systemImage: "arrow.clockwise") {
                vm.onRestartMonitors?()
            },
        ]
    }

    private func batteryGaugeCapsule(_ p: GlissePalette, percent: Int) -> some View {
        let clamped = max(0, min(100, percent))
        let fill: Color = clamped <= 20 ? p.warning : p.success
        return HStack(spacing: 4.5) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(p.dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                    .frame(width: 22, height: 5.5)
                Capsule()
                    .fill(fill)
                    .frame(width: max(3, 22 * CGFloat(clamped) / 100.0), height: 5.5)
            }
            Text("\(clamped)%")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.inkSecondary)
        }
        .padding(.horizontal, 6.5)
        .frame(height: 17)
        .background(Capsule().fill(p.fieldBg))
        .overlay(Capsule().stroke(p.cardHairline, lineWidth: p.hairline))
    }

    // MARK: - 2. Control Center 2×2 Tactile Bento Grid

    private func bentoControlGrid(_ p: GlissePalette) -> some View {
        let cols = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
        return LazyVGrid(columns: cols, spacing: 8) {
            // Tile 1: Key Mapping Master Switch
            bentoTile(
                p,
                icon: "command",
                title: "按键映射",
                subtitle: vm.config.enabled ? "运行中" : "已暂停",
                isActive: vm.config.enabled,
                tint: p.accent
            ) {
                vm.config.enabled.toggle()
                vm.onConfigChanged?(vm.config)
            }

            // Tile 2: Air Mouse Mode
            bentoTile(
                p,
                icon: "cursorarrow.motionlines",
                title: "飞鼠模式",
                subtitle: vm.config.mouseModeEnabled ? "方向控光标" : "未开启",
                isActive: vm.config.mouseModeEnabled,
                tint: p.dark ? p.mint : Color(glisseHex: 0x0F9D85)
            ) {
                vm.config.mouseModeEnabled.toggle()
                vm.onConfigChanged?(vm.config)
            }

            // Tile 3: Voice Mic Quick Push / Install Driver
            bentoMicTile(p)

            // Tile 4: Instant Batch Profile Switcher (frosted GlissePopupMenu)
            bentoProfileTile(p)
        }
    }

    private func bentoTile(
        _ p: GlissePalette,
        icon: String,
        title: String,
        subtitle: String,
        isActive: Bool,
        tint: Color,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isActive ? tint : (p.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)))
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isActive ? Color.white : (disabled ? p.inkMuted.opacity(0.5) : p.inkSecondary))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.2, weight: .semibold))
                        .foregroundStyle(disabled ? p.inkMuted : p.text)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.4, weight: .medium))
                        .foregroundStyle(isActive ? tint : p.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        isActive
                            ? tint.opacity(p.dark ? 0.18 : 0.11)
                            : p.cardBg
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(
                        isActive ? tint.opacity(p.dark ? 0.45 : 0.34) : p.cardBorder,
                        lineWidth: isActive ? 0.9 : p.hairline
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func bentoMicTile(_ p: GlissePalette) -> some View {
        let missingDriver = vm.blackHoleDeviceName == nil
        let canToggleMic = !missingDriver && vm.atvvState == .ready && vm.config.micBridgeEnabled
        let subtitle: String = {
            if vm.isInstallingVirtualMic { return "安装中…" }
            if missingDriver { return "点此安装驱动" }
            if !vm.config.micBridgeEnabled { return "桥接已关" }
            if isMicActive { return "点此停止" }
            return vm.atvvState == .ready ? "点此开麦" : "等待 ATVV"
        }()
        let activeTint: Color = isMicActive ? p.live : (missingDriver ? p.accent : p.inkSecondary)
        let isHighlighted = isMicActive || missingDriver

        return Button {
            if missingDriver {
                vm.onInstallVirtualMicDriver?()
            } else if !vm.config.micBridgeEnabled {
                vm.config.micBridgeEnabled = true
                vm.onConfigChanged?(vm.config)
            } else if canToggleMic {
                vm.onToggleManualMic?()
            } else {
                vm.onOpenPage?(.settings, .audio)
            }
        } label: {
            ZStack(alignment: .bottom) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(
                                isMicActive
                                    ? p.live
                                    : (missingDriver
                                       ? p.accent
                                       : (canToggleMic
                                          ? p.accent.opacity(p.dark ? 0.24 : 0.14)
                                          : (p.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))))
                            )
                            .frame(width: 32, height: 32)
                        Image(systemName: missingDriver ? "arrow.down.circle.fill" : (isMicActive ? "stop.fill" : "mic.fill"))
                            .font(.system(size: isMicActive ? 11.5 : 13.5, weight: .semibold))
                            .foregroundStyle(isHighlighted ? Color.white : (canToggleMic ? p.accentSoftFg : p.inkMuted))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isMicActive ? "正在收音" : (missingDriver ? "虚拟麦" : "遥控收音"))
                            .font(.system(size: 12.2, weight: .semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 10.4, weight: .medium))
                            .foregroundStyle(isHighlighted ? activeTint : p.inkMuted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Embedded live level meter bar along bottom edge when streaming
                if isMicActive {
                    GeometryReader { geo in
                        let level = max(0.08, min(1.0, CGFloat(vm.micLevel * 2.4)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.live.opacity(0.18))
                            Capsule()
                                .fill(LinearGradient(colors: [p.mint, p.live], startPoint: .leading, endPoint: .trailing))
                                .frame(width: geo.size.width * level)
                                .animation(.linear(duration: 0.08), value: vm.micLevel)
                        }
                    }
                    .frame(height: 3)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 5)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(
                        isMicActive
                            ? p.live.opacity(p.dark ? 0.20 : 0.11)
                            : (missingDriver ? p.accent.opacity(p.dark ? 0.16 : 0.09) : p.cardBg)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke(
                        isHighlighted ? activeTint.opacity(p.dark ? 0.48 : 0.36) : p.cardBorder,
                        lineWidth: isHighlighted ? 0.9 : p.hairline
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(vm.isInstallingVirtualMic)
    }

    private func bentoProfileTile(_ p: GlissePalette) -> some View {
        let currentID = activeProfileID
        return GlissePopupMenu(
            palette: p,
            style: .select,
            minWidth: 224,
            alignTrailing: true,
            entries: {
                RemoteButtonCatalog.batchProfiles.map { profile in
                    .item(id: profile.id, title: profile.title, checked: currentID == profile.id) {
                        vm.onApplyBatchProfile?(profile)
                    }
                }
            }
        ) { hovered, isOpen in
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill((hovered || isOpen) ? p.accent.opacity(0.18) : (p.dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)))
                        .frame(width: 32, height: 32)
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle((hovered || isOpen) ? p.accentSoftFg : p.inkSecondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        Text("预设方案")
                            .font(.system(size: 12.2, weight: .semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(p.inkMuted)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    }
                    Text(activeProfileShortTitle)
                        .font(.system(size: 10.4, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill((hovered || isOpen) ? p.cardHover : p.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .stroke((hovered || isOpen) ? p.accent.opacity(0.32) : p.cardBorder, lineWidth: p.hairline)
            )
        }
    }

    // MARK: - 3. Single-Row Audio Route Strip

    private func audioRouteStrip(_ p: GlissePalette) -> some View {
        HStack(spacing: 7) {
            Button {
                vm.onOpenPage?(.settings, .audio)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isMicActive ? p.live : (vm.isSkylanceDriverActive ? p.success : p.inkMuted))
                    Text(vm.isMicStreaming ? (vm.blackHoleDeviceName ?? "虚拟麦") : vm.currentDefaultInputName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("前往麦克风与声卡设置")

            Spacer(minLength: 4)

            if vm.blackHoleDeviceName != nil && !vm.isSkylanceDriverInstalled {
                Button {
                    vm.onInstallVirtualMicDriver?()
                } label: {
                    Text(vm.isInstallingVirtualMic ? "安装中…" : "切自研驱动")
                        .font(.system(size: 9.8, weight: .semibold))
                        .foregroundStyle(p.accentSoftFg)
                        .padding(.horizontal, 7)
                        .frame(height: 21)
                        .background(Capsule().fill(p.accentSoft))
                }
                .buttonStyle(.plain)
                .disabled(vm.isInstallingVirtualMic)
                .fixedSize(horizontal: true, vertical: false)
            }

            Button {
                vm.config.autoSwitchDefaultInput.toggle()
                vm.onConfigChanged?(vm.config)
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(vm.config.autoSwitchDefaultInput ? p.accent : p.inkMuted.opacity(0.45))
                        .frame(width: 5.5, height: 5.5)
                    Text("自动切麦")
                        .font(.system(size: 10.2, weight: .medium))
                        .foregroundStyle(vm.config.autoSwitchDefaultInput ? p.text : p.inkMuted)
                }
                .padding(.horizontal, 8)
                .frame(height: 21)
                .background(
                    Capsule().fill(
                        vm.config.autoSwitchDefaultInput
                            ? p.accent.opacity(p.dark ? 0.20 : 0.12)
                            : p.fieldBg
                    )
                )
                .overlay(
                    Capsule().stroke(
                        vm.config.autoSwitchDefaultInput ? p.accent.opacity(0.32) : p.cardHairline,
                        lineWidth: p.hairline
                    )
                )
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .glisseSubCard(p, radius: 12)
    }

    // MARK: - 4. Actionable Permission Banner (only when needed)

    private func permissionBanner(_ p: GlissePalette) -> some View {
        VStack(spacing: 0) {
            if !vm.isAccessibilityTrusted {
                issueRow(
                    p,
                    title: "辅助功能",
                    status: vm.accessibilityStatusLabel,
                    actionTitle: vm.isAXTrusted ? "重启" : "授权"
                ) {
                    if vm.isAXTrusted && !vm.isPostEventTrusted {
                        vm.onRelaunchApp?()
                    } else {
                        vm.onRequestAccessibility?()
                    }
                }
            }
            if vm.isBluetoothDenied {
                if !vm.isAccessibilityTrusted { rowDivider(p) }
                issueRow(p, title: "蓝牙 ATVV", status: vm.bluetoothPermission.rawValue, actionTitle: "去设置") {
                    vm.onOpenPage?(.settings, .permissions)
                }
            }
            if vm.needsInputMonitoringHint {
                if !vm.isAccessibilityTrusted || vm.isBluetoothDenied { rowDivider(p) }
                issueRow(p, title: "输入监控", status: vm.inputMonitoringPermission.rawValue, actionTitle: "去设置") {
                    vm.onOpenPage?(.settings, .permissions)
                }
            }
            if vm.needsProfileHint {
                if !vm.isAccessibilityTrusted || vm.isBluetoothDenied || vm.needsInputMonitoringHint { rowDivider(p) }
                issueRow(
                    p,
                    title: "蓝牙描述文件",
                    status: vm.isLogRedacted ? "已脱敏" : "未安装",
                    actionTitle: "去设置"
                ) {
                    vm.onOpenPage?(.settings, .permissions)
                }
            }
        }
        .glisseCard(p, radius: 12, elevated: false)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(p.warning.opacity(0.45), lineWidth: p.hairline)
        )
    }

    // MARK: - 5. Expandable Segmented Drawer (速查 | 信号)

    private func drawerSection(_ p: GlissePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                drawerPill(p, title: "速查图", icon: "map", active: drawerTab == .keymap) {
                    toggleDrawer(.keymap)
                }
                drawerPill(p, title: "实时信号", icon: "waveform.path.ecg", active: drawerTab == .signals) {
                    toggleDrawer(.signals)
                }
                Spacer(minLength: 4)
                if drawerTab == .keymap {
                    Button {
                        vm.onOpenPage?(.overview, nil)
                    } label: {
                        HStack(spacing: 2.5) {
                            Text("大图")
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .font(.system(size: 10.2, weight: .medium))
                        .foregroundStyle(p.accentSoftFg)
                    }
                    .buttonStyle(.plain)
                } else if drawerTab == .signals {
                    Button {
                        vm.onOpenPage?(.diagnostics, nil)
                    } label: {
                        HStack(spacing: 2.5) {
                            Text("诊断")
                            Image(systemName: "arrow.up.forward")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .font(.system(size: 10.2, weight: .medium))
                        .foregroundStyle(p.accentSoftFg)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(vm.lastSignalText)
                        .font(.system(size: 9.8, design: .monospaced))
                        .foregroundStyle(p.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }

            if drawerTab == .keymap {
                // Live 3-key MagicSpeak summary chips pulled directly from current bindings
                HStack(spacing: 6) {
                    shortcutMiniPill(p, label: "语音", code: "voice")
                    shortcutMiniPill(p, label: "返回", code: "0x0224")
                    shortcutMiniPill(p, label: "主页", code: "0x0223")
                }

                if let guideImage = KeymapGuideAsset.cachedPNG {
                    Button {
                        vm.onOpenPage?(.overview, nil)
                    } label: {
                        ZStack(alignment: .bottom) {
                            Image(nsImage: guideImage)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .stroke(hoveringPreview ? p.accent.opacity(0.75) : p.cardHairline, lineWidth: hoveringPreview ? 1.2 : 0.6)
                                )
                            if hoveringPreview {
                                Text("打开交互式键位图")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 3.5)
                                    .background(Capsule().fill(Color.black.opacity(0.72)))
                                    .padding(.bottom, 7)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringPreview = $0 }
                }
            } else if drawerTab == .signals {
                let recent = Array(vm.logs.prefix(4))
                if recent.isEmpty {
                    HStack {
                        Spacer()
                        Text("暂无按键或蓝牙信号")
                            .font(.system(size: 11))
                            .foregroundStyle(p.inkMuted)
                        Spacer()
                    }
                    .padding(.vertical, 14)
                } else {
                    VStack(spacing: 4) {
                        ForEach(recent) { entry in
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(entry.isWarning ? p.warning : (entry.channel == .atvv ? p.accent : p.success))
                                    .frame(width: 5, height: 5)
                                Text(entry.code)
                                    .font(.system(size: 9.8, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(p.inkSecondary)
                                    .frame(width: 44, alignment: .leading)
                                    .lineLimit(1)
                                Text(entry.event)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(p.text)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(entry.actionSummary.isEmpty ? Self.timeFmt.string(from: entry.timestamp) : entry.actionSummary)
                                    .font(.system(size: 9.8, design: .monospaced))
                                    .foregroundStyle(p.inkMuted)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(p.fieldBg))
                        }
                    }
                }
            }
        }
        .padding(9)
        .glisseCard(p, radius: 14, elevated: false)
    }

    private static let timeFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private func drawerPill(_ p: GlissePalette, title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9.8, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.6, weight: .semibold))
            }
            .foregroundStyle(active ? Color.white : p.inkSecondary)
            .padding(.horizontal, 9)
            .frame(height: 23)
            .background(Capsule().fill(active ? p.accent : p.fieldBg))
            .overlay(Capsule().stroke(active ? Color.clear : p.cardHairline, lineWidth: p.hairline))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func shortcutMiniPill(_ p: GlissePalette, label: String, code: String) -> some View {
        let summary = vm.config.bindings.first(where: { $0.code == code })?.press.summary ?? "—"
        return VStack(alignment: .leading, spacing: 1.5) {
            Text(label)
                .font(.system(size: 9.2, weight: .medium))
                .foregroundStyle(p.inkMuted)
            Text(summary)
                .font(.system(size: 10.2, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.fieldBg))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(p.cardHairline, lineWidth: p.hairline))
    }

    // MARK: - 6. Whisper-Clean Docked Footer

    private func footerBar(_ p: GlissePalette) -> some View {
        HStack(spacing: 6) {
            Button {
                vm.onOpenPage?(.settings, .permissions)
            } label: {
                HStack(spacing: 7) {
                    statusMicroDot(p, label: "AX", ok: vm.isAccessibilityTrusted, warn: !vm.isAccessibilityTrusted)
                    statusMicroDot(p, label: "ATVV", ok: vm.atvvState == .ready, warn: vm.isBluetoothDenied)
                    statusMicroDot(p, label: "14键", ok: vm.isNormalKeyChannelHealthy, warn: vm.isLogRedacted)
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Capsule().fill(p.fieldBg))
                .overlay(Capsule().stroke(p.cardHairline, lineWidth: p.hairline))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .help("查看权限与通道状态")

            Spacer(minLength: 4)

            Button {
                vm.onQuit?()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 9.8, weight: .semibold))
                    Text("退出")
                        .font(.system(size: 11.0, weight: .medium))
                }
                .foregroundStyle(hoveringQuit ? p.live : p.inkSecondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(
                    Capsule().fill(hoveringQuit ? p.live.opacity(p.dark ? 0.18 : 0.11) : p.fieldBg)
                )
                .overlay(
                    Capsule().stroke(hoveringQuit ? p.live.opacity(0.36) : p.cardHairline, lineWidth: p.hairline)
                )
                .animation(.easeOut(duration: 0.14), value: hoveringQuit)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .onHover { hoveringQuit = $0 }
            .help("退出 ChromecastRemote (⌘Q)")

            GlissePrimaryPillButton(
                palette: p,
                title: "打开主窗口",
                systemImage: "macwindow",
                height: 28,
                padX: 11,
                fontSize: 11.2
            ) {
                vm.onOpenPage?(.overview, nil)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func statusMicroDot(_ p: GlissePalette, label: String, ok: Bool, warn: Bool) -> some View {
        HStack(spacing: 3.5) {
            Circle()
                .fill(ok ? p.success : (warn ? p.warning : p.inkMuted.opacity(0.45)))
                .frame(width: 5.5, height: 5.5)
            Text(label)
                .font(.system(size: 10.0, weight: .medium, design: .monospaced))
                .foregroundStyle(ok ? p.inkSecondary : (warn ? p.warning : p.inkMuted))
        }
    }

    private func rowDivider(_ p: GlissePalette) -> some View {
        Rectangle()
            .fill(p.cardHairline)
            .frame(height: p.hairline)
            .padding(.horizontal, 11)
    }

    private func issueRow(_ p: GlissePalette, title: String, status: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 7) {
            Circle().fill(p.warning).frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 11.2, weight: .medium))
                .foregroundStyle(p.text)
            Spacer()
            Text(status)
                .font(.system(size: 10.4))
                .foregroundStyle(p.warning)
            GlisseGlassButton(palette: p, title: actionTitle, height: 21, padX: 8, fontSize: 10.2, action: action)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 6.5)
    }
}

// MARK: - Unified Main Window (MagicSpeak Glisse Proposal D Edge-to-Edge Shell)

struct SettingsWindowView: View {
    @ObservedObject var vm: RemoteBarViewModel
    @StateObject private var recorder = ShortcutRecorder()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Namespace private var railNS
    @Namespace private var settingsNavNS

    // Mappings page state
    @State private var mappingCategoryFilter: String = "all"
    @State private var mappingQuery: String = ""
    @State private var scrollTargetCode: String?
    @State private var editingSheet: BindingEditTarget?
    @FocusState private var mappingSearchFocused: Bool

    // Diagnostics page state
    @State private var diagChannelFilter: String = "all"
    @State private var copiedDiagRecently = false

    // Settings split-pane state
    @State private var settingsQuery: String = ""
    @FocusState private var settingsSearchFocused: Bool

    // Left rail hover tooltip
    @State private var hoveredRailID: String?

    private var effectiveDark: Bool {
        switch vm.appearanceMode {
        case .light: return false
        case .dark: return true
        case .system: return colorScheme == .dark
        }
    }

    private var palette: GlissePalette {
        GlissePalette(dark: effectiveDark, highContrast: contrast == .increased)
    }

    var body: some View {
        let p = palette
        let hasSublist = vm.activePage.hasSublist

        ZStack(alignment: .topLeading) {
            // Canonical Proposal D full-bleed ambient aurora (0 DIP outer gap)
            GlisseAuroraBackground(palette: p, showTopRim: true)

            HStack(spacing: 0) {
                // Stationary 56 DIP full-bleed left icon rail
                leftIconRail(p, hasSublist: hasSublist)
                    .zIndex(20)

                // Active page canvas
                Group {
                    switch vm.activePage {
                    case .overview:
                        overviewPage(p)
                    case .mappings:
                        mappingsPage(p)
                    case .diagnostics:
                        diagnosticsPage(p)
                    case .settings:
                        settingsSplitPage(p)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Hidden keyboard shortcuts (⌘1 / ⌘2 / ⌘3 / ⌘, / /)
            keyboardShortcutBridge
        }
        .frame(minWidth: 860, minHeight: 580)
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(vm.appearanceMode.swiftUIColorScheme)
        .sheet(item: $editingSheet) { target in
            CustomActionEditorSheet(
                palette: p,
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
                    editingSheet = nil
                },
                onCancel: { editingSheet = nil }
            )
        }
        .onDisappear {
            recorder.stop()
            GlisseDropdownCoordinator.shared.dismiss()
        }
        .onChange(of: vm.activePage) { _, _ in
            recorder.stop()
            GlisseDropdownCoordinator.shared.dismiss()
        }
        .onExitCommand {
            if recorder.targetID != nil {
                recorder.stop()
            } else if vm.activePage == .settings {
                withAnimation(.easeOut(duration: 0.16)) { vm.returnFromSettings() }
            }
        }
    }

    private var keyboardShortcutBridge: some View {
        Group {
            Button("") { vm.navigate(to: .overview) }.keyboardShortcut("1", modifiers: .command)
            Button("") { vm.navigate(to: .mappings) }.keyboardShortcut("2", modifiers: .command)
            Button("") { vm.navigate(to: .diagnostics) }.keyboardShortcut("3", modifiers: .command)
            Button("") { vm.navigate(to: .settings) }.keyboardShortcut(",", modifiers: .command)
            Button("") {
                if vm.activePage == .mappings {
                    mappingSearchFocused = true
                } else if vm.activePage == .settings {
                    settingsSearchFocused = true
                }
            }.keyboardShortcut("/", modifiers: [])
        }
        .labelsHidden()
        .opacity(0.001)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
    }

    // MARK: - Stationary 56 DIP Edge-to-Edge Left Rail (MagicSpeak 1:1)

    private func leftIconRail(_ p: GlissePalette, hasSublist: Bool) -> some View {
        VStack(spacing: 0) {
            // Clear 52 DIP traffic-light band (zero horizontal rule)
            WindowDragArea()
                .frame(height: GlisseMetrics.topBandHeight)

            // Primary page buttons with gliding neutral circular glass thumb
            VStack(spacing: 8) {
                ForEach(RemoteBarPage.primaryPages) { page in
                    let active = vm.activePage == page
                    let showLiveDot = (page == .diagnostics && vm.isMicStreaming)
                    let showWarnDot = (page == .diagnostics && !vm.isMicStreaming && vm.isLogRedacted)
                    railButton(
                        p,
                        id: page.rawValue,
                        systemImage: page.symbol,
                        label: page.title,
                        size: 38,
                        iconSize: 17.5,
                        active: active,
                        useGlidingThumb: true,
                        dotColor: showLiveDot ? p.live : (showWarnDot ? p.warning : nil),
                        dotPulse: showLiveDot
                    ) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            vm.navigate(to: page)
                        }
                    }
                }
            }
            .padding(.top, 2)

            Spacer(minLength: 12)
                .background(WindowDragArea())

            // Bottom footer (22 DIP centered hairline + restart, appearance, settings)
            VStack(spacing: 6) {
                Rectangle()
                    .fill(p.railSep)
                    .frame(width: 22, height: p.hairline)
                    .padding(.bottom, 6)

                railButton(
                    p,
                    id: "restart",
                    systemImage: "arrow.clockwise",
                    label: "重启监听",
                    size: 36,
                    iconSize: 15,
                    active: false,
                    useGlidingThumb: false,
                    dotColor: nil,
                    dotPulse: false
                ) {
                    vm.onRestartMonitors?()
                }

                railButton(
                    p,
                    id: "appearance",
                    systemImage: p.dark ? "moon" : "sun.max",
                    label: p.dark ? "切换浅色" : "切换深色",
                    size: 36,
                    iconSize: 15.5,
                    active: false,
                    useGlidingThumb: false,
                    dotColor: nil,
                    dotPulse: false
                ) {
                    vm.toggleLightDark(currentlyDark: p.dark)
                }

                railButton(
                    p,
                    id: "settings",
                    systemImage: "gearshape",
                    label: "设置",
                    size: 36,
                    iconSize: 15.5,
                    active: vm.activePage == .settings,
                    useGlidingThumb: false,
                    dotColor: vm.hasPermissionIssue ? p.live : nil,
                    dotPulse: false
                ) {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        if vm.activePage == .settings {
                            vm.returnFromSettings()
                        } else {
                            vm.navigate(to: .settings)
                        }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .frame(width: GlisseMetrics.railWidth)
        .frame(maxHeight: .infinity)
        // Single-pane: transparent (zero tint seam between yellow/green dots).
        // Split-pane: continuous SidebarBg seamlessly unified with the 204 DIP sublist.
        .background(hasSublist ? p.sidebarBg : Color.clear)
        .overlay(GlisseFadedRailDivider(palette: p))
    }

    private func railButton(
        _ p: GlissePalette,
        id: String,
        systemImage: String,
        label: String,
        size: CGFloat,
        iconSize: CGFloat,
        active: Bool,
        useGlidingThumb: Bool,
        dotColor: Color?,
        dotPulse: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let hovered = hoveredRailID == id

        return Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if id == RemoteBarPage.overview.rawValue {
                        RemoteMiniGlyph(active: active, size: iconSize + 1.0)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: iconSize, weight: active ? .medium : .regular))
                    }
                }
                    .foregroundStyle((active || hovered) ? p.text : p.inkMuted)
                    .frame(width: size, height: size)
                    .background {
                        if active && useGlidingThumb {
                            Circle()
                                .fill(p.activeBg)
                                .overlay(Circle().stroke(p.highContrast ? p.sidebarBorder : p.segHighlight.opacity(p.dark ? 0.32 : 0.9), lineWidth: p.hairline))
                                .shadow(color: p.highContrast ? .clear : p.shadow.opacity(0.75), radius: 7, x: 0, y: 2.5)
                                .matchedGeometryEffect(id: "railActiveCircle", in: railNS)
                        } else if active {
                            Circle()
                                .fill(p.activeBg)
                                .overlay(Circle().stroke(p.highContrast ? p.sidebarBorder : p.segHighlight.opacity(p.dark ? 0.32 : 0.9), lineWidth: p.hairline))
                                .shadow(color: p.highContrast ? .clear : p.shadow.opacity(0.75), radius: 6, x: 0, y: 2)
                        } else if hovered {
                            Circle().fill(p.rowHover)
                        }
                    }

                if let dot = dotColor {
                    GlisseLiveDot(color: dot, size: 6, pulse: dotPulse)
                        .padding(1.5)
                        .background(Circle().fill(p.dark ? Color(glisseHex: 0x171920) : Color(glisseHex: 0xEBF0FA)))
                        .offset(x: -5, y: 5)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .onHover { inside in
            hoveredRailID = inside ? id : (hoveredRailID == id ? nil : hoveredRailID)
        }
        .overlay(alignment: .leading) {
            if hovered {
                Text(label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.background)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(p.text))
                    .shadow(color: Color.black.opacity(0.22), radius: 6, x: 0, y: 2)
                    .offset(x: size + 8)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Page 1: Overview & Interactive Keymap (Single-Pane Edge-to-Edge)

    private func overviewPage(_ p: GlissePalette) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 12) {
                // MagicSpeak-style compact Pulse Status Strip right below the 52 DIP floating toolbar
                overviewPulseStrip(p)
                    .padding(.horizontal, 24)
                    .padding(.top, GlisseMetrics.scrollBodyTop)

                // Hero interactive live G9N9N keymap
                KeymapGuideStageView(
                    vm: vm,
                    palette: p,
                    onJumpToList: { code in
                        mappingCategoryFilter = "all"
                        mappingQuery = ""
                        scrollTargetCode = code
                        vm.lastActiveCode = code
                        vm.navigate(to: .mappings)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                            if vm.lastActiveCode == code { vm.lastActiveCode = nil }
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Borderless 52 DIP floating toolbar (vertical midpoint y = 26 DIP, co-linear with traffic lights)
            HStack(spacing: 8) {
                Text("键位总览")
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)

                WindowDragArea()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Unified MagicSpeak glass action capsule: [ 预设方案 ⌄ | ··· ]
                HStack(spacing: 3) {
                    batchProfileSegmentTrigger(p, autoOpen: vm.debugOpenDropdown == "schemes")

                    Rectangle()
                        .fill(p.railSep)
                        .frame(width: p.hairline, height: 15)
                        .padding(.horizontal, 1)

                    overviewMoreTrigger(p, autoOpen: vm.debugOpenDropdown == "more")
                }
                .glissePill(p, height: 36, padX: 4)

                // Luminous indigo primary pill CTA (MagicSpeak signature)
                GlissePrimaryPillButton(
                    palette: p,
                    title: (vm.isMicStreaming || vm.isHandsFreeMicActive) ? "停止收音" : "开启收音",
                    dotColor: .white.opacity(vm.isMicStreaming ? 1.0 : 0.85),
                    tintOverride: (vm.isMicStreaming || vm.isHandsFreeMicActive) ? p.live : nil,
                    height: 36,
                    padX: 15,
                    fontSize: 12.5,
                    disabled: vm.atvvState != .ready || vm.blackHoleDeviceName == nil
                ) {
                    vm.onToggleManualMic?()
                }
            }
            .padding(.leading, vm.trafficLightClearance)
            .padding(.trailing, 24)
            .frame(height: GlisseMetrics.toolbarHeight)
        }
    }

    private func overviewPulseStrip(_ p: GlissePalette) -> some View {
        HStack(spacing: 0) {
            // Metric 1: Device & Battery
            VStack(alignment: .leading, spacing: 2) {
                Text("设备")
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.inkMuted)
                HStack(spacing: 6) {
                    GlisseLiveDot(
                        color: vm.deviceInfo.connected ? p.success : p.inkMuted,
                        size: 7,
                        pulse: false
                    )
                    Text(vm.deviceInfo.connected ? (vm.deviceInfo.batteryPercent.map { "\($0)%" } ?? "已连接") : "未连接")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(p.text)
                        .monospacedDigit()
                    if vm.deviceInfo.connected {
                        Text(vm.deviceInfo.versionHex)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(p.inkMuted)
                    }
                }
            }
            .padding(.trailing, 20)

            pulseSeparator(p)

            // Metric 2: Active Input Device (click jumps to Audio settings)
            Button {
                vm.navigate(to: .settings, section: .audio)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.isMicStreaming ? "正在收音" : "默认输入")
                        .font(.system(size: 10.5))
                        .foregroundStyle(vm.isMicStreaming ? p.live : p.inkMuted)
                    HStack(spacing: 5) {
                        Image(systemName: "mic")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(vm.isMicStreaming ? p.live : p.inkSecondary)
                        Text(vm.isMicStreaming ? (vm.blackHoleDeviceName ?? "Skylance Remote Mic") : vm.currentDefaultInputName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)

            pulseSeparator(p)

            // Metric 3: Key count / Long press threshold
            VStack(alignment: .leading, spacing: 2) {
                Text("长按阈值")
                    .font(.system(size: 10.5))
                    .foregroundStyle(p.inkMuted)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(vm.config.longPressMs)")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(p.text)
                        .monospacedDigit()
                    Text("ms")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.inkMuted)
                }
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 12)

            // Live signal / mic meter preview
            if vm.isMicStreaming {
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.fieldBg)
                            Capsule()
                                .fill(LinearGradient(colors: [p.mint, p.accent], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(4, geo.size.width * CGFloat(min(1.0, vm.micLevel * 2.4))))
                                .animation(.linear(duration: 0.08), value: vm.micLevel)
                        }
                    }
                    .frame(width: 96, height: 6)
                }
                .padding(.trailing, 14)
            } else if vm.lastActiveCode != nil {
                GlisseBadge(
                    text: vm.lastSignalText,
                    background: p.accentSoft,
                    foreground: p.accentSoftFg,
                    height: 24
                )
                .padding(.trailing, 12)
            }

            // Missing permission shield pill (matches MagicSpeak 权限不足)
            if vm.hasPermissionIssue {
                Button {
                    vm.navigate(to: .settings, section: .permissions)
                } label: {
                    GlisseBadge(
                        text: "权限不足",
                        background: p.dangerBg,
                        foreground: p.danger,
                        border: p.danger.opacity(0.32),
                        systemImage: "shield",
                        height: 26
                    )
                }
                .buttonStyle(.plain)
                .padding(.trailing, 14)
            }

            // Inline compact toggles
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Text("映射")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                    GlisseSwitch(
                        palette: p,
                        isOn: Binding(
                            get: { vm.config.enabled },
                            set: {
                                vm.config.enabled = $0
                                vm.onConfigChanged?(vm.config)
                            }
                        ),
                        compact: true
                    )
                }
                HStack(spacing: 6) {
                    Text("飞鼠")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.inkSecondary)
                    GlisseSwitch(
                        palette: p,
                        isOn: Binding(
                            get: { vm.config.mouseModeEnabled },
                            set: {
                                vm.config.mouseModeEnabled = $0
                                vm.onConfigChanged?(vm.config)
                            }
                        ),
                        compact: true
                    )
                }
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
        .glisseCard(p, radius: GlisseMetrics.cardRadius, elevated: true)
    }

    private func pulseSeparator(_ p: GlissePalette) -> some View {
        Rectangle()
            .fill(p.cardHairline)
            .frame(width: p.hairline, height: 26)
    }

    private var matchedBatchProfileID: String? {
        let cur = Dictionary(uniqueKeysWithValues: vm.config.bindings.map { ($0.code, ($0.press, $0.longPress)) })
        for profile in RemoteButtonCatalog.batchProfiles {
            let expected = profile.makeBindings()
            if expected.allSatisfy({ b in
                guard let pair = cur[b.code] else { return false }
                let lpA = pair.1.flatMap { $0.kind == ActionKind.none ? nil : $0 }
                let lpB = b.longPress.flatMap { $0.kind == ActionKind.none ? nil : $0 }
                return pair.0 == b.press && lpA == lpB
            }) {
                return profile.id
            }
        }
        return nil
    }

    private func batchProfileEntries() -> [GlisseMenuEntry] {
        let activeID = matchedBatchProfileID
        return RemoteButtonCatalog.batchProfiles.map { profile in
            .item(id: profile.id, title: profile.title, checked: profile.id == activeID) {
                vm.onApplyBatchProfile?(profile)
            }
        }
    }

    /// Flush 28 DIP capsule selector inside a unified 36 DIP glissePill (Overview toolbar).
    private func batchProfileSegmentTrigger(_ p: GlissePalette, autoOpen: Bool = false) -> some View {
        GlissePopupMenu(
            palette: p,
            style: .select,
            minWidth: 252,
            alignTrailing: true,
            autoOpen: autoOpen,
            entries: batchProfileEntries
        ) { hovered, isOpen in
            HStack(spacing: 5) {
                Text("预设方案")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle((isOpen || hovered) ? p.text : p.inkSecondary)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.8, weight: .semibold))
                    .foregroundStyle(isOpen ? p.text : p.inkMuted)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(.easeOut(duration: 0.14), value: isOpen)
            }
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(isOpen ? p.rowActive : (hovered ? p.rowHover : .clear)))
            .contentShape(Capsule())
        }
    }

    /// MagicSpeak-style `···` round ghost More trigger inside the unified 36 DIP glissePill.
    private func overviewMoreTrigger(_ p: GlissePalette, autoOpen: Bool = false) -> some View {
        GlissePopupMenu(
            palette: p,
            style: .action,
            minWidth: 208,
            alignTrailing: true,
            autoOpen: autoOpen,
            entries: {
                var items: [GlisseMenuEntry] = []
                if KeymapGuideAsset.pngURL != nil {
                    items.append(.item(id: "preview", title: "用预览打开速查图", systemImage: "arrow.up.forward.square") {
                        KeymapGuideAsset.openInPreview()
                    })
                    items.append(.item(id: "export-png", title: "导出高清 PNG…", systemImage: "photo") {
                        KeymapGuideAsset.exportPNG()
                    })
                }
                if KeymapGuideAsset.svgURL != nil {
                    items.append(.item(id: "export-svg", title: "导出可编辑 SVG…", systemImage: "doc.richtext") {
                        KeymapGuideAsset.exportSVG()
                    })
                }
                if !items.isEmpty {
                    items.append(.separator(id: "sep-cfg"))
                }
                items.append(.item(id: "import-json", title: "导入配置 JSON…", systemImage: "square.and.arrow.down") {
                    vm.onImportConfig?()
                })
                items.append(.item(id: "export-json", title: "导出配置 JSON…", systemImage: "square.and.arrow.up") {
                    vm.onExportConfig?()
                })
                return items
            }
        ) { hovered, isOpen in
            Image(systemName: "ellipsis")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle((isOpen || hovered) ? p.text : p.inkMuted)
                .frame(width: 28, height: 28)
                .background(Circle().fill(isOpen ? p.rowActive : (hovered ? p.rowHover : .clear)))
                .contentShape(Circle())
        }
        .help("更多")
    }

    /// Standalone 36 DIP glass pill trigger (Mappings toolbar).
    private func batchProfilePillMenu(_ p: GlissePalette) -> some View {
        batchProfileSegmentTrigger(p, autoOpen: false)
            .glissePill(p, height: 36, padX: 4)
    }

    // MARK: - Page 2: Key Mappings (Single-Pane Edge-to-Edge)

    private var filteredBindings: [ButtonBinding] {
        let q = mappingQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return vm.config.bindings.filter { b in
            let cat = KeymapFormatter.category(for: b, defaultCat: KeymapFormatter.defaultCategory(for: b.code))
            let catMatch: Bool = {
                switch mappingCategoryFilter {
                case "core": return cat == .magicSpeak
                case "nav": return cat == .navigation
                case "media": return cat == .media
                case "sys": return cat == .system
                default: return true
                }
            }()
            guard catMatch else { return false }
            if q.isEmpty { return true }
            return b.label.lowercased().contains(q)
                || b.code.lowercased().contains(q)
                || b.press.summary.lowercased().contains(q)
                || (b.longPress?.summary.lowercased().contains(q) ?? false)
        }
    }

    private func mappingsPage(_ p: GlissePalette) -> some View {
        let list = filteredBindings

        return ZStack(alignment: .top) {
            ScrollViewReader { proxy in
                GlisseScrollView(topInset: GlisseMetrics.scrollBodyTop, bottomInset: 24, horizontalInset: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        if vm.hasPermissionIssue {
                            HStack(spacing: 10) {
                                Image(systemName: "shield")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(p.danger)
                                Text(!vm.isAccessibilityTrusted
                                     ? (vm.isAXTrusted ? "辅助功能需重启生效" : "缺少辅助功能权限")
                                     : (vm.atvvState == .unauthorized ? "缺少蓝牙权限" : "14 颗普通键需蓝牙日志描述文件"))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(p.text)
                                Spacer()
                                GlisseGlassButton(palette: p, title: "前往处理", trailingImage: "chevron.right", height: 26, padX: 10, fontSize: 11.5) {
                                    vm.navigate(to: .settings, section: .permissions)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(p.dangerBg.opacity(0.85)))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(p.danger.opacity(0.28), lineWidth: p.hairline))
                        }

                        // Grouped Glass Card for all bindings
                        VStack(spacing: 0) {
                            // Subtle column header
                            HStack(spacing: 12) {
                                Text("物理按键").frame(width: 210, alignment: .leading)
                                Text("单击动作").frame(maxWidth: .infinity, alignment: .leading)
                                Text("长按（≥ \(vm.config.longPressMs) ms）").frame(maxWidth: .infinity, alignment: .leading)
                                Text("操作").frame(width: 96, alignment: .trailing)
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.inkMuted)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)

                            Rectangle().fill(p.cardHairline).frame(height: p.hairline)

                            if list.isEmpty {
                                Text("无匹配按键")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(p.inkMuted)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 36)
                            } else {
                                ForEach(Array(list.enumerated()), id: \.element.id) { idx, binding in
                                    mappingRow(p, binding: binding)
                                        .id(binding.code)
                                    if idx < list.count - 1 {
                                        Rectangle()
                                            .fill(p.cardHairline)
                                            .frame(height: p.hairline)
                                            .padding(.leading, 56)
                                    }
                                }
                            }
                        }
                        .glisseCard(p, radius: GlisseMetrics.cardRadius, elevated: true)

                        // Quiet footer bar
                        HStack(spacing: 8) {
                            Text("\(list.count) / \(vm.config.bindings.count) 颗按键")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.inkMuted)
                                .monospacedDigit()
                            Spacer()
                            GlisseGlassButton(palette: p, title: "导入 JSON", height: 28, padX: 11, fontSize: 11.5) {
                                vm.onImportConfig?()
                            }
                            GlisseGlassButton(palette: p, title: "导出 JSON", height: 28, padX: 11, fontSize: 11.5) {
                                vm.onExportConfig?()
                            }
                            GlisseGlassButton(palette: p, title: "配置目录", height: 28, padX: 11, fontSize: 11.5) {
                                vm.onOpenConfigFile?()
                            }
                            GlisseGlassButton(palette: p, title: "恢复默认", height: 28, padX: 11, fontSize: 11.5, destructive: true) {
                                vm.onResetDefaults?()
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }
                .onChange(of: scrollTargetCode) { _, code in
                    guard let code else { return }
                    withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(code, anchor: .center) }
                    scrollTargetCode = nil
                }
                .onAppear {
                    if let code = scrollTargetCode {
                        proxy.scrollTo(code, anchor: .center)
                        scrollTargetCode = nil
                    }
                }
            }

            // Borderless 52 DIP floating toolbar
            HStack(spacing: 8) {
                GlisseSegmentedControl(
                    palette: p,
                    selection: $mappingCategoryFilter,
                    options: [
                        GlisseSegmentedOption(value: "all", title: "全部"),
                        GlisseSegmentedOption(value: "core", title: "核心"),
                        GlisseSegmentedOption(value: "nav", title: "导航"),
                        GlisseSegmentedOption(value: "media", title: "媒体"),
                        GlisseSegmentedOption(value: "sys", title: "系统"),
                    ],
                    flushInPill: true
                )
                .glissePill(p, height: 36, padX: 4)

                WindowDragArea()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                batchProfilePillMenu(p)

                // Search pill with sculpted "/" keycap (MagicSpeak style)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.inkMuted)
                    TextField("搜索按键", text: $mappingQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(p.text)
                        .focused($mappingSearchFocused)
                        .frame(width: 116)
                    if !mappingQuery.isEmpty {
                        Button {
                            mappingQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(p.inkMuted)
                        }
                        .buttonStyle(.plain)
                    } else if !mappingSearchFocused {
                        GlisseKeycap(palette: p, text: "/", fontSize: 9.5, height: 17)
                    }
                }
                .glissePill(p, height: 36, padX: 11)
            }
            .padding(.leading, vm.trafficLightClearance)
            .padding(.trailing, 24)
            .frame(height: GlisseMetrics.toolbarHeight)
        }
    }

    private func mappingRow(_ p: GlissePalette, binding: ButtonBinding) -> some View {
        let highlighted = vm.lastActiveCode == binding.code
        let cat = KeymapFormatter.category(for: binding, defaultCat: KeymapFormatter.defaultCategory(for: binding.code))
        let catColor = cat.accent(p)
        let pressRecID = "\(binding.code)-press"
        let longRecID = "\(binding.code)-long"
        let isPressRec = recorder.targetID == pressRecID
        let isLongRec = recorder.targetID == longRecID

        return HStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                        .fill(highlighted ? p.accentSoft : cat.pillFill(p))
                        .frame(width: 30, height: 30)
                    Image(systemName: binding.symbol)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(highlighted ? p.accentSoftFg : catColor)
                }
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(binding.label)
                        .font(.system(size: 12.8, weight: .medium))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Text(binding.code == "voice" ? "ATVV · AB5E0004" : binding.code)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(p.inkMuted)
                }
            }
            .frame(width: 210, alignment: .leading)

            GlisseActionPickerMenu(
                palette: p,
                binding: binding,
                isLongPress: false,
                isRecording: isPressRec,
                onStartRecord: {
                    recorder.toggle(id: pressRecID) { captured in
                        var updated = binding
                        updated.press = captured
                        vm.updateBinding(updated)
                    }
                },
                onOpenCustom: { editingSheet = BindingEditTarget(binding: binding, isLongPress: false) },
                onSelectPreset: { presetAction in
                    var updated = binding
                    updated.press = presetAction
                    vm.updateBinding(updated)
                }
            )
            .frame(maxWidth: .infinity)

            GlisseActionPickerMenu(
                palette: p,
                binding: binding,
                isLongPress: true,
                isRecording: isLongRec,
                onStartRecord: {
                    recorder.toggle(id: longRecID) { captured in
                        var updated = binding
                        updated.longPress = captured
                        vm.updateBinding(updated)
                    }
                },
                onOpenCustom: { editingSheet = BindingEditTarget(binding: binding, isLongPress: true) },
                onSelectPreset: { presetAction in
                    var updated = binding
                    updated.longPress = (presetAction.kind == .none) ? nil : presetAction
                    vm.updateBinding(updated)
                }
            )
            .frame(maxWidth: .infinity)

            HStack(spacing: 6) {
                GlisseGlassButton(
                    palette: p,
                    title: isPressRec ? "按键…" : "录制",
                    height: 28,
                    padX: 10,
                    fontSize: 11.5,
                    highlighted: isPressRec
                ) {
                    recorder.toggle(id: pressRecID) { captured in
                        var updated = binding
                        updated.press = captured
                        vm.updateBinding(updated)
                    }
                }

                GlisseIconButton(
                    palette: p,
                    systemImage: "play.fill",
                    helpText: "模拟执行单击",
                    size: 28,
                    iconSize: 9.5,
                    bordered: true,
                    disabled: binding.press.kind == .none
                ) {
                    vm.onTestAction?(binding.press)
                }
            }
            .frame(width: 96, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(highlighted ? p.accent.opacity(p.dark ? 0.16 : 0.10) : Color.clear)
        .animation(.easeOut(duration: 0.16), value: highlighted)
    }

    // MARK: - Page 3: Live Diagnostics (Single-Pane Edge-to-Edge)

    private var filteredLogs: [SignalLogEntry] {
        switch diagChannelFilter {
        case "iohid": return vm.logs.filter { $0.channel == .iohid }
        case "btle": return vm.logs.filter { $0.channel == .btleLog }
        case "atvv": return vm.logs.filter { $0.channel == .atvv }
        case "sys": return vm.logs.filter { $0.channel == .system }
        default: return vm.logs
        }
    }

    private func diagnosticsPage(_ p: GlissePalette) -> some View {
        let entries = filteredLogs

        return ZStack(alignment: .top) {
            GlisseScrollView(topInset: GlisseMetrics.scrollBodyTop, bottomInset: 24, horizontalInset: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    // Numerical metrics strip card (3x3 clean tabular numbers, no fluff)
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            metricCell(p, label: "连接", value: vm.deviceInfo.connected ? "已连接" : "未连接", color: vm.deviceInfo.connected ? p.success : p.inkMuted)
                            cellVDivider(p)
                            metricCell(p, label: "芯片 / 版本", value: "\(vm.deviceInfo.manufacturer.isEmpty ? "—" : vm.deviceInfo.manufacturer) · \(vm.deviceInfo.versionHex)", color: p.text)
                            cellVDivider(p)
                            metricCell(p, label: "固件 / 电量", value: "\(vm.deviceInfo.firmware.isEmpty ? "—" : vm.deviceInfo.firmware) · \(vm.deviceInfo.batteryPercent.map { "\($0)%" } ?? "—")", color: p.text)
                            cellVDivider(p)
                            metricCell(p, label: "ATVV 协议", value: vm.atvvCapsSummary, color: vm.atvvState == .ready ? p.success : p.inkMuted)
                        }
                        Rectangle().fill(p.cardHairline).frame(height: p.hairline)
                        HStack(spacing: 0) {
                            metricCell(p, label: "IOHID 包", value: "\(vm.iohidPacketCount)", color: vm.iohidPacketCount > 0 ? p.success : p.inkMuted, big: true)
                            cellVDivider(p)
                            metricCell(p, label: "BTLE 解码", value: "\(vm.decodedLogPacketCount)", color: vm.decodedLogPacketCount > 0 ? p.success : p.inkMuted, big: true)
                            cellVDivider(p)
                            metricCell(p, label: "脱敏短包", value: "\(vm.redactedCount)", color: vm.redactedCount > 0 ? p.warning : p.inkMuted, big: true)
                            cellVDivider(p)
                            metricCell(
                                p,
                                label: "音频包 / DC 偏移",
                                value: "\(vm.audioPacketCount) · \(String(format: "%.0f%%", vm.micDCOffset * 100))",
                                color: vm.micDCOffset > 0.25 ? p.warning : (vm.audioPacketCount > 0 ? p.success : p.inkMuted),
                                big: false
                            )
                        }
                    }
                    .glisseCard(p, radius: GlisseMetrics.cardRadius, elevated: true)

                    // Live Mic level bar + quick link to Audio settings
                    HStack(spacing: 12) {
                        GlisseLiveDot(color: vm.isMicStreaming ? p.live : p.success, size: 7, pulse: vm.isMicStreaming)
                        Text("默认输入")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.inkMuted)
                        Text(vm.currentDefaultInputName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                        Text("·")
                            .foregroundStyle(p.inkMuted)
                        Text("\(String(format: "%.1f×", vm.config.micGain))")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(p.inkSecondary)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(p.dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
                                Capsule()
                                    .fill(LinearGradient(colors: [p.mint, p.accent], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(0, geo.size.width * CGFloat(min(1.0, vm.micLevel * 2.4))))
                                    .animation(.linear(duration: 0.08), value: vm.micLevel)
                            }
                        }
                        .frame(height: 5)

                        if vm.micDCOffset > 0.25 && vm.audioPacketCount > 10 {
                            GlisseBadge(
                                text: "DC \(String(format: "%.0f%%", vm.micDCOffset * 100))",
                                background: p.warningBg,
                                foreground: p.warning,
                                systemImage: "exclamationmark.triangle"
                            )
                        }

                        GlisseGlassButton(palette: p, title: "音频设置", trailingImage: "chevron.right", height: 26, padX: 10, fontSize: 11.2) {
                            vm.navigate(to: .settings, section: .audio)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glisseCard(p, radius: 13, elevated: false)

                    // Live Signal Stream Card
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text("时间").frame(width: 82, alignment: .leading)
                            Text("通道").frame(width: 78, alignment: .leading)
                            Text("键码").frame(width: 68, alignment: .leading)
                            Text("原始报文").frame(width: 92, alignment: .leading)
                            Text("事件").frame(width: 112, alignment: .leading)
                            Text("动作 / 摘要").frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(entries.count) 条")
                                .monospacedDigit()
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(p.inkMuted)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)

                        Rectangle().fill(p.cardHairline).frame(height: p.hairline)

                        if entries.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                                    .font(.system(size: 20))
                                    .foregroundStyle(p.inkMuted.opacity(0.65))
                                Text("等待遥控器信号")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(p.inkMuted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 64)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(entries) { item in
                                    HStack(spacing: 8) {
                                        Text(Self.timeFormatter.string(from: item.timestamp))
                                            .foregroundStyle(p.inkMuted)
                                            .frame(width: 82, alignment: .leading)
                                        Text(item.channel.rawValue)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(item.isWarning ? p.warning : p.accentSoftFg)
                                            .frame(width: 78, alignment: .leading)
                                        Text(item.code)
                                            .foregroundStyle(p.text)
                                            .frame(width: 68, alignment: .leading)
                                        Text(item.rawHex.isEmpty ? "—" : item.rawHex)
                                            .foregroundStyle(p.inkMuted)
                                            .lineLimit(1)
                                            .frame(width: 92, alignment: .leading)
                                        Text(item.event)
                                            .foregroundStyle(p.text)
                                            .lineLimit(1)
                                            .frame(width: 112, alignment: .leading)
                                        Text(item.actionSummary)
                                            .foregroundStyle(item.isWarning ? p.warning : p.inkSecondary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .font(.system(size: 11, design: .monospaced))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 6)
                                    .background(item.isWarning ? p.warningBg.opacity(0.45) : Color.clear)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .frame(minHeight: 280, alignment: .top)
                    .glisseCard(p, radius: GlisseMetrics.cardRadius, elevated: true)
                }
            }

            // Borderless 52 DIP floating toolbar
            HStack(spacing: 8) {
                GlisseSegmentedControl(
                    palette: p,
                    selection: $diagChannelFilter,
                    options: [
                        GlisseSegmentedOption(value: "all", title: "全部"),
                        GlisseSegmentedOption(value: "iohid", title: "IOHID"),
                        GlisseSegmentedOption(value: "btle", title: "BTLE"),
                        GlisseSegmentedOption(value: "atvv", title: "ATVV"),
                        GlisseSegmentedOption(value: "sys", title: "系统"),
                    ],
                    flushInPill: true
                )
                .glissePill(p, height: 36, padX: 4)

                WindowDragArea()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 4) {
                    GlisseIconButton(
                        palette: p,
                        systemImage: copiedDiagRecently ? "checkmark" : "doc.on.doc",
                        helpText: "复制诊断报告",
                        size: 28,
                        iconSize: 12.5,
                        active: copiedDiagRecently
                    ) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(vm.diagnosticSummaryText(), forType: .string)
                        copiedDiagRecently = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedDiagRecently = false }
                    }
                    GlisseIconButton(
                        palette: p,
                        systemImage: "trash",
                        helpText: "清空日志",
                        size: 28,
                        iconSize: 12.5,
                        disabled: vm.logs.isEmpty
                    ) {
                        vm.logs.removeAll()
                    }
                    GlisseIconButton(
                        palette: p,
                        systemImage: "arrow.clockwise",
                        helpText: "重启全部监听",
                        size: 28,
                        iconSize: 12.5
                    ) {
                        vm.onRestartMonitors?()
                    }
                }
                .glissePill(p, height: 36, padX: 5)

                GlissePrimaryPillButton(
                    palette: p,
                    title: (vm.isMicStreaming || vm.isHandsFreeMicActive) ? "停止收音" : "测试开麦",
                    dotColor: .white.opacity(0.9),
                    tintOverride: (vm.isMicStreaming || vm.isHandsFreeMicActive) ? p.live : nil,
                    height: 36,
                    padX: 15,
                    fontSize: 12.5,
                    disabled: vm.atvvState != .ready || vm.blackHoleDeviceName == nil
                ) {
                    vm.onToggleManualMic?()
                }
            }
            .padding(.leading, vm.trafficLightClearance)
            .padding(.trailing, 24)
            .frame(height: GlisseMetrics.toolbarHeight)
        }
    }

    private func metricCell(_ p: GlissePalette, label: String, value: String, color: Color, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(p.inkMuted)
            Text(value)
                .font(big ? .system(size: 18, weight: .semibold, design: .rounded) : .system(size: 12.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func cellVDivider(_ p: GlissePalette) -> some View {
        Rectangle().fill(p.cardHairline).frame(width: p.hairline)
    }

    // MARK: - Page 4: Split-Pane Settings (Exact MagicSpeak native-d-settings 1:1)

    private func matchingSections(_ sections: [RemoteSettingsSection]) -> [RemoteSettingsSection] {
        let q = settingsQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return sections }
        return sections.filter {
            $0.title.lowercased().contains(q) || $0.keywords.lowercased().contains(q)
        }
    }

    private func settingsSplitPage(_ p: GlissePalette) -> some View {
        let groupA = matchingSections([.audio, .controls])
        let groupB = matchingSections([.permissions, .general])

        return HStack(spacing: 0) {
            // Left full-bleed continuous frosted sublist (matches rail's SidebarBg, only right 0.5 DIP hairline)
            VStack(alignment: .leading, spacing: 0) {
                WindowDragArea()
                    .frame(height: GlisseMetrics.topBandHeight)

                // Search bar top-aligned at y = 52 DIP (exact spec/DESIGN.md alignment)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.inkMuted)
                    TextField("搜索设置", text: $settingsQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(p.text)
                        .focused($settingsSearchFocused)
                    if !settingsQuery.isEmpty {
                        Button { settingsQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(p.inkMuted)
                        }
                        .buttonStyle(.plain)
                    } else if !settingsSearchFocused {
                        GlisseKeycap(palette: p, text: "/", fontSize: 9.5, height: 17)
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(Capsule().fill(p.fieldBg))
                .overlay(Capsule().stroke(p.cardHairline, lineWidth: p.hairline))
                .padding(.horizontal, 12)
                .padding(.bottom, 16)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        if !groupA.isEmpty {
                            settingsNavGroup(p, header: "音频与交互", sections: groupA)
                        }
                        if !groupB.isEmpty {
                            settingsNavGroup(p, header: "系统与安全", sections: groupB)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 16)
                }

                Spacer(minLength: 0)
            }
            .frame(width: GlisseMetrics.splitSidebarWidth)
            .frame(maxHeight: .infinity)
            .background(p.sidebarBg)
            .overlay(alignment: .trailing) {
                Rectangle().fill(p.railSep).frame(width: p.hairline)
            }

            // Right full-bleed airy detail surface (MainBg)
            ZStack(alignment: .top) {
                GlisseScrollView(topInset: GlisseMetrics.scrollBodyTop + 4, bottomInset: 28, horizontalInset: 32) {
                    VStack(alignment: .leading, spacing: 20) {
                        switch vm.settingsSection {
                        case .audio:
                            settingsAudioContent(p)
                        case .controls:
                            settingsControlsContent(p)
                        case .permissions:
                            settingsPermissionsContent(p)
                        case .general:
                            settingsGeneralContent(p)
                        }
                    }
                    .frame(maxWidth: 720, alignment: .leading)
                }

                // Borderless 52 DIP detail top band (title centered on y = 26 DIP)
                HStack(spacing: 10) {
                    Text(vm.settingsSection.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(p.text)
                    WindowDragArea()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if vm.settingsSection == .permissions {
                        GlisseGlassButton(
                            palette: p,
                            title: "重新检测",
                            systemImage: "arrow.clockwise",
                            height: 28,
                            padX: 11,
                            fontSize: 11.5
                        ) {
                            vm.onRefreshPermissions?()
                        }
                    }
                }
                .padding(.horizontal, 32)
                .frame(height: GlisseMetrics.toolbarHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.mainBg)
        }
    }

    private func settingsNavGroup(_ p: GlissePalette, header: String, sections: [RemoteSettingsSection]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(header)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(p.inkMuted)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(sections) { sec in
                let active = vm.settingsSection == sec
                let showDot = (sec == .permissions && vm.hasPermissionIssue) || (sec == .audio && vm.isMicStreaming)

                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                        vm.settingsSection = sec
                    }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: sec.symbol)
                            .font(.system(size: 13.5, weight: active ? .medium : .regular))
                            .foregroundStyle(active ? p.text : p.inkMuted)
                            .frame(width: 18)
                        Text(sec.title)
                            .font(.system(size: 13, weight: active ? .medium : .regular))
                            .foregroundStyle(active ? p.text : p.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        if showDot {
                            GlisseLiveDot(color: p.live, size: 6, pulse: sec == .audio && vm.isMicStreaming)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(p.activeBg)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(p.highContrast ? p.sidebarBorder : p.segHighlight.opacity(p.dark ? 0.35 : 0.9), lineWidth: p.hairline)
                                )
                                .shadow(color: p.highContrast ? .clear : p.segThumbShadow, radius: 5, x: 0, y: 1.5)
                                .matchedGeometryEffect(id: "settingsNavPill", in: settingsNavNS)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func prefGroup<Content: View>(_ p: GlissePalette, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(p.inkMuted)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                content()
            }
            .glisseCard(p, radius: GlisseMetrics.cardRadius, elevated: true)
        }
    }

    private func prefRow<Control: View>(_ p: GlissePalette, title: String, valueHint: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(p.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
            if let hint = valueHint {
                Text(hint)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(p.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 10)
            control()
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private func prefDivider(_ p: GlissePalette) -> some View {
        Rectangle()
            .fill(p.cardHairline)
            .frame(height: p.hairline)
            .padding(.horizontal, 18)
    }

    @ViewBuilder
    private func settingsAudioContent(_ p: GlissePalette) -> some View {
        prefGroup(p, title: "虚拟麦克风桥接") {
            prefRow(p, title: "虚拟麦驱动", valueHint: vm.blackHoleDeviceName ?? "未安装") {
                HStack(spacing: 8) {
                    GlisseBadge(
                        text: vm.isInstallingVirtualMic
                            ? "处理中…"
                            : (vm.isSkylanceDriverActive
                               ? "已就绪"
                               : (vm.isSkylanceDriverInstalled
                                  ? "重载中"
                                  : (vm.blackHoleDeviceName != nil ? "兼容模式" : "未安装"))),
                        background: vm.isSkylanceDriverActive
                            ? p.successBg
                            : (vm.blackHoleDeviceName != nil ? p.fieldBg : p.warningBg),
                        foreground: vm.isSkylanceDriverActive
                            ? p.success
                            : (vm.blackHoleDeviceName != nil ? p.inkSecondary : p.warning),
                        dotColor: vm.isSkylanceDriverActive
                            ? p.success
                            : (vm.blackHoleDeviceName != nil ? p.accent : p.warning)
                    )
                    if vm.isSkylanceDriverInstalled {
                        GlisseGlassButton(
                            palette: p,
                            title: "重装",
                            height: 27,
                            padX: 11,
                            fontSize: 11.5,
                            disabled: vm.isInstallingVirtualMic
                        ) {
                            vm.onInstallVirtualMicDriver?()
                        }
                        GlisseGlassButton(
                            palette: p,
                            title: "卸载",
                            height: 27,
                            padX: 11,
                            fontSize: 11.5,
                            disabled: vm.isInstallingVirtualMic
                        ) {
                            vm.onUninstallVirtualMicDriver?()
                        }
                    } else {
                        GlissePrimaryPillButton(
                            palette: p,
                            title: vm.isInstallingVirtualMic ? "安装中…" : "一键安装",
                            height: 27,
                            padX: 12,
                            fontSize: 11.5,
                            disabled: vm.isInstallingVirtualMic
                        ) {
                            vm.onInstallVirtualMicDriver?()
                        }
                    }
                }
            }
            prefDivider(p)
            prefRow(p, title: "遥控器麦克风 → \(vm.blackHoleDeviceName ?? "虚拟麦克风")") {
                GlisseSwitch(
                    palette: p,
                    isOn: Binding(
                        get: { vm.config.micBridgeEnabled },
                        set: {
                            vm.config.micBridgeEnabled = $0
                            vm.onConfigChanged?(vm.config)
                        }
                    ),
                    disabled: vm.blackHoleDeviceName == nil
                )
            }
            prefDivider(p)
            prefRow(p, title: "实时收音测试", valueHint: vm.currentDefaultInputName) {
                HStack(spacing: 10) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(p.dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08))
                            Capsule()
                                .fill(LinearGradient(colors: [p.mint, p.accent], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(0, geo.size.width * CGFloat(min(1.0, vm.micLevel * 2.4))))
                                .animation(.linear(duration: 0.08), value: vm.micLevel)
                        }
                    }
                    .frame(width: 112, height: 5)

                    GlissePrimaryPillButton(
                        palette: p,
                        title: (vm.isMicStreaming || vm.isHandsFreeMicActive) ? "停止收音" : "测试开麦",
                        tintOverride: (vm.isMicStreaming || vm.isHandsFreeMicActive) ? p.live : nil,
                        height: 29,
                        padX: 14,
                        fontSize: 12,
                        disabled: vm.atvvState != .ready || vm.blackHoleDeviceName == nil
                    ) {
                        vm.onToggleManualMic?()
                    }
                }
            }
            prefDivider(p)
            prefRow(p, title: "短按免提开麦") {
                GlisseSwitch(
                    palette: p,
                    isOn: Binding(
                        get: { vm.config.micAutoHandsFree },
                        set: {
                            vm.config.micAutoHandsFree = $0
                            vm.onConfigChanged?(vm.config)
                        }
                    )
                )
            }
        }

        prefGroup(p, title: "系统默认输入切换") {
            prefRow(p, title: "开麦自动切至 \(vm.blackHoleDeviceName ?? "虚拟麦克风")") {
                GlisseSwitch(
                    palette: p,
                    isOn: Binding(
                        get: { vm.config.autoSwitchDefaultInput },
                        set: {
                            vm.config.autoSwitchDefaultInput = $0
                            vm.onConfigChanged?(vm.config)
                        }
                    )
                )
            }
            prefDivider(p)
            prefRow(p, title: "停麦回退麦克风") {
                GlissePopupMenu(
                    palette: p,
                    style: .select,
                    minWidth: 236,
                    disabled: !vm.config.autoSwitchDefaultInput,
                    alignTrailing: true,
                    entries: {
                        var items: [GlisseMenuEntry] = [
                            .item(id: "auto", title: "自动 (优先 Wireless Mic Rx)", checked: vm.config.fallbackInputDeviceName.isEmpty) {
                                vm.config.fallbackInputDeviceName = ""
                                vm.onConfigChanged?(vm.config)
                            },
                        ]
                        for dev in vm.physicalInputDevices {
                            items.append(.item(id: dev.uid, title: dev.name, checked: vm.config.fallbackInputDeviceName == dev.name) {
                                vm.config.fallbackInputDeviceName = dev.name
                                vm.onConfigChanged?(vm.config)
                            })
                        }
                        return items
                    }
                ) { hovered, isOpen in
                    HStack(spacing: 8) {
                        Text(vm.config.fallbackInputDeviceName.isEmpty ? "自动 (优先 Wireless Mic Rx)" : vm.config.fallbackInputDeviceName)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(vm.config.autoSwitchDefaultInput ? p.text : p.inkMuted)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isOpen ? p.text : p.inkMuted)
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                            .animation(.easeOut(duration: 0.14), value: isOpen)
                    }
                    .padding(.horizontal, 12)
                    .frame(width: 236, height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: GlisseMetrics.controlRadius, style: .continuous)
                            .fill((hovered || isOpen) ? p.fieldHover : p.fieldBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: GlisseMetrics.controlRadius, style: .continuous)
                            .stroke(isOpen ? p.cardBorder : p.cardHairline, lineWidth: p.hairline)
                    )
                    .opacity(vm.config.autoSwitchDefaultInput ? 1.0 : 0.55)
                    .contentShape(RoundedRectangle(cornerRadius: GlisseMetrics.controlRadius, style: .continuous))
                }
            }
        }

        prefGroup(p, title: "解码与增益") {
            prefRow(p, title: "输入增益", valueHint: String(format: "%.1f×", vm.config.micGain)) {
                Slider(value: Binding(
                    get: { Double(vm.config.micGain) },
                    set: {
                        vm.config.micGain = Float(($0 * 10).rounded() / 10)
                        vm.onConfigChanged?(vm.config)
                    }
                ), in: 0.8...5.0, step: 0.2)
                .tint(p.accent)
                .frame(width: 180)
            }
            prefDivider(p)
            prefRow(p, title: "ADPCM 半字节序", valueHint: vm.audioPacketCount > 0 ? "DC \(String(format: "%.0f%%", vm.micDCOffset * 100))" : nil) {
                GlisseSegmentedControl(
                    palette: p,
                    selection: Binding(
                        get: { vm.config.micHighNibbleFirst },
                        set: {
                            vm.config.micHighNibbleFirst = $0
                            vm.onConfigChanged?(vm.config)
                        }
                    ),
                    options: [
                        GlisseSegmentedOption(value: true, title: "高 nibble 先"),
                        GlisseSegmentedOption(value: false, title: "低 nibble 先"),
                    ],
                    compact: true
                )
            }
        }
    }

    @ViewBuilder
    private func settingsControlsContent(_ p: GlissePalette) -> some View {
        prefGroup(p, title: "运行状态") {
            prefRow(p, title: "启用按键映射") {
                GlisseSwitch(
                    palette: p,
                    isOn: Binding(
                        get: { vm.config.enabled },
                        set: {
                            vm.config.enabled = $0
                            vm.onConfigChanged?(vm.config)
                        }
                    )
                )
            }
            prefDivider(p)
            prefRow(p, title: "方向键飞鼠模式") {
                GlisseSwitch(
                    palette: p,
                    isOn: Binding(
                        get: { vm.config.mouseModeEnabled },
                        set: {
                            vm.config.mouseModeEnabled = $0
                            vm.onConfigChanged?(vm.config)
                        }
                    )
                )
            }
        }

        prefGroup(p, title: "触发手感") {
            prefRow(p, title: "长按触发阈值", valueHint: "\(vm.config.longPressMs) ms") {
                HStack(spacing: 10) {
                    Slider(value: Binding(
                        get: { Double(vm.config.longPressMs) },
                        set: {
                            vm.config.longPressMs = Int(($0 / 50.0).rounded() * 50)
                            vm.onConfigChanged?(vm.config)
                        }
                    ), in: 250...1000, step: 50)
                    .tint(p.accent)
                    .frame(width: 150)

                    GlisseSegmentedControl(
                        palette: p,
                        selection: Binding(
                            get: { vm.config.longPressMs },
                            set: {
                                vm.config.longPressMs = $0
                                vm.onConfigChanged?(vm.config)
                            }
                        ),
                        options: [
                            GlisseSegmentedOption(value: 400, title: "400"),
                            GlisseSegmentedOption(value: 550, title: "550"),
                            GlisseSegmentedOption(value: 700, title: "700"),
                        ],
                        compact: true
                    )
                }
            }
        }
    }

    private func permRoleTag(_ p: GlissePalette, text: String, required: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(required ? p.accentSoftFg : p.inkMuted)
            .padding(.horizontal, 6.5)
            .frame(height: 18)
            .background(Capsule().fill(required ? p.accentSoft : p.fieldBg))
            .fixedSize(horizontal: true, vertical: false)
    }

    private func permRow<Control: View>(
        _ p: GlissePalette,
        title: String,
        tag: String,
        required: Bool = false,
        hint: String? = nil,
        help: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(p.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(2)
            permRoleTag(p, text: tag, required: required)
                .layoutPriority(1)
            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(p.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            control()
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(3)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12.5)
        .help(help)
    }

    @ViewBuilder
    private func settingsPermissionsContent(_ p: GlissePalette) -> some View {
        // Numeric readiness summary strip
        HStack(spacing: 0) {
            metricCell(
                p,
                label: "核心权限",
                value: "\(vm.corePermissionsReadyCount) / 2",
                color: vm.corePermissionsReadyCount == 2 ? p.success : p.danger,
                big: true
            )
            cellVDivider(p)
            metricCell(
                p,
                label: "系统组件",
                value: "\(vm.componentsReadyCount) / 2",
                color: vm.componentsReadyCount == 2 ? p.success : p.warning,
                big: true
            )
            cellVDivider(p)
            metricCell(
                p,
                label: "14 键通道",
                value: vm.normalKeyChannelLabel,
                color: vm.isNormalKeyChannelHealthy ? p.success : (vm.isLogRedacted ? p.warning : p.inkSecondary),
                big: false
            )
        }
        .frame(height: 62)
        .glisseCard(p, radius: GlisseMetrics.cardRadius, elevated: true)

        // Group 1: macOS Privacy & Security permissions
        prefGroup(p, title: "系统权限") {
            permRow(
                p,
                title: "辅助功能",
                tag: "必需",
                required: true,
                hint: "AX · PostEvent",
                help: "向当前前台应用发送快捷键、组合修饰键、媒体键与 60 Hz 飞鼠光标点击。"
            ) {
                HStack(spacing: 7) {
                    GlisseBadge(
                        text: vm.accessibilityStatusLabel,
                        background: vm.isAccessibilityTrusted ? p.successBg : p.dangerBg,
                        foreground: vm.isAccessibilityTrusted ? p.success : p.danger,
                        dotColor: vm.isAccessibilityTrusted ? p.success : p.danger
                    )
                    if !vm.isAXTrusted {
                        GlissePrimaryPillButton(palette: p, title: "授权", height: 27, padX: 12, fontSize: 11.5) {
                            vm.onRequestAccessibility?()
                        }
                    } else if !vm.isPostEventTrusted {
                        GlissePrimaryPillButton(palette: p, title: "重启生效", height: 27, padX: 11, fontSize: 11.5) {
                            vm.onRelaunchApp?()
                        }
                    } else {
                        GlisseGlassButton(palette: p, title: "系统设置", height: 27, padX: 10, fontSize: 11.5) {
                            vm.onOpenAccessibilitySettings?()
                        }
                    }
                }
            }
            prefDivider(p)
            permRow(
                p,
                title: "蓝牙",
                tag: "必需",
                required: true,
                hint: vm.atvvState.rawValue,
                help: "通过 CoreBluetooth 连接遥控器 ATVV 服务，接收语音键事件与 16/8 kHz ADPCM 音频流。"
            ) {
                let btOk = vm.isBluetoothAuthorized
                let btBad = vm.isBluetoothDenied
                HStack(spacing: 7) {
                    GlisseBadge(
                        text: vm.bluetoothPermission.rawValue,
                        background: btOk ? p.successBg : (btBad ? p.dangerBg : p.fieldBg),
                        foreground: btOk ? p.success : (btBad ? p.danger : p.inkSecondary),
                        dotColor: btOk ? p.success : (btBad ? p.danger : p.inkMuted)
                    )
                    if btBad {
                        GlissePrimaryPillButton(palette: p, title: "去授权", height: 27, padX: 11, fontSize: 11.5) {
                            vm.onOpenBluetoothSettings?()
                        }
                    } else {
                        GlisseGlassButton(palette: p, title: "蓝牙隐私", height: 27, padX: 10, fontSize: 11.5) {
                            vm.onOpenBluetoothSettings?()
                        }
                    }
                }
            }
            prefDivider(p)
            permRow(
                p,
                title: "输入监控",
                tag: "原版 HID",
                required: false,
                hint: vm.iohidPacketCount > 0 ? "\(vm.iohidPacketCount) 包" : "0x0110",
                help: "仅原版 Google G9N9N (0x0110 / FW 26.2) 通过 IOHID 直读普通按键时需要；0x011B 短报文批次可不开启。"
            ) {
                let inOk = vm.isInputMonitoringGranted
                let inWarn = vm.needsInputMonitoringHint
                HStack(spacing: 7) {
                    GlisseBadge(
                        text: vm.inputMonitoringPermission.rawValue,
                        background: inOk ? p.successBg : (inWarn ? p.warningBg : p.fieldBg),
                        foreground: inOk ? p.success : (inWarn ? p.warning : p.inkSecondary),
                        dotColor: inOk ? p.success : (inWarn ? p.warning : p.inkMuted)
                    )
                    if inOk {
                        GlisseGlassButton(palette: p, title: "系统设置", height: 27, padX: 10, fontSize: 11.5) {
                            vm.onOpenInputMonitoringSettings?()
                        }
                    } else {
                        GlisseGlassButton(palette: p, title: "授权", height: 27, padX: 11, fontSize: 11.5) {
                            vm.onRequestInputMonitoring?()
                        }
                    }
                }
            }
        }

        // Group 2: Optional system components (profile & HAL driver)
        prefGroup(p, title: "系统组件") {
            permRow(
                p,
                title: "蓝牙描述文件",
                tag: "短包批次",
                required: false,
                hint: vm.deviceInfo.connected ? vm.deviceInfo.versionHex : nil,
                help: "仅针对 com.apple.bluetooth 开启内存 Debug 与非脱敏日志（不强制落盘），用于恢复 macOS BTLEServer 丢弃的 0x011B / 26.0 / 26.7 短按键报文；原版 0x0110 无需安装。"
            ) {
                let installed = vm.isBluetoothLogProfileInstalled && !vm.isLogRedacted
                let warn = vm.isLogRedacted || vm.needsProfileHint
                HStack(spacing: 6) {
                    GlisseBadge(
                        text: vm.bluetoothProfileBadgeLabel,
                        background: installed ? p.successBg : (warn ? p.warningBg : p.fieldBg),
                        foreground: installed ? p.success : (warn ? p.warning : p.inkSecondary),
                        dotColor: installed ? p.success : (warn ? p.warning : p.inkMuted)
                    )
                    if installed {
                        GlisseGlassButton(palette: p, title: "设备管理", height: 27, padX: 9, fontSize: 11.2) {
                            vm.onOpenProfilesSettings?()
                        }
                        GlisseGlassButton(palette: p, title: "重装", height: 27, padX: 9, fontSize: 11.2) {
                            vm.onInstallMobileConfig?()
                        }
                    } else if warn {
                        GlissePrimaryPillButton(palette: p, title: "安装…", height: 27, padX: 11, fontSize: 11.5) {
                            vm.onInstallMobileConfig?()
                        }
                        GlisseGlassButton(palette: p, title: "设备管理", height: 27, padX: 9, fontSize: 11.2) {
                            vm.onOpenProfilesSettings?()
                        }
                    } else {
                        GlisseGlassButton(palette: p, title: "安装…", height: 27, padX: 10, fontSize: 11.2) {
                            vm.onInstallMobileConfig?()
                        }
                        GlisseGlassButton(palette: p, title: "设备管理", height: 27, padX: 9, fontSize: 11.2) {
                            vm.onOpenProfilesSettings?()
                        }
                    }
                    GlisseGlassButton(palette: p, title: "Finder", height: 27, padX: 8, fontSize: 11.2) {
                        vm.onRevealMobileConfig?()
                    }
                }
            }
            prefDivider(p)
            permRow(
                p,
                title: "虚拟麦驱动",
                tag: "语音可选",
                required: false,
                hint: vm.blackHoleDeviceName,
                help: "内置零 GPL CoreAudio HAL 驱动（SkylanceVirtualMic.driver），用于把遥控器语音送入听写/会议软件；也兼容已有 BlackHole 2ch。本应用本身无需系统麦克风权限。"
            ) {
                HStack(spacing: 6) {
                    GlisseBadge(
                        text: vm.isInstallingVirtualMic
                            ? "处理中…"
                            : (vm.isSkylanceDriverActive
                               ? "已就绪"
                               : (vm.isSkylanceDriverInstalled
                                  ? "重载中"
                                  : (vm.blackHoleDeviceName != nil ? "兼容模式" : "未安装"))),
                        background: vm.isSkylanceDriverActive
                            ? p.successBg
                            : (vm.blackHoleDeviceName != nil ? p.fieldBg : p.warningBg),
                        foreground: vm.isSkylanceDriverActive
                            ? p.success
                            : (vm.blackHoleDeviceName != nil ? p.inkSecondary : p.warning),
                        dotColor: vm.isSkylanceDriverActive
                            ? p.success
                            : (vm.blackHoleDeviceName != nil ? p.accent : p.warning)
                    )
                    if vm.isSkylanceDriverInstalled {
                        GlisseGlassButton(
                            palette: p,
                            title: "重装",
                            height: 27,
                            padX: 9,
                            fontSize: 11.2,
                            disabled: vm.isInstallingVirtualMic
                        ) {
                            vm.onInstallVirtualMicDriver?()
                        }
                        GlisseGlassButton(
                            palette: p,
                            title: "卸载",
                            height: 27,
                            padX: 9,
                            fontSize: 11.2,
                            disabled: vm.isInstallingVirtualMic
                        ) {
                            vm.onUninstallVirtualMicDriver?()
                        }
                    } else {
                        GlissePrimaryPillButton(
                            palette: p,
                            title: vm.isInstallingVirtualMic ? "安装中…" : "一键安装",
                            height: 27,
                            padX: 11,
                            fontSize: 11.5,
                            disabled: vm.isInstallingVirtualMic
                        ) {
                            vm.onInstallVirtualMicDriver?()
                        }
                    }
                }
            }
        }

        // Group 3: Quick system & service actions
        prefGroup(p, title: "连接与服务") {
            prefRow(p, title: "蓝牙配对", valueHint: vm.deviceInfo.connected ? "已连接 · \(vm.deviceInfo.versionHex)" : "返回 + 主页键配对") {
                GlisseGlassButton(palette: p, title: "系统蓝牙", height: 27, padX: 11, fontSize: 11.5) {
                    vm.onOpenSystemBluetooth?()
                }
            }
            prefDivider(p)
            prefRow(p, title: "监听与进程") {
                HStack(spacing: 7) {
                    GlisseGlassButton(palette: p, title: "重启监听", systemImage: "arrow.clockwise", height: 27, padX: 10, fontSize: 11.5) {
                        vm.onRestartMonitors?()
                    }
                    GlisseGlassButton(palette: p, title: "重启应用", height: 27, padX: 10, fontSize: 11.5) {
                        vm.onRelaunchApp?()
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func settingsGeneralContent(_ p: GlissePalette) -> some View {
        prefGroup(p, title: "外观与启动") {
            prefRow(p, title: "外观") {
                GlisseSegmentedControl(
                    palette: p,
                    selection: Binding(
                        get: { vm.appearanceMode },
                        set: { vm.setAppearance($0) }
                    ),
                    options: GlisseAppearanceMode.allCases.map {
                        GlisseSegmentedOption(value: $0, title: $0.label)
                    },
                    compact: true
                )
            }
            prefDivider(p)
            prefRow(p, title: "登录时自动启动") {
                GlisseSwitch(
                    palette: p,
                    isOn: Binding(
                        get: { vm.launchAtLogin },
                        set: { vm.setLaunchAtLogin($0) }
                    )
                )
            }
        }

        prefGroup(p, title: "键位配置") {
            prefRow(p, title: "配置文件", valueHint: "mappings.json") {
                HStack(spacing: 8) {
                    GlisseGlassButton(palette: p, title: "导入…", height: 28, padX: 11, fontSize: 11.5) {
                        vm.onImportConfig?()
                    }
                    GlisseGlassButton(palette: p, title: "导出…", height: 28, padX: 11, fontSize: 11.5) {
                        vm.onExportConfig?()
                    }
                    GlisseGlassButton(palette: p, title: "在 Finder 显示", height: 28, padX: 11, fontSize: 11.5) {
                        vm.onOpenConfigFile?()
                    }
                }
            }
            prefDivider(p)
            prefRow(p, title: "重置所有键位") {
                GlisseGlassButton(palette: p, title: "恢复默认", height: 28, padX: 12, fontSize: 11.5, destructive: true) {
                    vm.onResetDefaults?()
                }
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()
}

// MARK: - Custom Action Editor Sheet (Glisse Modal Style)

struct BindingEditTarget: Identifiable {
    let id = UUID()
    let binding: ButtonBinding
    let isLongPress: Bool
}

struct CustomActionEditorSheet: View {
    let palette: GlissePalette
    let title: String
    let onSave: (MappedAction) -> Void
    let onCancel: () -> Void

    @State private var kind: ActionKind
    @State private var modifier: ModifierName
    @State private var media: MediaAction
    @State private var sysAction: SystemAction
    @State private var payload: String
    @State private var repeatable: Bool

    init(
        palette: GlissePalette,
        title: String,
        initial: MappedAction,
        onSave: @escaping (MappedAction) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.palette = palette
        self.title = title
        self.onSave = onSave
        self.onCancel = onCancel
        _kind = State(initialValue: initial.kind == .keyCombo ? .text : initial.kind)
        _modifier = State(initialValue: initial.modifier.flatMap { ModifierName(rawValue: $0) } ?? .fn)
        _media = State(initialValue: initial.mediaKey.flatMap { MediaAction(rawValue: $0) } ?? .playPause)
        _sysAction = State(initialValue: initial.systemAction.flatMap { SystemAction(rawValue: $0) } ?? .appSwitch)
        _payload = State(initialValue: initial.payload ?? "")
        _repeatable = State(initialValue: initial.repeatable)
    }

    var body: some View {
        let p = palette
        ZStack {
            GlisseAuroraBackground(palette: p, showTopRim: false)

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(p.text)
                    Spacer()
                    GlisseIconButton(palette: p, systemImage: "xmark", helpText: "取消", size: 26, iconSize: 11.5, action: onCancel)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Picker("动作类型", selection: $kind) {
                        ForEach([ActionKind.none, .text, .shell, .openApp, .modifierTap, .modifierHold, .doubleModifier, .media, .system, .toggleMouseMode]) { k in
                            Text(k.displayName).tag(k)
                        }
                    }

                    switch kind {
                    case .text:
                        TextField("要输入的文本内容", text: $payload)
                            .textFieldStyle(.roundedBorder)
                    case .shell:
                        TextField("open -a Terminal", text: $payload)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                    case .openApp:
                        HStack {
                            TextField("/Applications/Safari.app", text: $payload)
                                .textFieldStyle(.roundedBorder)
                            GlisseGlassButton(palette: p, title: "选择…", height: 26, padX: 10, fontSize: 11.5) {
                                let panel = NSOpenPanel()
                                panel.allowedContentTypes = [.application]
                                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                                if panel.runModal() == .OK, let url = panel.url {
                                    payload = url.path
                                }
                            }
                        }
                    case .modifierTap, .modifierHold, .doubleModifier:
                        Picker("修饰键", selection: $modifier) {
                            ForEach(ModifierName.allCases) { m in
                                Text(m.label).tag(m)
                            }
                        }
                    case .media:
                        Picker("媒体键", selection: $media) {
                            ForEach(MediaAction.allCases) { m in
                                Text(m.label).tag(m)
                            }
                        }
                        HStack {
                            Text("按住连发")
                                .font(.system(size: 12.5))
                                .foregroundStyle(p.text)
                            Spacer()
                            GlisseSwitch(palette: p, isOn: $repeatable, compact: true)
                        }
                    case .system:
                        Picker("系统动作", selection: $sysAction) {
                            ForEach(SystemAction.allCases) { s in
                                Text(s.label).tag(s)
                            }
                        }
                    case .none, .toggleMouseMode, .keyCombo, .modifierChord:
                        EmptyView()
                    }
                }
                .padding(14)
                .glisseCard(p, radius: 13, elevated: false)

                Spacer(minLength: 4)

                HStack {
                    Spacer()
                    GlisseGlassButton(palette: p, title: "取消", height: 30, padX: 14, action: onCancel)
                    GlissePrimaryPillButton(palette: p, title: "保存", height: 30, padX: 16) {
                        onSave(buildAction())
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 440, height: 238)
        .onExitCommand(perform: onCancel)
    }

    private func buildAction() -> MappedAction {
        switch kind {
        case .none: return .none
        case .toggleMouseMode: return MappedAction(kind: .toggleMouseMode)
        case .modifierTap: return MappedAction(kind: .modifierTap, modifier: modifier.rawValue)
        case .modifierHold: return MappedAction(kind: .modifierHold, modifier: modifier.rawValue)
        case .doubleModifier: return MappedAction(kind: .doubleModifier, modifier: modifier.rawValue)
        case .media: return MappedAction(kind: .media, mediaKey: media.rawValue, repeatable: repeatable)
        case .system: return MappedAction(kind: .system, systemAction: sysAction.rawValue)
        case .text: return MappedAction(kind: .text, payload: payload)
        case .shell: return MappedAction(kind: .shell, payload: payload)
        case .openApp: return MappedAction(kind: .openApp, payload: payload)
        case .keyCombo, .modifierChord: return .none
        }
    }
}
