// Copyright (c) 2026 Skylance. All rights reserved.
import AppKit
import ApplicationServices
import Foundation

final class ActionDispatcher {
    var onToggleMouseMode: (() -> Void)?

    private enum Direction: String {
        case up = "0x0042"
        case down = "0x0043"
        case left = "0x0044"
        case right = "0x0045"
    }

    private struct ModifierStep {
        let delayMS: Int
        let modifier: ModifierName
        let down: Bool
    }

    private final class ModifierSequence {
        var pressed: Set<ModifierName> = []
    }

    private let lock = NSRecursiveLock()
    private var generation: UInt64 = 0
    private var held: Set<ModifierName> = []
    private var modifierCounts: [ModifierName: Int] = [:]
    private var activeModifiers: [ModifierName] = []
    private var directions: Set<Direction> = []
    private var mouseStartedAt: TimeInterval?
    private var mouseTimer: DispatchSourceTimer?

    deinit { releaseAllHeld() }

    static func hasEventPostPermission() -> Bool {
        AXIsProcessTrusted() && CGPreflightPostEventAccess()
    }

    func releaseAllHeld() {
        lock.withLock {
            generation += 1
            held.removeAll()
            modifierCounts.removeAll()
            let canPost = Self.hasEventPostPermission()
            while let modifier = activeModifiers.popLast() {
                if canPost { postModifierChange(modifier, down: false) }
            }
            stopMouseLoop()
        }
    }

    func handleMouseModePress(code: String) -> Bool {
        if let direction = Direction(rawValue: code) {
            lock.withLock {
                directions.insert(direction)
                startMouseLoopIfNeeded()
            }
            return true
        }
        switch code {
        case "0x0041": click(.left)
        case "0x0224": click(.right)
        case "0x00E9": scroll(4)
        case "0x00EA": scroll(-4)
        default: return false
        }
        return true
    }

    func handleMouseModeRelease(code: String) -> Bool {
        if let direction = Direction(rawValue: code) {
            lock.withLock {
                directions.remove(direction)
                if directions.isEmpty { stopMouseLoop() }
            }
            return true
        }
        return ["0x0041", "0x0224", "0x00E9", "0x00EA"].contains(code)
    }

    func stopMouseLoop() {
        lock.withLock {
            mouseTimer?.cancel()
            mouseTimer = nil
            directions.removeAll()
            mouseStartedAt = nil
        }
    }

    func beginHold(_ action: MappedAction) {
        guard action.kind == .modifierHold,
              let raw = action.modifier,
              let modifier = ModifierName(rawValue: raw) else { return }
        lock.withLock {
            guard !held.contains(modifier), setModifier(modifier, down: true) else { return }
            held.insert(modifier)
        }
    }

    func endHold(_ action: MappedAction) {
        guard action.kind == .modifierHold,
              let raw = action.modifier,
              let modifier = ModifierName(rawValue: raw) else { return }
        lock.withLock {
            guard held.remove(modifier) != nil else { return }
            setModifier(modifier, down: false)
        }
    }

    @discardableResult
    func trigger(_ action: MappedAction) -> Bool {
        switch action.kind {
        case .none:
            return true
        case .toggleMouseMode:
            onToggleMouseMode?()
            return true
        case .shell:
            let command = action.payload?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !command.isEmpty else { return false }
            Self.run("/bin/zsh", arguments: ["-lc", command])
            return true
        case .openApp:
            return openApplication(action.payload)
        case .system:
            guard let system = action.systemAction.flatMap(SystemAction.init(rawValue:)) else { return false }
            if system == .sleepDisplay {
                Self.run("/usr/bin/pmset", arguments: ["displaysleepnow"])
                return true
            }
            guard Self.hasEventPostPermission() else { return false }
            return triggerSystem(system)
        case .keyCombo:
            guard Self.hasEventPostPermission(), let keyCode = action.keyCode else { return false }
            return keyCombo(keyCode, modifiers: Self.modifiers(for: action))
        case .modifierTap, .modifierHold, .doubleModifier:
            guard Self.hasEventPostPermission() else { return false }
            let isDouble = action.kind == .doubleModifier
            let modifier = action.modifier.flatMap(ModifierName.init(rawValue:)) ?? (isDouble ? .option : .fn)
            let timing = isDouble ? [0, 35, 115, 155] : [0, action.kind == .modifierHold ? 120 : 45]
            runModifierSteps(timing.enumerated().map {
                ModifierStep(delayMS: $0.element, modifier: modifier, down: $0.offset.isMultiple(of: 2))
            })
            return true
        case .modifierChord:
            guard Self.hasEventPostPermission() else { return false }
            let modifiers = Self.modifiers(for: action)
            guard !modifiers.isEmpty else { return false }
            let releaseStart = (modifiers.count - 1) * 25 + 35
            let presses = modifiers.enumerated().map {
                ModifierStep(delayMS: $0.offset * 25, modifier: $0.element, down: true)
            }
            let releases = modifiers.reversed().enumerated().map {
                ModifierStep(delayMS: releaseStart + $0.offset * 25, modifier: $0.element, down: false)
            }
            runModifierSteps(presses + releases)
            return true
        case .media:
            guard Self.hasEventPostPermission(),
                  let media = action.mediaKey.flatMap(MediaAction.init(rawValue:)) else { return false }
            return postMedia(media)
        case .text:
            guard Self.hasEventPostPermission(),
                  let text = action.payload, !text.isEmpty else { return false }
            return postText(text)
        }
    }

    static func chunkUTF16(_ text: String, maxUnits: Int = 20) -> [[UInt16]] {
        let units = Array(text.utf16)
        let limit = max(1, maxUnits)
        var chunks: [[UInt16]] = []
        var start = 0
        while start < units.count {
            var end = start + min(limit, units.count - start)
            if end < units.count, (0xD800...0xDBFF).contains(units[end - 1]) {
                // A scalar that needs two units remains whole even when the caller requests one.
                end += end == start + 1 ? 1 : -1
            }
            chunks.append(Array(units[start..<end]))
            start = end
        }
        return chunks
    }

    static func mouseVector(horizontal: Int, vertical: Int, speed: Double) -> (dx: Double, dy: Double) {
        let scaledSpeed = horizontal != 0 && vertical != 0 ? speed / sqrt(2.0) : speed
        return (Double(horizontal) * scaledSpeed, Double(vertical) * scaledSpeed)
    }

    static func modifierFlags(_ modifiers: [ModifierName]) -> CGEventFlags {
        modifiers.reduce(CGEventFlags(rawValue: 0x100)) { current, modifier in
            let flags: CGEventFlags
            let device: UInt64
            switch modifier {
            case .control: (flags, device) = (.maskControl, 0x0001)
            case .shift: (flags, device) = (.maskShift, 0x0002)
            case .command: (flags, device) = (.maskCommand, 0x0008)
            case .rightCommand: (flags, device) = (.maskCommand, 0x0010)
            case .option: (flags, device) = (.maskAlternate, 0x0020)
            case .rightOption: (flags, device) = (.maskAlternate, 0x0040)
            case .fn: (flags, device) = (.maskSecondaryFn, 0)
            }
            return CGEventFlags(rawValue: current.rawValue | flags.rawValue | device)
        }
    }

    private static func modifiers(for action: MappedAction) -> [ModifierName] {
        var seen: Set<ModifierName> = []
        return (action.modifiers ?? []).compactMap(ModifierName.init(rawValue:)).filter { seen.insert($0).inserted }
    }

    private func triggerSystem(_ system: SystemAction) -> Bool {
        switch system {
        case .spotlight: keyCombo(49, modifiers: [.command])
        case .missionControl: keyCombo(126, modifiers: [.control])
        case .showDesktop: keyCombo(103, modifiers: [])
        case .appSwitch: keyCombo(48, modifiers: [.command])
        case .lockScreen: keyCombo(12, modifiers: [.control, .command])
        case .screenshotArea: keyCombo(21, modifiers: [.shift, .command])
        case .sleepDisplay: false
        }
    }

    private func keyCombo(_ code: UInt16, modifiers: [ModifierName]) -> Bool {
        lock.withLock {
            let source = CGEventSource(stateID: .hidSystemState)
            guard Self.hasEventPostPermission(),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
            let pressed = modifiers.filter { setModifier($0, down: true) }
            let flags = Self.modifierFlags(activeModifiers)
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
            for modifier in pressed.reversed() { setModifier(modifier, down: false) }
            return true
        }
    }

    private func runModifierSteps(_ steps: [ModifierStep]) {
        lock.withLock {
            guard Self.hasEventPostPermission() else { return }
            let token = generation
            let sequence = ModifierSequence()
            let start = DispatchTime.now()
            for step in steps {
                if step.delayMS == 0 {
                    apply(step, to: sequence)
                } else {
                    DispatchQueue.main.asyncAfter(deadline: start + .milliseconds(step.delayMS)) { [weak self] in
                        guard let self else { return }
                        self.lock.withLock {
                            guard self.generation == token else { return }
                            self.apply(step, to: sequence)
                        }
                    }
                }
            }
        }
    }

    private func apply(_ step: ModifierStep, to sequence: ModifierSequence) {
        if step.down {
            if setModifier(step.modifier, down: true) { sequence.pressed.insert(step.modifier) }
        } else if sequence.pressed.remove(step.modifier) != nil {
            setModifier(step.modifier, down: false)
        }
    }

    @discardableResult
    private func setModifier(_ modifier: ModifierName, down: Bool) -> Bool {
        let count = modifierCounts[modifier] ?? 0
        if down {
            guard Self.hasEventPostPermission() else { return false }
            if count == 0 {
                activeModifiers.append(modifier)
                postModifierChange(modifier, down: true)
            }
            modifierCounts[modifier] = count + 1
        } else if count == 1 {
            modifierCounts[modifier] = nil
            activeModifiers.removeAll { $0 == modifier }
            if Self.hasEventPostPermission() { postModifierChange(modifier, down: false) }
        } else if count > 1 {
            modifierCounts[modifier] = count - 1
        }
        return true
    }

    private func postModifierChange(_ modifier: ModifierName, down: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: modifier.keyCode, keyDown: down) else { return }
        event.type = .flagsChanged
        event.flags = Self.modifierFlags(activeModifiers)
        event.post(tap: .cghidEventTap)
    }

    private func postMedia(_ media: MediaAction) -> Bool {
        let events = [0xA, 0xB].compactMap { state in
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [],
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: Int(media.nxKeyType) << 16 | (state << 8), data2: -1)?.cgEvent
        }
        guard events.count == 2 else { return false }
        for event in events { event.post(tap: .cghidEventTap) }
        return true
    }

    private func postText(_ text: String) -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        for chunk in Self.chunkUTF16(text) {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { return false }
            chunk.withUnsafeBufferPointer { units in
                down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units.baseAddress)
                up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units.baseAddress)
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
        return true
    }

    private static func run(_ path: String, arguments: [String]) {
        DispatchQueue.global(qos: .userInitiated).async {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: path)
            child.arguments = arguments
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try? child.run()
        }
    }

    private func openApplication(_ payload: String?) -> Bool {
        let target = payload?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !target.isEmpty else { return false }
        let path = (target as NSString).expandingTildeInPath
        let workspace = NSWorkspace.shared
        let url = FileManager.default.fileExists(atPath: path)
            ? URL(fileURLWithPath: path)
            : workspace.urlForApplication(withBundleIdentifier: target)
        guard let url else { return false }
        workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        return true
    }

    private func startMouseLoopIfNeeded() {
        guard mouseTimer == nil else { return }
        mouseStartedAt = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .nanoseconds(1_000_000_000 / 60), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.moveMouse() }
        mouseTimer = timer
        timer.activate()
    }

    private func moveMouse() {
        lock.withLock {
            guard let startedAt = mouseStartedAt, Self.hasEventPostPermission() else { return }
            let horizontal = (directions.contains(.right) ? 1 : 0) - (directions.contains(.left) ? 1 : 0)
            let vertical = (directions.contains(.down) ? 1 : 0) - (directions.contains(.up) ? 1 : 0)
            guard horizontal != 0 || vertical != 0, let location = CGEvent(source: nil)?.location else { return }
            let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
            let speed = min(22, 5.5 + elapsed * 18)
            let vector = Self.mouseVector(horizontal: horizontal, vertical: vertical, speed: speed)
            let next = CGPoint(x: location.x + vector.dx, y: location.y + vector.dy)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: next, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
    }

    private func click(_ button: CGMouseButton) {
        guard Self.hasEventPostPermission(), let location = CGEvent(source: nil)?.location,
              let down = CGEvent(mouseEventSource: nil, mouseType: button == .left ? .leftMouseDown : .rightMouseDown,
                                 mouseCursorPosition: location, mouseButton: button),
              let up = CGEvent(mouseEventSource: nil, mouseType: button == .left ? .leftMouseUp : .rightMouseUp,
                               mouseCursorPosition: location, mouseButton: button) else { return }
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private func scroll(_ lines: Int32) {
        guard Self.hasEventPostPermission() else { return }
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                wheel1: lines, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }
}
