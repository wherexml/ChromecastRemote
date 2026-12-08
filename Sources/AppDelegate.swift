import AppKit
import ApplicationServices
import CoreBluetooth
import Foundation
import IOKit.hid
import SwiftUI
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let configStore = ConfigStore()
    private var vm: RemoteBarViewModel!
    private let dispatcher = ActionDispatcher()
    private let iohidMonitor = IOHIDRemoteMonitor()
    private let btleLogMonitor = BTLEServerLogMonitor()
    private let atvvMonitor = ATVVVoiceMonitor()
    private let audioBridge = VirtualMicAudioBridge()
    private var adpcmDecoder = ATVVADPCMDecoder()
    private var activeCodec: ATVVCodec = .adpcm16k
    private var hasPendingAudioSync = false
    private var packetsInCurrentStream = 0
    private var physicalVoicePressAt: Date?
    private var hostMicActive = false
    private var hostMicSessionStartedAt: Date?
    private var hostMicSegmentStartedAt: Date?
    private var lastAudioPacketAt: Date?
    private var micKeepAliveTimer: Timer?
    private var micStopDrainTimer: Timer?
    private var micWatchdogTimer: Timer?
    private var restoreDefaultInputTimer: Timer?
    private var savedPriorInputUID: String?
    private var didSwitchDefaultInputToBlackHole = false
    private var lastSwitchedToBlackHoleAt: Date?
    private var micInputIdleTracker = MicInputIdleTracker()
    private var suppressNextVoiceKeyStop = false

    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var popoverHostingController: NSHostingController<MenuBarPopoverView>!
    private let popoverWidth: CGFloat = 348
    private var settingsWindow: NSWindow?
    private var trafficLightPin: GlisseTrafficLightPin?
    private var eventMonitor: Any?
    private var axPollTimer: Timer?

    // Active key state for repeat / long-press / hold-modifier / safety release.
    private var activeCode: String?
    private var activeLongPressFired = false
    private var activeHoldAction: MappedAction?
    private let keyHoldScheduler = KeyHoldScheduler()
    private var lastIOHIDEventAt: Date?
    private var lastIOHIDUsage: UInt16 = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let appIcon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = appIcon
        }
        let initialConfig = configStore.load()
        vm = RemoteBarViewModel(config: initialConfig)
        adpcmDecoder.highNibbleFirst = initialConfig.micHighNibbleFirst
        vm.blackHoleDeviceName = VirtualMicAudioBridge.findBlackHoleDevice()?.name
        refreshAudioInputState()
        if initialConfig.autoSwitchDefaultInput,
           SystemAudioRouter.defaultInputDevice()?.isBlackHole == true {
            restoreFallbackInputDevice(reason: "启动恢复桌面麦")
        }
        refreshAccessibilityStatus()

        wireCallbacks()
        setupMainMenu()
        setupStatusItem()
        startMonitors()

        applyAppearance(vm.appearanceMode)
        if let argIdx = CommandLine.arguments.firstIndex(of: "--appearance"),
           argIdx + 1 < CommandLine.arguments.count {
            let val = CommandLine.arguments[argIdx + 1].lowercased()
            if val == "light" {
                vm.appearanceMode = .light
                applyAppearance(.light)
            } else if val == "dark" {
                vm.appearanceMode = .dark
                applyAppearance(.dark)
            }
        }
        let noActivate = CommandLine.arguments.contains("--no-activate")
        if let dIdx = CommandLine.arguments.firstIndex(of: "--open-dropdown"),
           dIdx + 1 < CommandLine.arguments.count {
            vm.debugOpenDropdown = CommandLine.arguments[dIdx + 1].lowercased()
        }
        let cliSection: RemoteSettingsSection? = {
            if let idx = CommandLine.arguments.firstIndex(of: "--section"),
               idx + 1 < CommandLine.arguments.count {
                return RemoteSettingsSection(rawValue: CommandLine.arguments[idx + 1].lowercased())
            }
            return nil
        }()
        if let idx = CommandLine.arguments.firstIndex(of: "--page"),
           idx + 1 < CommandLine.arguments.count,
           let page = RemoteBarPage(rawValue: CommandLine.arguments[idx + 1].lowercased()) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openSettingsWindow(page: page, section: cliSection, activateApp: !noActivate)
            }
        } else if CommandLine.arguments.contains("--open-keymap") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openSettingsWindow(page: .overview, activateApp: !noActivate)
            }
        } else if CommandLine.arguments.contains("--open-settings") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openSettingsWindow(page: .settings, section: cliSection, activateApp: !noActivate)
            }
        }
        if CommandLine.arguments.contains("--open-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.showPopoverIfNeeded(activateApp: false)
            }
        }

        axPollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refreshAccessibilityStatus()
            if self.popover?.isShown == true || self.settingsWindow?.isVisible == true {
                self.refreshAudioInputState()
            }
        }
    }

    private func refreshAccessibilityStatus() {
        let ax = AXIsProcessTrusted()
        let post = CGPreflightPostEventAccess()
        let combined = ax && post
        if vm.isAXTrusted != ax { vm.isAXTrusted = ax }
        if vm.isPostEventTrusted != post { vm.isPostEventTrusted = post }
        if vm.isAccessibilityTrusted != combined { vm.isAccessibilityTrusted = combined }

        let btState: SystemPermissionState = {
            switch CBManager.authorization {
            case .allowedAlways: return .granted
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .notDetermined
            }
        }()
        if vm.bluetoothPermission != btState { vm.bluetoothPermission = btState }

        let inputState: SystemPermissionState = {
            switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
            case kIOHIDAccessTypeGranted: return .granted
            case kIOHIDAccessTypeDenied: return .denied
            default: return .notDetermined
            }
        }()
        if vm.inputMonitoringPermission != inputState { vm.inputMonitoringPermission = inputState }
        if inputState == .granted && vm.iohidOpenDenied { vm.iohidOpenDenied = false }

        let profileInstalled = BluetoothLogProfileDetector.isInstalled()
        if vm.isBluetoothLogProfileInstalled != profileInstalled {
            vm.isBluetoothLogProfileInstalled = profileInstalled
            if !profileInstalled && vm.decodedLogPacketCount == 0 {
                vm.markProfileVerified(false)
            } else if profileInstalled {
                vm.isLogRedacted = false
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        axPollTimer?.invalidate()
        restoreDefaultInputTimer?.invalidate()
        restoreDefaultInputTimer = nil
        stopMicBridgeSession(sendClose: true)
        if didSwitchDefaultInputToBlackHole {
            restoreFallbackInputDevice(reason: "退出恢复桌面麦")
        }
        cancelKeyTimers()
        dispatcher.releaseAllHeld()
        iohidMonitor.stop()
        btleLogMonitor.stop()
        atvvMonitor.stop()
        if let m = eventMonitor {
            NSEvent.removeMonitor(m)
            eventMonitor = nil
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let quitItem = NSMenuItem(
            title: "退出 ChromecastRemote",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(
            title: "关闭窗口",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        ))
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        updateStatusIcon()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp])
            button.toolTip = "ChromecastRemote"
        }

        let hosting = NSHostingController(rootView: MenuBarPopoverView(vm: vm))
        // Prevent NSHostingController from asynchronously shrinking popover height
        // from the bottom-left origin on macOS, which detaches the top arrow from the menu bar.
        hosting.sizingOptions = []
        popoverHostingController = hosting

        popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.appearance = vm.appearanceMode.nsAppearance
        popover.contentViewController = hosting
        syncPopoverContentSize(keepTopPinned: false)
    }

    private func measuredPopoverHeight() -> CGFloat {
        guard let view = popoverHostingController?.view else { return 360 }
        let width = popoverWidth
        if abs(view.frame.width - width) > 0.5 {
            view.frame.size.width = width
        }
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        let fitted = popoverHostingController.sizeThatFits(in: NSSize(width: width, height: 1400))
        let h = fitted.height > 80 ? ceil(fitted.height) : ceil(view.fittingSize.height)
        let screenMax = (statusItem.button?.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        return min(max(h, 240), max(320, screenMax - 36))
    }

    private func statusButtonBottomScreenY() -> CGFloat? {
        guard let button = statusItem?.button, let btnWin = button.window else { return nil }
        let rectInWin = button.convert(button.bounds, to: nil)
        let rectOnScreen = btnWin.convertToScreen(rectInWin)
        return rectOnScreen.minY
    }

    private func syncPopoverContentSize(keepTopPinned: Bool) {
        guard popover != nil, popoverHostingController != nil else { return }
        let targetSize = NSSize(width: popoverWidth, height: measuredPopoverHeight())
        let popWin = popoverHostingController.view.window
        let oldMaxY = popWin?.frame.maxY

        if abs(popover.contentSize.width - targetSize.width) > 0.5 ||
            abs(popover.contentSize.height - targetSize.height) > 0.5 {
            popover.contentSize = targetSize
        }

        if keepTopPinned, let popWin, popover.isShown {
            if let oldMaxY, abs(popWin.frame.maxY - oldMaxY) > 0.5 {
                var frame = popWin.frame
                frame.origin.y += (oldMaxY - frame.maxY)
                popWin.setFrame(frame, display: true)
            }
            pinPopoverTopToMenuBarIfDetached()
        }
    }

    private func pinPopoverTopToMenuBarIfDetached() {
        guard popover.isShown,
              let popWin = popoverHostingController?.view.window,
              let barBottomY = statusButtonBottomScreenY() else { return }
        // A properly attached menu-bar popover has its window maxY flush with (or within a few points of)
        // the status bar button's bottom edge. If AppKit dropped it downward after resizing, snap it back up.
        let gap = barBottomY - popWin.frame.maxY
        if gap > 6.0 || gap < -20.0 {
            var frame = popWin.frame
            frame.origin.y = barBottomY - frame.size.height
            popWin.setFrame(frame, display: true)
        }
    }

    private func schedulePopoverLayoutSync() {
        guard popover?.isShown == true else { return }
        DispatchQueue.main.async { [weak self] in
            self?.syncPopoverContentSize(keepTopPinned: true)
        }
    }

    private func showPopoverIfNeeded(activateApp: Bool = true) {
        guard let button = statusItem?.button, !popover.isShown else { return }
        refreshAccessibilityStatus()
        refreshAudioInputState()
        iohidMonitor.refreshBattery()
        syncPopoverContentSize(keepTopPinned: false)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popoverHostingController.view.window?.makeFirstResponder(nil)
        pinPopoverTopToMenuBarIfDetached()
        DispatchQueue.main.async { [weak self] in
            self?.syncPopoverContentSize(keepTopPinned: true)
            self?.popoverHostingController?.view.window?.makeFirstResponder(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            self?.pinPopoverTopToMenuBarIfDetached()
        }
        if activateApp {
            NSApp.activate(ignoringOtherApps: true)
        }
        if eventMonitor == nil {
            eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.popover.performClose(nil)
            }
        }
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let iconState: RemoteMenuBarState
        if vm.isMicStreaming || vm.isHandsFreeMicActive {
            iconState = .streaming
        } else if !vm.config.enabled {
            iconState = .paused
        } else if vm.config.mouseModeEnabled {
            iconState = .mouseMode
        } else if vm.deviceInfo.connected || vm.atvvState == .ready {
            iconState = .connected
        } else {
            iconState = .disconnected
        }
        let isDarkBar = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        button.image = RemoteMenuBarIcon.image(state: iconState, isDarkMenuBar: isDarkBar)
        button.imagePosition = .imageOnly
        button.alphaValue = 1.0
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            showPopoverIfNeeded()
        }
    }

    private func applyAppearance(_ mode: GlisseAppearanceMode) {
        let appearance = mode.nsAppearance
        popover?.appearance = appearance
        settingsWindow?.appearance = appearance
        if let popWin = popoverHostingController?.view.window {
            popWin.appearance = appearance
        }
        updateStatusIcon()
    }

    private func relayoutMainWindowTrafficLights() {
        if let pin = trafficLightPin {
            pin.apply()
            return
        }
        guard let win = settingsWindow else { return }
        let clearance = GlisseTrafficLights.layout(window: win)
        if abs(vm.trafficLightClearance - clearance) > 0.5 {
            vm.trafficLightClearance = clearance
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        relayoutMainWindowTrafficLights()
        refreshAccessibilityStatus()
        refreshAudioInputState()
    }
    func windowDidResignKey(_ notification: Notification) { relayoutMainWindowTrafficLights() }
    func windowDidResize(_ notification: Notification) { relayoutMainWindowTrafficLights() }
    func windowDidExitFullScreen(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.relayoutMainWindowTrafficLights() }
    }
    func windowDidChangeScreen(_ notification: Notification) { relayoutMainWindowTrafficLights() }

    func popoverDidShow(_ notification: Notification) {
        syncPopoverContentSize(keepTopPinned: true)
        popoverHostingController?.view.window?.makeFirstResponder(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        if let m = eventMonitor {
            NSEvent.removeMonitor(m)
            eventMonitor = nil
        }
    }

    private func openSettingsWindow(page: RemoteBarPage? = nil, section: RemoteSettingsSection? = nil, activateApp: Bool = true) {
        refreshAccessibilityStatus()
        refreshAudioInputState()
        if let page {
            vm.navigate(to: page, section: section)
        } else if let section {
            vm.settingsSection = section
        }
        popover.performClose(nil)
        if let win = settingsWindow {
            win.appearance = vm.appearanceMode.nsAppearance
            if activateApp {
                win.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            } else {
                win.orderFrontRegardless()
            }
            relayoutMainWindowTrafficLights()
            DispatchQueue.main.async { [weak self] in self?.relayoutMainWindowTrafficLights() }
            return
        }
        let controller = NSHostingController(rootView: SettingsWindowView(vm: vm))
        let win = NSWindow(contentViewController: controller)
        win.title = "Chromecast Remote"
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = true
        win.appearance = vm.appearanceMode.nsAppearance
        win.delegate = self
        win.setContentSize(NSSize(width: 1100, height: 720))
        win.minSize = NSSize(width: 860, height: 580)
        win.center()
        win.isReleasedWhenClosed = false
        settingsWindow = win
        trafficLightPin = GlisseTrafficLightPin(window: win) { [weak self] clearance in
            guard let self else { return }
            if abs(self.vm.trafficLightClearance - clearance) > 0.5 {
                self.vm.trafficLightClearance = clearance
            }
        }
        if activateApp {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            win.orderFrontRegardless()
        }
        relayoutMainWindowTrafficLights()
        win.makeFirstResponder(nil)
        DispatchQueue.main.async { [weak self] in
            self?.relayoutMainWindowTrafficLights()
            self?.settingsWindow?.makeFirstResponder(nil)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.relayoutMainWindowTrafficLights()
            self?.settingsWindow?.makeFirstResponder(nil)
        }
    }

    private func wireCallbacks() {
        vm.onConfigChanged = { [weak self] cfg in
            guard let self else { return }
            self.configStore.save(cfg)
            self.adpcmDecoder.highNibbleFirst = cfg.micHighNibbleFirst
            if !cfg.micBridgeEnabled {
                self.stopMicBridgeSession(sendClose: true)
            }
            if cfg.autoSwitchDefaultInput && !self.hostMicActive && !self.vm.isMicStreaming,
               SystemAudioRouter.defaultInputDevice()?.isBlackHole == true {
                self.restoreFallbackInputDevice(reason: "切换回退桌面麦")
            }
            self.refreshAudioInputState()
            if !cfg.enabled || !cfg.mouseModeEnabled {
                self.dispatcher.stopMouseLoop()
            }
            if !cfg.enabled {
                self.cancelKeyTimers()
                self.dispatcher.releaseAllHeld()
            }
            self.updateStatusIcon()
            self.schedulePopoverLayoutSync()
        }

        vm.onOpenSettings = { [weak self] in
            self?.openSettingsWindow(page: .mappings)
        }

        vm.onOpenKeymapGuide = { [weak self] in
            self?.openSettingsWindow(page: .overview)
        }

        vm.onOpenPage = { [weak self] page, section in
            self?.openSettingsWindow(page: page, section: section)
        }

        vm.onAppearanceChanged = { [weak self] mode in
            self?.applyAppearance(mode)
        }

        vm.onPopoverLayoutChanged = { [weak self] in
            self?.schedulePopoverLayoutSync()
        }

        vm.onRestartMonitors = { [weak self] in
            self?.startMonitors()
        }

        vm.onRequestAccessibility = { [weak self] in
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            _ = CGRequestPostEventAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self?.refreshAccessibilityStatus()
            }
        }

        vm.onRelaunchApp = { [weak self] in
            let appPath = Bundle.main.bundlePath
            let shouldReopenSettings = self?.settingsWindow?.isVisible == true
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            let argsFlag = shouldReopenSettings ? " --args --open-settings" : ""
            task.arguments = ["-c", "sleep 0.4; open -n \"\(appPath)\"\(argsFlag)"]
            try? task.run()
            NSApp.terminate(nil)
        }

        vm.onOpenAccessibilitySettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }

        vm.onRequestInputMonitoring = { [weak self] in
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                NSWorkspace.shared.open(url)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                self?.refreshAccessibilityStatus()
            }
        }

        vm.onOpenInputMonitoringSettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
                NSWorkspace.shared.open(url)
            }
        }

        vm.onOpenBluetoothSettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                NSWorkspace.shared.open(url)
            }
        }

        vm.onOpenSystemBluetooth = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                NSWorkspace.shared.open(url)
            }
        }

        vm.onOpenProfilesSettings = {
            if let url = URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        }

        vm.onRefreshPermissions = { [weak self] in
            guard let self else { return }
            self.refreshAccessibilityStatus()
            self.refreshAudioInputState()
            self.vm.refreshLaunchAtLogin()
        }

        vm.onToggleManualMic = { [weak self] in
            guard let self else { return }
            if self.vm.isMicStreaming || self.hostMicActive {
                self.stopMicBridgeSession(sendClose: true)
                self.vm.lastSignalText = "遥控器麦克风已停止"
            } else {
                self.beginHostHandsFreeMic(reason: "手动开麦", autoTrackInputClient: false)
            }
        }

        vm.onInstallVirtualMicDriver = { [weak self] in
            self?.installBundledVirtualMicDriver()
        }

        vm.onUninstallVirtualMicDriver = { [weak self] in
            self?.uninstallVirtualMicDriver()
        }

        vm.onInstallMobileConfig = { [weak self] in
            guard let url = self?.bundledMobileConfigURL() else { return }
            NSWorkspace.shared.open(url)
            if let pref = URL(string: "x-apple.systempreferences:com.apple.Profiles-Settings.extension") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    NSWorkspace.shared.open(pref)
                }
            }
            self?.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "—",
                rawHex: "",
                event: "已打开描述文件",
                actionSummary: "请在 系统设置 → 通用 → 设备管理 完成安装",
                isWarning: false
            ))
        }

        vm.onRevealMobileConfig = { [weak self] in
            guard let url = self?.bundledMobileConfigURL() else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }

        vm.onOpenConfigFile = { [weak self] in
            guard let self else { return }
            NSWorkspace.shared.activateFileViewerSelecting([self.configStore.fileURL])
        }

        vm.onApplyBatchProfile = { [weak self] profile in
            guard let self else { return }
            let nextBindings = profile.makeBindings()
            self.vm.config.bindings = nextBindings
            self.configStore.save(self.vm.config)
            self.vm.lastSignalText = "已批量套用：\(profile.title)"
            self.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "BATCH",
                rawHex: "",
                event: "套用方案",
                actionSummary: profile.title,
                isWarning: false
            ))
        }

        vm.onImportConfig = { [weak self] in
            guard let self else { return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.json]
            panel.canChooseDirectories = false
            guard panel.runModal() == .OK, let url = panel.url,
                  let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode(AppConfig.self, from: data),
                  !decoded.bindings.isEmpty else { return }
            self.vm.config = decoded
            self.configStore.save(decoded)
            self.adpcmDecoder.highNibbleFirst = decoded.micHighNibbleFirst
            if decoded.autoSwitchDefaultInput && !self.hostMicActive && !self.vm.isMicStreaming,
               SystemAudioRouter.defaultInputDevice()?.isBlackHole == true {
                self.restoreFallbackInputDevice(reason: "导入配置恢复桌面麦")
            }
            self.refreshAudioInputState()
            self.updateStatusIcon()
            self.vm.lastSignalText = "已导入配置：\(url.lastPathComponent)"
        }

        vm.onExportConfig = { [weak self] in
            guard let self else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "chromecast-remote-mappings.json"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(self.vm.config) {
                try? data.write(to: url, options: .atomic)
                self.vm.lastSignalText = "已导出：\(url.lastPathComponent)"
            }
        }

        vm.onTestAction = { [weak self] action in
            guard let self else { return }
            self.refreshAccessibilityStatus()
            if !self.dispatcher.trigger(action) {
                self.vm.lastSignalText = "未发送：缺少辅助功能权限"
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: .system,
                    code: "TEST",
                    rawHex: "",
                    event: "被系统拦截",
                    actionSummary: "缺少辅助功能/PostEvent 权限 (\(action.summary))",
                    isWarning: true
                ))
            }
        }

        vm.onResetDefaults = { [weak self] in
            guard let self else { return }
            let def = AppConfig.defaultConfig()
            self.vm.config = def
            self.configStore.save(def)
            self.adpcmDecoder.highNibbleFirst = def.micHighNibbleFirst
            if def.autoSwitchDefaultInput && !self.hostMicActive && !self.vm.isMicStreaming,
               SystemAudioRouter.defaultInputDevice()?.isBlackHole == true {
                self.restoreFallbackInputDevice(reason: "恢复默认切回桌面麦")
            }
            self.refreshAudioInputState()
            self.updateStatusIcon()
            self.schedulePopoverLayoutSync()
        }

        vm.onQuit = {
            NSApp.terminate(nil)
        }

        dispatcher.onToggleMouseMode = { [weak self] in
            guard let self else { return }
            self.vm.config.mouseModeEnabled.toggle()
            if !self.vm.config.mouseModeEnabled {
                self.dispatcher.stopMouseLoop()
            }
            self.configStore.save(self.vm.config)
            self.updateStatusIcon()
            self.vm.lastSignalText = self.vm.config.mouseModeEnabled ? "飞鼠模式：已开启" : "飞鼠模式：已关闭"
        }

        // Monitor callbacks
        iohidMonitor.onDeviceInfoChanged = { [weak self] info in
            guard let self else { return }
            self.vm.deviceInfo = info
            self.btleLogMonitor.targetDeviceUUID = self.iohidMonitor.physicalUUID
            self.updateStatusIcon()
            if info.connected {
                self.atvvMonitor.tryConnectIfNeeded()
            }
        }

        iohidMonitor.onUsageEvent = { [weak self] usage, reportID, payload in
            guard let self else { return }
            self.vm.iohidPacketCount += 1
            self.lastIOHIDEventAt = Date()
            self.lastIOHIDUsage = usage
            self.handleHIDUsage(usage, reportID: reportID, payload: payload, channel: .iohid)
        }

        iohidMonitor.onAccessDenied = { [weak self] denied in
            DispatchQueue.main.async {
                self?.vm.iohidOpenDenied = denied
            }
        }

        btleLogMonitor.onRunningChanged = { [weak self] running in
            self?.vm.isLogStreamRunning = running
        }

        btleLogMonitor.onRedactedPacket = { [weak self] reportID in
            guard let self else { return }
            self.vm.isLogRedacted = true
            self.vm.markProfileVerified(false)
            self.vm.redactedCount += 1
            self.vm.lastSignalText = "ID #\(reportID) 收到 <private>（需描述文件）"
            self.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .btleLog,
                code: "ID #\(reportID)",
                rawHex: "<private>",
                event: "报文被脱敏",
                actionSummary: "安装蓝牙调试描述文件后可解码",
                isWarning: true
            ))
        }

        btleLogMonitor.onUsageEvent = { [weak self] usage, reportID, payload in
            guard let self else { return }
            // Deduplicate if IOHID just delivered the same usage within 150 ms.
            if let ts = self.lastIOHIDEventAt, Date().timeIntervalSince(ts) < 0.15, self.lastIOHIDUsage == usage {
                return
            }
            self.vm.isLogRedacted = false
            self.vm.markProfileVerified(true)
            self.vm.decodedLogPacketCount += 1
            self.handleHIDUsage(usage, reportID: reportID, payload: payload, channel: .btleLog)
        }

        btleLogMonitor.onError = { [weak self] msg in
            self?.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .btleLog,
                code: "ERR",
                rawHex: "",
                event: "日志流提示",
                actionSummary: msg,
                isWarning: true
            ))
        }

        atvvMonitor.onStateChanged = { [weak self] st in
            guard let self else { return }
            self.vm.atvvState = st
            if st != .ready {
                self.stopMicBridgeSession(sendClose: false)
            }
        }

        atvvMonitor.onCapabilities = { [weak self] caps in
            guard let self else { return }
            self.activeCodec = caps.preferredCodec
            self.vm.atvvCapsSummary = caps.summary
            self.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .atvv,
                code: "CAPS",
                rawHex: "",
                event: "协商成功",
                actionSummary: caps.summary,
                isWarning: false
            ))
        }

        atvvMonitor.onAudioSync = { [weak self] codec, _, pred, idx in
            guard let self else { return }
            self.activeCodec = codec
            self.adpcmDecoder.reset(predictor: pred, stepIndex: idx)
            self.hasPendingAudioSync = !self.vm.isMicStreaming
        }

        atvvMonitor.onAudioStart = { [weak self] reason, codec, streamID, bytes in
            guard let self else { return }
            self.activeCodec = codec
            self.packetsInCurrentStream = 0
            if !self.hasPendingAudioSync {
                self.adpcmDecoder.reset()
            }
            self.hasPendingAudioSync = false
            self.micStopDrainTimer?.invalidate()
            self.micStopDrainTimer = nil
            self.restoreDefaultInputTimer?.invalidate()
            self.restoreDefaultInputTimer = nil
            if self.vm.config.micBridgeEnabled {
                let switchedNow = !self.suppressNextVoiceKeyStop
                    ? self.switchDefaultInputToBlackHole(reason: "语音流切至虚拟麦")
                    : false
                if self.audioBridge.start() {
                    self.vm.blackHoleDeviceName = self.audioBridge.targetDeviceName
                    self.vm.isMicStreaming = true
                    self.updateStatusIcon()
                } else if switchedNow {
                    self.restoreFallbackInputDevice(reason: "开麦失败恢复桌面麦")
                }
            }
            self.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .atvv,
                code: "MIC+",
                rawHex: BTLEServerLogParser.formatHex(bytes),
                event: reason == 0 ? "主机开麦就绪" : "语音流开启",
                actionSummary: "\(codec.label) · stream=\(streamID)",
                isWarning: false
            ))
        }

        atvvMonitor.onAudioStop = { [weak self] reason, bytes in
            guard let self else { return }
            let pkts = self.packetsInCurrentStream
            let pressElapsed = self.physicalVoicePressAt.map { Date().timeIntervalSince($0) } ?? 99
            let wasClosingHost = self.suppressNextVoiceKeyStop
            self.suppressNextVoiceKeyStop = false
            self.physicalVoicePressAt = nil

            self.vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .atvv,
                code: "MIC-",
                rawHex: BTLEServerLogParser.formatHex(bytes),
                event: "语音流结束",
                actionSummary: "reason=\(reason) · 本段 \(pkts) 包",
                isWarning: false
            ))

            // On 0x011B (quick tap yields 0 packets and delayed AUDIO_STOP ~1.3s) or 0x0110 (quick tap < 0.7s),
            // automatically promote to host MIC_OPEN hands-free streaming when toggle mode is active.
            let isShortTap = (pkts == 0 && pressElapsed <= 2.0) || (pressElapsed < 0.7)
            if !wasClosingHost && self.vm.config.micBridgeEnabled && self.vm.config.micAutoHandsFree && !self.hostMicActive && isShortTap {
                self.beginHostHandsFreeMic(reason: "短按免提续开")
                return
            }

            if !self.hostMicActive {
                self.scheduleAudioBridgeDrain()
            }
        }

        atvvMonitor.onAudioPacket = { [weak self] bytes in
            guard let self, self.vm.config.micBridgeEnabled else { return }
            if !self.audioBridge.isRunning {
                guard self.audioBridge.start() else { return }
                self.vm.blackHoleDeviceName = self.audioBridge.targetDeviceName
            }
            let ver = self.atvvMonitor.capabilities?.version ?? .v10
            let expected = self.atvvMonitor.capabilities?.frameSize ?? 0
            self.adpcmDecoder.highNibbleFirst = self.vm.config.micHighNibbleFirst
            let decoded = self.adpcmDecoder.decode(
                bytes: bytes,
                version: ver,
                expectedFrameSize: expected,
                gain: self.vm.config.micGain
            )
            self.audioBridge.enqueueMono(decoded.samples, inputSampleRate: self.activeCodec.sampleRate)
            self.packetsInCurrentStream += 1
            self.lastAudioPacketAt = Date()
            self.vm.audioPacketCount += 1
            self.vm.isMicStreaming = true
            self.vm.micLevel = self.vm.micLevel * 0.45 + decoded.rms * 0.55
            self.vm.micDCOffset = self.vm.micDCOffset * 0.85 + decoded.dcOffset * 0.15
        }

        atvvMonitor.onVoicePressed = { [weak self] bytes in
            guard let self else { return }
            let rawHex = BTLEServerLogParser.formatHex(bytes)
            if self.hostMicActive {
                // Second press: fire stop shortcut FIRST while BlackHole 2ch is still default input,
                // then close ATVV mic and restore fallback desktop mic after the drain delay.
                self.suppressNextVoiceKeyStop = true
                self.handleButtonDown(code: "voice", rawHex: rawHex, channel: .atvv)
                self.stopMicBridgeSession(sendClose: true)
            } else {
                self.suppressNextVoiceKeyStop = false
                self.physicalVoicePressAt = Date()
                if self.vm.config.micBridgeEnabled {
                    let switchedNow = self.switchDefaultInputToBlackHole(reason: "语音键切至虚拟麦")
                    if self.audioBridge.start() {
                        self.vm.blackHoleDeviceName = self.audioBridge.targetDeviceName
                    } else if switchedNow {
                        self.restoreFallbackInputDevice(reason: "开麦失败恢复桌面麦")
                    }
                }
                let delay = self.blackHolePropagationDelay()
                if delay > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.handleButtonDown(code: "voice", rawHex: rawHex, channel: .atvv)
                    }
                } else {
                    self.handleButtonDown(code: "voice", rawHex: rawHex, channel: .atvv)
                }
            }
        }

        atvvMonitor.onVoiceReleased = { [weak self] bytes in
            self?.handleButtonUp(code: "voice", rawHex: BTLEServerLogParser.formatHex(bytes), channel: .atvv)
        }
    }

    private func beginHostHandsFreeMic(reason: String, autoTrackInputClient: Bool = true) {
        guard atvvMonitor.state == .ready else { return }
        let switchedNow = switchDefaultInputToBlackHole(reason: reason)
        guard audioBridge.start() else {
            if switchedNow {
                restoreFallbackInputDevice(reason: "开麦失败恢复桌面麦")
            }
            vm.blackHoleDeviceName = nil
            vm.appendLog(SignalLogEntry(timestamp: Date(), channel: .atvv, code: "MIC", rawHex: "", event: "开麦失败", actionSummary: "未检测到虚拟麦克风（可在设置 → 音频一键安装内置驱动）", isWarning: true))
            return
        }
        vm.blackHoleDeviceName = audioBridge.targetDeviceName
        micStopDrainTimer?.invalidate()
        micStopDrainTimer = nil
        hostMicActive = true
        vm.isHandsFreeMicActive = true
        vm.isMicStreaming = true
        let now = Date()
        if hostMicSessionStartedAt == nil { hostMicSessionStartedAt = now }
        hostMicSegmentStartedAt = now
        lastAudioPacketAt = now
        micInputIdleTracker.begin(at: now, enabled: autoTrackInputClient)
        _ = micInputIdleTracker.update(hasActiveInputClient: SystemAudioRouter.hasExternalRunningInputClient(), at: now)
        adpcmDecoder.reset()
        hasPendingAudioSync = false
        atvvMonitor.sendMicOpen()
        updateStatusIcon()
        vm.lastSignalText = "🎙 遥控器开麦 → \(audioBridge.targetDeviceName ?? "Skylance Remote Mic")"
        vm.appendLog(SignalLogEntry(timestamp: Date(), channel: .atvv, code: "MIC", rawHex: "0C 00", event: reason, actionSummary: "输出到 \(audioBridge.targetDeviceName ?? "Skylance Remote Mic")", isWarning: false))

        micKeepAliveTimer?.invalidate()
        micKeepAliveTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            guard let self, self.hostMicActive else { return }
            self.atvvMonitor.sendMicExtend()
        }

        micWatchdogTimer?.invalidate()
        micWatchdogTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.tickMicWatchdog()
        }
    }

    private func tickMicWatchdog() {
        guard hostMicActive else { return }
        let now = Date()
        // Auto-stop remote mic when external recorder (e.g. MagicSpeak) finishes via keyboard fn / capsule click.
        if let stopReason = micInputIdleTracker.update(
            hasActiveInputClient: SystemAudioRouter.hasExternalRunningInputClient(),
            at: now
        ) {
            let (event, summary) = (stopReason == .clientStopped)
                ? ("录音结束自动停麦", "外部录音应用已停止")
                : ("无人录音自动停麦", "12 秒内无应用打开麦克风")
            vm.lastSignalText = "遥控器麦克风已自动停止"
            vm.appendLog(SignalLogEntry(timestamp: now, channel: .system, code: "MIC", rawHex: "", event: event, actionSummary: summary, isWarning: false))
            stopMicBridgeSession(sendClose: true)
            return
        }
        // 5-minute battery safety cap for forgotten hands-free sessions.
        if let start = hostMicSessionStartedAt, now.timeIntervalSince(start) >= 300 {
            vm.appendLog(SignalLogEntry(timestamp: now, channel: .atvv, code: "MIC", rawHex: "", event: "自动停麦", actionSummary: "达到 5 分钟省电上限", isWarning: false))
            stopMicBridgeSession(sendClose: true)
            return
        }
        // 0x011B ignores MIC_EXTEND and silently stops around ~60.6s; proactively reopen at 54s or on 2.0s stall.
        if vm.deviceInfo.isKnownShortPacketBatch {
            let segAge = hostMicSegmentStartedAt.map { now.timeIntervalSince($0) } ?? 0
            let stalled = lastAudioPacketAt.map { now.timeIntervalSince($0) > 2.2 } ?? false
            if segAge >= 54.0 || (segAge >= 5.0 && stalled) {
                hostMicSegmentStartedAt = now
                lastAudioPacketAt = now
                vm.appendLog(SignalLogEntry(timestamp: now, channel: .atvv, code: "MIC↻", rawHex: "0D→0C", event: "0x011B 分段续流", actionSummary: "绕过 60s 硬件断流 (~1.3s 空洞)", isWarning: false))
                atvvMonitor.sendMicClose()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                    guard let self, self.hostMicActive else { return }
                    self.adpcmDecoder.reset()
                    self.atvvMonitor.sendMicOpen()
                }
            }
        }
    }

    private func stopMicBridgeSession(sendClose: Bool) {
        micKeepAliveTimer?.invalidate()
        micKeepAliveTimer = nil
        micWatchdogTimer?.invalidate()
        micWatchdogTimer = nil
        let wasActive = hostMicActive || vm.isMicStreaming
        hostMicActive = false
        hostMicSessionStartedAt = nil
        hostMicSegmentStartedAt = nil
        micInputIdleTracker.reset()
        vm.isHandsFreeMicActive = false
        if sendClose && wasActive {
            atvvMonitor.sendMicClose()
        }
        scheduleAudioBridgeDrain()
    }

    private func scheduleAudioBridgeDrain() {
        micStopDrainTimer?.invalidate()
        vm.isMicStreaming = false
        vm.micLevel = 0.0
        updateStatusIcon()
        micStopDrainTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self, !self.hostMicActive, !self.vm.isMicStreaming else { return }
            self.audioBridge.stop()
        }
        restoreDefaultInputTimer?.invalidate()
        restoreDefaultInputTimer = nil
        if didSwitchDefaultInputToBlackHole && vm.config.autoSwitchDefaultInput {
            restoreDefaultInputTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: false) { [weak self] _ in
                guard let self, !self.hostMicActive, !self.vm.isMicStreaming else { return }
                self.restoreFallbackInputDevice(reason: "停麦恢复桌面麦")
            }
        }
    }

    private func blackHolePropagationDelay() -> TimeInterval {
        guard let ts = lastSwitchedToBlackHoleAt else { return 0 }
        let remaining = 0.025 - Date().timeIntervalSince(ts)
        return remaining > 0.001 ? remaining : 0
    }

    private func refreshAudioInputState() {
        let all = SystemAudioRouter.listInputDevices()
        let physical = all.filter { !$0.isBlackHole }
        if vm.physicalInputDevices != physical {
            vm.physicalInputDevices = physical
        }
        let defaultName = SystemAudioRouter.defaultInputDevice()?.name ?? "未知"
        if vm.currentDefaultInputName != defaultName {
            vm.currentDefaultInputName = defaultName
        }
        let bhName = SystemAudioRouter.preferredLoopbackInputDevice(from: all)?.name
            ?? VirtualMicAudioBridge.findLoopbackDevice()?.name
        if vm.blackHoleDeviceName != bhName {
            vm.blackHoleDeviceName = bhName
        }
        let installed = FileManager.default.fileExists(atPath: Self.installedVirtualMicPath)
        if vm.isSkylanceDriverInstalled != installed {
            vm.isSkylanceDriverInstalled = installed
        }
        let skylanceActive = bhName?.localizedCaseInsensitiveContains("Skylance") == true
        if vm.isSkylanceDriverActive != skylanceActive {
            vm.isSkylanceDriverActive = skylanceActive
        }
    }

    @discardableResult
    private func switchDefaultInputToBlackHole(reason: String) -> Bool {
        guard vm.config.autoSwitchDefaultInput else {
            refreshAudioInputState()
            return false
        }
        restoreDefaultInputTimer?.invalidate()
        restoreDefaultInputTimer = nil

        let devices = SystemAudioRouter.listInputDevices()
        let physical = devices.filter { !$0.isBlackHole }
        if vm.physicalInputDevices != physical {
            vm.physicalInputDevices = physical
        }
        guard let bh = SystemAudioRouter.preferredLoopbackInputDevice(from: devices) else {
            vm.blackHoleDeviceName = nil
            vm.currentDefaultInputName = SystemAudioRouter.defaultInputDevice()?.name ?? "未知"
            return false
        }
        vm.blackHoleDeviceName = bh.name
        let current = SystemAudioRouter.defaultInputDevice()
        if current?.id == bh.id {
            didSwitchDefaultInputToBlackHole = true
            vm.currentDefaultInputName = bh.name
            return false
        }
        if let current, !current.isBlackHole {
            savedPriorInputUID = current.uid
        }
        let ok = SystemAudioRouter.setDefaultInputDevice(bh.id)
        if ok {
            didSwitchDefaultInputToBlackHole = true
            lastSwitchedToBlackHoleAt = Date()
            vm.currentDefaultInputName = bh.name
            vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "MIC→",
                rawHex: "",
                event: reason,
                actionSummary: "\(current?.name ?? "原设备") → \(bh.name)",
                isWarning: false
            ))
        } else {
            vm.currentDefaultInputName = current?.name ?? "未知"
            vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "MIC!",
                rawHex: "",
                event: "切换默认输入失败",
                actionSummary: "无法切至 \(bh.name)",
                isWarning: true
            ))
        }
        return ok
    }

    private func restoreFallbackInputDevice(reason: String) {
        restoreDefaultInputTimer?.invalidate()
        restoreDefaultInputTimer = nil

        let devices = SystemAudioRouter.listInputDevices()
        let physical = devices.filter { !$0.isBlackHole }
        if vm.physicalInputDevices != physical {
            vm.physicalInputDevices = physical
        }
        let current = SystemAudioRouter.defaultInputDevice()
        guard let target = SystemAudioRouter.resolveFallbackDevice(
            from: devices,
            preferredName: vm.config.fallbackInputDeviceName,
            priorUID: savedPriorInputUID
        ) else {
            vm.currentDefaultInputName = current?.name ?? "未知"
            didSwitchDefaultInputToBlackHole = false
            return
        }
        if current?.id == target.id {
            vm.currentDefaultInputName = target.name
            didSwitchDefaultInputToBlackHole = false
            savedPriorInputUID = nil
            lastSwitchedToBlackHoleAt = nil
            return
        }
        if let current, !current.isBlackHole {
            vm.currentDefaultInputName = current.name
            didSwitchDefaultInputToBlackHole = false
            savedPriorInputUID = nil
            lastSwitchedToBlackHoleAt = nil
            return
        }
        if SystemAudioRouter.setDefaultInputDevice(target.id) {
            vm.currentDefaultInputName = target.name
            didSwitchDefaultInputToBlackHole = false
            savedPriorInputUID = nil
            lastSwitchedToBlackHoleAt = nil
            vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "MIC←",
                rawHex: "",
                event: reason,
                actionSummary: "\(current?.name ?? "虚拟麦克风") → \(target.name)",
                isWarning: false
            ))
        } else {
            vm.currentDefaultInputName = current?.name ?? "未知"
        }
    }

    private func startMonitors() {
        cancelKeyTimers()
        dispatcher.releaseAllHeld()
        vm.isLogRedacted = false
        iohidMonitor.start()
        btleLogMonitor.targetDeviceUUID = iohidMonitor.physicalUUID
        btleLogMonitor.start()
        atvvMonitor.start()
        vm.appendLog(SignalLogEntry(
            timestamp: Date(),
            channel: .system,
            code: "—",
            rawHex: "",
            event: "监听已启动",
            actionSummary: "IOHID + BTLEServer + ATVV",
            isWarning: false
        ))
    }

    private static let installedVirtualMicPath = "/Library/Audio/Plug-Ins/HAL/SkylanceVirtualMic.driver"

    private func bundledVirtualMicDriverURL() -> URL? {
        if let res = Bundle.main.url(forResource: "SkylanceVirtualMic", withExtension: "driver"),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("Contents/MacOS/SkylanceVirtualMic").path) {
            return res
        }
        let fallback = URL(fileURLWithPath: "/Applications/ChromecastRemote.app/Contents/Resources/SkylanceVirtualMic.driver")
        if FileManager.default.fileExists(atPath: fallback.appendingPathComponent("Contents/MacOS/SkylanceVirtualMic").path) {
            return fallback
        }
        return nil
    }

    private static func shellSingleQuoted(_ raw: String) -> String {
        "'" + raw.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptQuoted(_ raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private func runPrivilegedShell(_ command: String, completion: @escaping (Bool, String) -> Void) {
        let script = "do shell script \(Self.appleScriptQuoted(command)) with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            let errPipe = Pipe()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            proc.arguments = ["-e", script]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = errPipe
            do {
                try proc.run()
            } catch {
                DispatchQueue.main.async { completion(false, error.localizedDescription) }
                return
            }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                completion(proc.terminationStatus == 0, errText)
            }
        }
    }

    private func installBundledVirtualMicDriver() {
        guard !vm.isInstallingVirtualMic else { return }
        guard let srcURL = bundledVirtualMicDriverURL() else {
            vm.appendLog(SignalLogEntry(
                timestamp: Date(),
                channel: .system,
                code: "DRV!",
                rawHex: "",
                event: "缺少内置驱动包",
                actionSummary: "未找到 SkylanceVirtualMic.driver",
                isWarning: true
            ))
            return
        }
        stopMicBridgeSession(sendClose: true)
        vm.isInstallingVirtualMic = true
        let src = Self.shellSingleQuoted(srcURL.path)
        let dst = Self.shellSingleQuoted(Self.installedVirtualMicPath)
        let cmd = """
        mkdir -p /Library/Audio/Plug-Ins/HAL && \
        rm -rf \(dst) && \
        ditto \(src) \(dst) && \
        chown -R root:wheel \(dst) && \
        chmod 755 \(dst) \(dst)/Contents \(dst)/Contents/MacOS \(dst)/Contents/MacOS/SkylanceVirtualMic && \
        chmod 644 \(dst)/Contents/Info.plist && \
        launchctl kickstart -kp system/com.apple.audio.coreaudiod
        """
        runPrivilegedShell(cmd) { [weak self] ok, errText in
            guard let self else { return }
            self.vm.isInstallingVirtualMic = false
            if ok {
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: .system,
                    code: "DRV+",
                    rawHex: "",
                    event: "已安装内置虚拟麦",
                    actionSummary: "Skylance Remote Mic (正在重载 coreaudiod)",
                    isWarning: false
                ))
                for delay in [0.5, 1.5, 3.0, 5.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.refreshAudioInputState()
                    }
                }
            } else if !errText.contains("-128") {
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: .system,
                    code: "DRV!",
                    rawHex: "",
                    event: "安装虚拟麦失败",
                    actionSummary: errText.isEmpty ? "授权未完成" : errText,
                    isWarning: true
                ))
            }
            self.refreshAudioInputState()
        }
    }

    private func uninstallVirtualMicDriver() {
        guard !vm.isInstallingVirtualMic else { return }
        stopMicBridgeSession(sendClose: true)
        vm.isInstallingVirtualMic = true
        let dst = Self.shellSingleQuoted(Self.installedVirtualMicPath)
        let cmd = "rm -rf \(dst) && launchctl kickstart -kp system/com.apple.audio.coreaudiod"
        runPrivilegedShell(cmd) { [weak self] ok, errText in
            guard let self else { return }
            self.vm.isInstallingVirtualMic = false
            if ok {
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: .system,
                    code: "DRV-",
                    rawHex: "",
                    event: "已卸载内置虚拟麦",
                    actionSummary: "SkylanceVirtualMic.driver 已移除",
                    isWarning: false
                ))
                for delay in [0.5, 1.5, 3.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.refreshAudioInputState()
                    }
                }
            } else if !errText.contains("-128") {
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: .system,
                    code: "DRV!",
                    rawHex: "",
                    event: "卸载虚拟麦失败",
                    actionSummary: errText.isEmpty ? "授权未完成" : errText,
                    isWarning: true
                ))
            }
            self.refreshAudioInputState()
        }
    }

    private func bundledMobileConfigURL() -> URL? {
        if let res = Bundle.main.url(forResource: "ChromecastRemote-BluetoothLogging", withExtension: "mobileconfig") {
            return res
        }
        let fallback = URL(fileURLWithPath: "/Applications/ChromecastRemote.app/Contents/Resources/ChromecastRemote-BluetoothLogging.mobileconfig")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    // MARK: - Unified Press / Release / Long-Press / Repeat State Machine

    private func handleHIDUsage(_ usage: UInt16, reportID: Int, payload: [UInt8], channel: SignalChannel) {
        let hex = "R\(reportID): " + BTLEServerLogParser.formatHex(payload)
        if usage == 0 {
            if let prev = activeCode {
                handleButtonUp(code: prev, rawHex: hex, channel: channel)
            }
            return
        }
        let code = RemoteButtonCatalog.normalizeUsageCode(usage)
        if activeCode == code {
            return
        }
        if let prev = activeCode {
            handleButtonUp(code: prev, rawHex: "", channel: channel)
        }
        handleButtonDown(code: code, rawHex: hex, channel: channel)
    }

    private func handleButtonDown(code: String, rawHex: String, channel: SignalChannel) {
        cancelKeyTimers()
        activeCode = code
        activeLongPressFired = false
        vm.lastActiveCode = code

        let binding = vm.ensureBindingExists(code: code)
        vm.lastSignalText = "↓ \(binding.label) (\(code) · \(channel.rawValue))"

        guard vm.config.enabled else {
            vm.appendLog(SignalLogEntry(timestamp: Date(), channel: channel, code: code, rawHex: rawHex, event: "按下（已暂停）", actionSummary: binding.press.summary, isWarning: false))
            return
        }

        if vm.config.mouseModeEnabled && code != "voice" && binding.press.kind != .toggleMouseMode {
            if dispatcher.handleMouseModePress(code: code) {
                vm.appendLog(SignalLogEntry(timestamp: Date(), channel: channel, code: code, rawHex: rawHex, event: "飞鼠按下", actionSummary: "光标/点击/滚动", isWarning: false))
                scheduleSafetyRelease(code: code)
                return
            }
        }

        let hasLongPress = (binding.longPress.map { $0.kind != ActionKind.none } ?? false)

        if binding.press.kind == .modifierHold {
            activeHoldAction = binding.press
            dispatcher.beginHold(binding.press)
            vm.appendLog(SignalLogEntry(timestamp: Date(), channel: channel, code: code, rawHex: rawHex, event: "按住开始", actionSummary: binding.press.summary, isWarning: false))
        } else if hasLongPress {
            // Defer single-press until release so long-press doesn't double-fire.
            let delay = max(0.25, Double(vm.config.longPressMs) / 1000.0)
            keyHoldScheduler.scheduleLongPress(after: delay) { [weak self] in
                guard let self, self.activeCode == code, let lp = binding.longPress else { return }
                self.activeLongPressFired = true
                self.triggerWithMicCoordination(
                    lp,
                    code: code,
                    rawHex: rawHex,
                    channel: channel,
                    bindingLabel: binding.label,
                    eventName: "长按触发",
                    statusPrefix: "⏱ 长按",
                    allowRepeat: false
                )
            }
            vm.appendLog(SignalLogEntry(timestamp: Date(), channel: channel, code: code, rawHex: rawHex, event: "按下等待", actionSummary: "单击:\(binding.press.summary) / 长按:\(binding.longPress!.summary)", isWarning: false))
        } else {
            triggerWithMicCoordination(
                binding.press,
                code: code,
                rawHex: rawHex,
                channel: channel,
                bindingLabel: binding.label,
                eventName: "按下触发",
                allowRepeat: true
            )
        }
        scheduleSafetyRelease(code: code)
    }

    private func handleButtonUp(code: String, rawHex: String, channel: SignalChannel) {
        let wasActive = (activeCode == code)
        let firedLong = activeLongPressFired
        let holdAction = activeHoldAction
        if wasActive {
            cancelKeyTimers()
            activeCode = nil
            activeLongPressFired = false
            activeHoldAction = nil
            btleLogMonitor.updateActiveUsage(nil)
        }
        if vm.lastActiveCode == code {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                if self?.activeCode != code && self?.vm.lastActiveCode == code {
                    self?.vm.lastActiveCode = nil
                }
            }
        }

        if let holdAction {
            dispatcher.endHold(holdAction)
            vm.appendLog(SignalLogEntry(timestamp: Date(), channel: channel, code: code, rawHex: rawHex, event: "按住松开", actionSummary: holdAction.summary, isWarning: false))
            return
        }

        if vm.config.mouseModeEnabled && dispatcher.handleMouseModeRelease(code: code) {
            return
        }

        guard wasActive, vm.config.enabled else { return }
        if let binding = vm.config.bindings.first(where: { $0.code == code }),
           let lp = binding.longPress, lp.kind != .none, !firedLong {
            triggerWithMicCoordination(
                binding.press,
                code: code,
                rawHex: rawHex,
                channel: channel,
                bindingLabel: binding.label,
                eventName: "松开单击",
                statusPrefix: "↑",
                allowRepeat: false
            )
        } else if !rawHex.isEmpty {
            vm.appendLog(SignalLogEntry(timestamp: Date(), channel: channel, code: code, rawHex: rawHex, event: "松开", actionSummary: "", isWarning: false))
        }
    }

    private func triggerWithMicCoordination(
        _ action: MappedAction,
        code: String,
        rawHex: String,
        channel: SignalChannel,
        bindingLabel: String,
        eventName: String,
        statusPrefix: String? = nil,
        allowRepeat: Bool
    ) {
        let dispatchNow: () -> Void = { [weak self] in
            guard let self else { return }
            let sent = self.dispatcher.trigger(action)
            if !sent && action.kind != .none {
                self.refreshAccessibilityStatus()
                self.vm.lastSignalText = "⚠ 未发送 \(action.summary)（需辅助功能权限）"
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: channel,
                    code: code,
                    rawHex: rawHex,
                    event: "未发送(缺权限)",
                    actionSummary: "需开启辅助功能并重启 -> \(action.summary)",
                    isWarning: true
                ))
            } else {
                if let prefix = statusPrefix {
                    self.vm.lastSignalText = "\(prefix) \(bindingLabel) → \(action.summary)"
                }
                self.vm.appendLog(SignalLogEntry(
                    timestamp: Date(),
                    channel: channel,
                    code: code,
                    rawHex: rawHex,
                    event: eventName,
                    actionSummary: action.summary,
                    isWarning: false
                ))
            }
            if allowRepeat && sent && action.repeatable && self.activeCode == code {
                self.keyHoldScheduler.scheduleRepeat(initialDelay: 0.36, interval: 0.085) { [weak self] in
                    guard let self, self.activeCode == code else { return }
                    self.dispatcher.trigger(action)
                }
            }
        }

        // Non-voice physical keys mapped to Escape cancel or MagicSpeak dictation/translation (fn / fn+shift)
        // coordinate the ATVV remote mic & default input routing around shortcut dispatch.
        if code != "voice" {
            let isEscape = action.kind == .keyCombo && action.keyCode == 53 && (action.modifiers ?? []).isEmpty
            if isEscape {
                dispatchNow()
                if hostMicActive || vm.isMicStreaming || didSwitchDefaultInputToBlackHole {
                    stopMicBridgeSession(sendClose: true)
                }
                return
            }
            let isVoiceShortcut = (action.kind == .modifierChord && (action.modifiers ?? []).contains(ModifierName.fn.rawValue))
                || (action.kind == .modifierTap && action.modifier == ModifierName.fn.rawValue)
            if isVoiceShortcut && vm.config.micBridgeEnabled && atvvMonitor.state == .ready {
                if hostMicActive || vm.isMicStreaming {
                    dispatchNow()
                    stopMicBridgeSession(sendClose: true)
                } else {
                    beginHostHandsFreeMic(reason: "快捷键联动开麦")
                    let delay = blackHolePropagationDelay()
                    if delay > 0 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                            dispatchNow()
                        }
                    } else {
                        dispatchNow()
                    }
                }
                return
            }
        }

        dispatchNow()
    }

    private func scheduleSafetyRelease(code: String) {
        // 60s safety guard: allows long hold-to-talk while preventing eternal stuck keys if remote goes out of range.
        keyHoldScheduler.scheduleSafetyTimeout(after: 60.0) { [weak self] in
            guard let self, self.activeCode == code else { return }
            self.handleButtonUp(code: code, rawHex: "timeout", channel: .system)
        }
    }

    private func cancelKeyTimers() {
        keyHoldScheduler.cancelAll()
    }
}
