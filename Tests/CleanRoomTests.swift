// Copyright (c) 2026 Skylance. All rights reserved.
import Foundation

@main
struct CleanRoomTests {
    private struct Failure: Error {
        let detail: String
    }

    private static func expect(
        _ result: @autoclosure () -> Bool, _ detail: String = "",
        line: Int = #line
    ) throws {
        if !result() { throw Failure(detail: "line \(line) \(detail)") }
    }

    private static func equal<T: Equatable>(
        _ actual: T, _ expected: T, line: Int = #line
    ) throws {
        try expect(actual == expected, "got \(actual), expected \(expected)", line: line)
    }

    private static func near(_ actual: Float, _ expected: Float, line: Int = #line) throws {
        try expect(abs(actual - expected) < 0.000001, "got \(actual), expected \(expected)", line: line)
    }

    static func main() {
        let cases: [(String, () throws -> Void)] = [
            ("log report formats", logReports), ("log dispatch and malformed inputs", logEdges),
            ("HID usage table and packet variants", usage), ("report attribution", attribution),
            ("ATVV capabilities", capabilities), ("ATVV control packets", control),
            ("ADPCM continuity and nibble order", adpcmContinuity),
            ("ADPCM frame header statistics", adpcmHeader), ("ADPCM clamps and empty input", adpcmClamps),
            ("ring mirror and silence", ringMirror), ("ring wrap and overflow", ringWrap),
            ("ring oversized write and clear", ringLarge), ("ring variable-size stream", ringStream),
            ("enum wire values and labels", enums), ("model summaries and device metadata", summaries),
            ("default bindings", bindings), ("preset titles and actions", presets),
            ("batch profile metadata and overlays", profiles), ("entire key name table", keyNames),
            ("legacy JSON defaults", legacy), ("configuration file round trip and fallback", configStore),
            ("pmset battery scanner", battery), ("default input fallback priority", routing),
            ("input client idle transitions", idle), ("Unicode chunking", unicode),
            ("mouse vectors and modifier flags", actionMath), ("scheduler one-shot and slot replacement", schedulerOnce),
            ("scheduler cancellation of queued and repeating work", schedulerCancel),
            ("scheduler interval and callback cancellation", schedulerRepeat),
            ("scheduler lifetime with pending work", schedulerLifetime)
        ]
        var passed = 0
        for (name, run) in cases {
            do {
                try run()
                passed += 1
                print("PASS \(name)")
            } catch {
                print("FAIL \(name) — \(error)")
            }
        }
        print("\(passed)/\(cases.count) passed")
        if passed != cases.count { exit(EXIT_FAILURE) }
    }

    private static func logReports() throws {
        let marker = "Updated input report for ID #"
        for (body, bytes): (String, [UInt8]) in [
            ("{length = 2, bytes = 0xe900}", [0xE9, 0]),
            ("{bytes = 0X ea 00 00, length = 3}", [0xEA, 0, 0]),
            ("<e9 00 01>", [0xE9, 0, 1]),
            (" { bytes\t=\t0x0000 }", [0, 0])
        ] {
            try equal(BTLEServerLogParser.parse(line: marker + "2: " + body), .report(reportID: 2, bytes: bytes))
        }
        try equal(BTLEServerLogParser.parse(line: marker + "1:<00 11>"), .report(reportID: 1, bytes: [0, 17]))
        try equal(BTLEServerLogParser.parse(line: marker + "1:<03>"), .report(reportID: 1, bytes: [3]))
        try equal(BTLEServerLogParser.parse(line: marker + "2: <private> (redacted)"), .redacted(reportID: 2))
        try equal(BTLEServerLogParser.formatHex([0, 10, 255]), "00 0A FF")
        try equal(BTLEServerLogParser.formatHex([]), "")
    }

    private static func logEdges() throws {
        for type in ["indication", "notification"] {
            let prefix = "bluetoothd Dispatching GATT \(type) for device \""
            try equal(BTLEServerLogParser.parse(line: prefix + "ab12-Ff\""), .dispatch(deviceUUID: "AB12-FF"))
            for invalid in ["ab", "\"", "az\"", "a b\""] {
                try equal(BTLEServerLogParser.parse(line: prefix + invalid), nil)
            }
        }
        let prefix = "Updated input report for ID #"
        for invalid in ["2: <ABC>", "2: <0g>", "2: <ab", "2: <>", "2 <ab>", "a: <ab>",
                        "2: {bytes=0xab", "2: {notbytes=0xab}", "2: {bytes=0xab:}",
                        "2: {x=0} bytes = 0xaa", "999999999999999999999999: <ab>"] {
            try equal(BTLEServerLogParser.parse(line: prefix + invalid), nil)
        }
        for invalid in ["", "0", "a０", "é0", "12 34"] {
            try equal(BTLEServerLogParser.decodeHex(invalid), nil)
        }
        try equal(BTLEServerLogParser.decodeHex("aaFF00"), [170, 255, 0])
        try equal(BTLEServerLogParser.parse(line: ""), nil)
        let long = String(repeating: "x", count: 70_000)
        try equal(BTLEServerLogParser.parse(line: long), nil)
        try equal(BTLEServerLogParser.parse(line: long + prefix + "2: <0102>"),
                  .report(reportID: 2, bytes: [1, 2]))
    }

    private static func usage() throws {
        let expected: [UInt16] = [0x019E, 0x00CD, 0x0042, 0x0043, 0x0044, 0x0045, 0x0041, 0x00E2,
                                  0x0221, 0x0223, 0x0224, 0x00E9, 0x00EA, 0x0077, 0x0078, 0x0079, 0x0089]
        try equal(RemoteButtonCatalog.report1IndexToUsage.count, 17)
        for (i, value) in expected.enumerated() {
            let index = UInt8(i + 1)
            for bytes: [UInt8] in [[index], [index, 99], [0, index]] {
                try equal(BTLEServerLogParser.decodeUsage(reportID: 1, bytes: bytes), value)
            }
        }
        for bytes: [UInt8] in [[0], [0, 0]] {
            try equal(BTLEServerLogParser.decodeUsage(reportID: 1, bytes: bytes), 0)
        }
        for bytes: [UInt8] in [[], [18], [0, 255], [1, 2, 3]] {
            try equal(BTLEServerLogParser.decodeUsage(reportID: 1, bytes: bytes), nil)
        }
        try equal(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0xAB, 0xCD]), 0xCDAB)
        try equal(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0, 0, 1]), 0)
        try equal(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0]), nil)
        try equal(BTLEServerLogParser.decodeUsage(reportID: 3, bytes: [1, 2]), nil)
        try equal(RemoteButtonCatalog.normalizeUsageCode(0x89), "0x0189")
        try equal(RemoteButtonCatalog.normalizeUsageCode(0x30), "0x019E")
        try equal(RemoteButtonCatalog.normalizeUsageCode(0xEA), "0x00EA")
    }

    private static func attribution() throws {
        let now = Date(timeIntervalSince1970: 1000)
        var state = ReportAttributionState(targetDeviceUUID: "aB")
        try expect(state.shouldAccept(usage: 1, at: now))
        state.recordDispatch(uuid: "cD", at: now)
        try equal(state.lastDispatchUUID, "CD")
        try expect(!state.shouldAccept(usage: 1, at: now.addingTimeInterval(0.25)))
        try expect(!state.shouldAccept(usage: 0, at: now))
        try expect(!state.shouldAccept(usage: 1, at: now.addingTimeInterval(-0.25)))
        try expect(state.shouldAccept(usage: 1, at: now.addingTimeInterval(0.251)))
        try expect(state.shouldAccept(usage: 1, at: now.addingTimeInterval(-0.251)))
        state.activeUsage = 1
        try expect(state.shouldAccept(usage: 0, at: now))
        state.recordDispatch(uuid: "ab", at: now)
        try expect(state.shouldAccept(usage: 2, at: now.addingTimeInterval(0.25)))
        state.targetDeviceUUID = ""
        try expect(state.shouldAccept(usage: 2, at: now))
    }

    private static func capabilities() throws {
        let v10 = ATVVCapabilities(version: .v10, codecs: 3, interactionModel: 2, frameSize: 258)
        let v04 = ATVVCapabilities(version: .v04, codecs: 1, interactionModel: 0, frameSize: 20)
        try equal(ATVVControlPacket.parse([11, 1, 0, 3, 2, 1, 2], version: nil), .capabilities(v10))
        try equal(ATVVControlPacket.parse([11, 0, 4, 9, 1, 0, 20, 5, 6], version: .v10), .capabilities(v04))
        try equal(v10.summary, "v1.0 · 16 kHz ADPCM · 帧长 258")
        try equal(v04.summary, "v0.4 · 8 kHz ADPCM · 帧长 20")
        try equal(v04.preferredCodec.sampleRate, 8000)
        try equal(v10.preferredCodec.sampleRate, 16000)
        for bytes: [UInt8] in [[11], [11, 1, 0, 3, 2, 1], [11, 0, 4, 9, 1, 0, 20, 5], [11, 0, 9]] {
            try equal(ATVVControlPacket.parse(bytes, version: nil), .unknown(bytes))
        }
    }

    private static func control() throws {
        let sync: [UInt8] = [10, 2, 0x12, 0x34, 0xFF, 0xFE, 80]
        try equal(ATVVControlPacket.parse(sync, version: nil),
                  .audioSync(codec: .adpcm16k, sequence: 0x1234, predictor: -2, stepIndex: 80))
        try equal(ATVVControlPacket.parse(sync, version: .v04), .unknown(sync))
        let invalidSync: [UInt8] = [10, 3, 0, 0, 0, 0, 0]
        try equal(ATVVControlPacket.parse(invalidSync, version: .v10), .unknown(invalidSync))
        try equal(ATVVControlPacket.parse([4, 2, 1, 7], version: .v10), .audioStart(reason: 2, codec: .adpcm8k, streamID: 7))
        try equal(ATVVControlPacket.parse([4, 3, 2], version: .v04), .audioStart(reason: 3, codec: .adpcm16k, streamID: 0))
        for bytes: [UInt8] in [[4], [4, 8], [4, 9, 3, 7]] {
            try equal(ATVVControlPacket.parse(bytes, version: nil), .audioStart(reason: 0, codec: .adpcm16k, streamID: 0))
        }
        try equal(ATVVControlPacket.parse([0], version: nil), .audioStop(reason: 0))
        try equal(ATVVControlPacket.parse([0, 7], version: nil), .audioStop(reason: 7))
        try equal(ATVVControlPacket.parse([8], version: nil), .startSearch)
        try equal(ATVVControlPacket.parse([12, 1, 2], version: nil), .micOpenError(258))
        for bytes: [UInt8] in [[], [255], [12, 1], [10, 1]] {
            try equal(ATVVControlPacket.parse(bytes, version: nil), .unknown(bytes))
        }
    }

    private static func adpcmContinuity() throws {
        var decoder = ATVVADPCMDecoder()
        let first = decoder.decode(bytes: [0x71], version: .v10, expectedFrameSize: 1, gain: 1)
        try equal(first.samples, [11, 17].map { Float($0) / 32768 })
        let second = decoder.decode(bytes: [0x81], version: .v10, expectedFrameSize: 1, gain: 1)
        var whole = ATVVADPCMDecoder()
        try equal(first.samples + second.samples,
                  whole.decode(bytes: [0x71, 0x81], version: .v10, expectedFrameSize: 2, gain: 1).samples)
        decoder.reset()
        decoder.highNibbleFirst = false
        try equal(decoder.decode(bytes: [0x71], version: .v04, expectedFrameSize: 8, gain: 1).samples,
                  [1, 12].map { Float($0) / 32768 })
    }

    private static func adpcmHeader() throws {
        var decoder = ATVVADPCMDecoder()
        let frame = decoder.decode(bytes: [1, 2, 3, 0xC0, 0, 0, 0x77],
                                   version: .v04, expectedFrameSize: 7, gain: 1)
        let raw = [-16384, -16373, -16343].map { Float($0) / 32768 }
        try equal(frame.samples, raw)
        try near(frame.dcOffset, abs(raw.reduce(0, +) / 3))
        try near(frame.rms, sqrt(raw.reduce(0) { $0 + $1 * $1 } / 3))
        let headerOnly = decoder.decode(bytes: [0, 0, 0, 0x40, 0, 0],
                                        version: .v04, expectedFrameSize: 6, gain: 3)
        try equal(headerOnly.samples, [1])
        try equal(headerOnly.rms, 1)
        try equal(headerOnly.dcOffset, 0.5)
    }

    private static func adpcmClamps() throws {
        var decoder = ATVVADPCMDecoder()
        decoder.reset(predictor: 32760, stepIndex: 255)
        try equal(decoder.stepIndex, 88)
        try equal(decoder.decode(bytes: [0x77], version: .v10, expectedFrameSize: 0, gain: 2).samples, [1, 1])
        try equal(decoder.predictor, 32767)
        try equal(decoder.stepIndex, 88)
        decoder.reset(predictor: -32760, stepIndex: 88)
        try equal(decoder.decode(bytes: [0xFF], version: .v10, expectedFrameSize: 0, gain: 1).samples, [-1, -1])
        try equal(decoder.predictor, -32768)
        decoder.reset()
        let empty = decoder.decode(bytes: [], version: .v04, expectedFrameSize: 0, gain: 1)
        try equal(empty.samples, [])
        try equal(empty.rms, 0)
        try equal(empty.dcOffset, 0)
        _ = decoder.decode(bytes: [0], version: .v10, expectedFrameSize: 0, gain: 1)
        try equal(decoder.stepIndex, 0)
    }

    private static func read(_ ring: AudioRingBuffer, _ frames: Int) -> [Float] {
        var output = [Float](repeating: -1, count: max(frames, 1))
        output.withUnsafeMutableBufferPointer {
            if let base = $0.baseAddress { ring.read(into: base, right: nil, frames: frames) }
        }
        return output
    }

    private static func ringMirror() throws {
        let ring = AudioRingBuffer(capacity: 2)
        ring.write([1, 2, 3])
        try equal(read(ring, 0), [-1])
        try equal(read(ring, -1), [-1])
        var left = [Float](repeating: -1, count: 5)
        var right = left
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                if let base = l.baseAddress { ring.read(into: base, right: r.baseAddress, frames: l.count) }
            }
        }
        try equal(left, [1, 2, 3, 0, 0])
        try equal(right, left)
    }

    private static func ringWrap() throws {
        let ring = AudioRingBuffer(capacity: 1000)
        ring.write((1...1000).map { Float($0) })
        try equal(read(ring, 900), (1...900).map { Float($0) })
        ring.write((1001...1200).map { Float($0) })
        try equal(read(ring, 300), (901...1200).map { Float($0) })
        ring.write((1...900).map { Float($0) })
        ring.write((901...1100).map { Float($0) })
        try equal(read(ring, 1024), (77...1100).map { Float($0) })
    }

    private static func ringLarge() throws {
        let ring = AudioRingBuffer(capacity: 1100)
        ring.write([9999])
        ring.write((1...1500).map { Float($0) })
        try equal(read(ring, 1102), (401...1500).map { Float($0) } + [0, 0])
        ring.write([9])
        ring.clear()
        ring.write([])
        try equal(read(ring, 2), [0, 0])
    }

    private static func ringStream() throws {
        let capacity = 1027
        let ring = AudioRingBuffer(capacity: capacity)
        var queued: [Float] = []
        for i in 1...145 {
            let samples = (0..<(i * 79 % 1700)).map { Float(i * 2000 + $0) }
            ring.write(samples)
            queued = Array((queued + samples).suffix(capacity))
            let frames = i * 113 % 1450
            let expected = Array(queued.prefix(frames)) + Array(repeating: 0, count: max(0, frames - queued.count))
            queued = Array(queued.dropFirst(frames))
            if frames > 0 { try equal(read(ring, frames), expected) }
        }
    }

    private static func enums() throws {
        let kinds = ["none", "keyCombo", "modifierTap", "modifierHold", "modifierChord", "doubleModifier",
                     "media", "system", "toggleMouseMode", "text", "shell", "openApp"]
        try equal(ActionKind.allCases.map(\.rawValue), kinds)
        try equal(ActionKind.allCases.map(\.id), kinds)
        try equal(ActionKind.allCases.map(\.displayName), [
            "无动作", "按键 / 快捷键", "单击修饰键", "按住修饰键", "修饰键组合 (如 fn+左⇧)", "双击修饰键",
            "系统媒体键", "系统快捷动作", "切换飞鼠模式", "输入文本", "运行 Shell 命令", "打开应用"
        ])
        try equal(ModifierName.allCases.map(\.id), ["command", "option", "control", "shift", "fn", "rightOption", "rightCommand"])
        try equal(ModifierName.allCases.map(\.symbol), ["⌘", "⌥", "⌃", "⇧", "fn", "右⌥", "右⌘"])
        try equal(ModifierName.allCases.map(\.label),
                  ["⌘ Command", "⌥ Option", "⌃ Control", "⇧ Shift", "fn 地球键", "右 ⌥ Option", "右 ⌘ Command"])
        try equal(ModifierName.allCases.map(\.keyCode), [55, 58, 59, 56, 63, 61, 54])
        try equal(MediaAction.allCases.map(\.id), ["volume_up", "volume_down", "mute", "play_pause", "next", "previous"])
        try equal(MediaAction.allCases.map(\.label), ["音量加", "音量减", "静音", "播放 / 暂停", "下一曲", "上一曲"])
        try equal(MediaAction.allCases.map(\.nxKeyType), [0, 1, 7, 16, 17, 18])
        try equal(SystemAction.allCases.map(\.id), ["spotlight", "missionControl", "showDesktop", "appSwitch", "lockScreen", "screenshotArea", "sleepDisplay"])
        try equal(SystemAction.allCases.map(\.label), [
            "聚焦搜索 (⌘Space)", "调度中心 · F3 (⌃↑)", "显示桌面 (F11)", "切换上一应用 (⌘Tab)",
            "锁定屏幕 (⌃⌘Q)", "区域截图 (⇧⌘4)", "关闭显示器"
        ])
        try equal([SignalChannel.iohid, .btleLog, .atvv, .system].map(\.rawValue), ["IOHID", "BTLEServer", "ATVV", "System"])
        try equal([ATVVConnectionState.idle, .unauthorized, .bluetoothOff, .searching, .ready].map(\.rawValue),
                  ["未启动", "未授权蓝牙", "蓝牙已关闭", "等待连接…", "已就绪 (ATVV)"])
    }

    private static func summaries() throws {
        let pairs: [(MappedAction, String)] = [
            (.none, "无动作"), (.init(kind: .keyCombo, keyCode: 0, modifiers: ["fn", "bad", "rightOption"]), "fn右⌥A"),
            (.init(kind: .keyCombo), "?"), (.init(kind: .modifierTap, modifier: "fn"), "单击 fn 地球键"),
            (.init(kind: .modifierTap, modifier: "bad"), "单击 fn"), (.init(kind: .modifierHold), "按住 fn"),
            (.init(kind: .modifierHold, modifier: "rightCommand"), "按住 右 ⌘ Command"),
            (.init(kind: .modifierChord, modifiers: ["fn", "bad", "shift"]), "fn + ⇧"),
            (.init(kind: .modifierChord, modifiers: ["bad"]), "修饰键组合"),
            (.init(kind: .doubleModifier), "双击 ⌥ Option"), (.init(kind: .doubleModifier, modifier: "fn"), "双击 fn 地球键"),
            (.init(kind: .media, mediaKey: "next"), "下一曲"), (.init(kind: .media), "媒体键"),
            (.init(kind: .system, systemAction: "sleepDisplay"), "关闭显示器"), (.init(kind: .system), "系统动作"),
            (.init(kind: .toggleMouseMode), "切换飞鼠模式"), (.init(kind: .text, payload: " \n"), "输入文本（空）"),
            (.init(kind: .text, payload: " \(String(repeating: "😀", count: 17)) "), "文本: \(String(repeating: "😀", count: 16))…"),
            (.init(kind: .shell), "Shell（空）"), (.init(kind: .shell, payload: "123456789012345678"), "命令: 123456789012345678"),
            (.init(kind: .shell, payload: " 1234567890123456789 "), "命令: 123456789012345678…"),
            (.init(kind: .openApp), "打开应用（未选）"), (.init(kind: .openApp, payload: " /Applications/Name.app "), "打开: Name"),
            (.init(kind: .openApp, payload: "/Applications/This.app.txt"), "打开: This.app.txt")
        ]
        for (action, summary) in pairs { try equal(action.summary, summary) }
        let optional: ActionKind? = MappedAction.none.kind
        try expect(optional == ActionKind.none)
        try expect((nil as ActionKind?) != ActionKind.none)
        try equal(RemoteDeviceInfo().versionHex, "—")
        try expect(!RemoteDeviceInfo().isKnownShortPacketBatch)
        try equal(RemoteDeviceInfo(versionNumber: 0x011B).versionHex, "0x011B")
        try expect(RemoteDeviceInfo(versionNumber: 0x011B).isKnownShortPacketBatch)
        try expect(RemoteDeviceInfo(manufacturer: "ZHUHAI_JIELI").isKnownShortPacketBatch)
        try expect(RemoteDeviceInfo(firmware: " 26.0\n").isKnownShortPacketBatch)
        try expect(RemoteDeviceInfo(firmware: "26.7").isKnownShortPacketBatch)
    }

    private static func key(_ code: UInt16, _ modifiers: [String] = [], repeating: Bool = false) -> MappedAction {
        MappedAction(kind: .keyCombo, keyCode: code, modifiers: modifiers, repeatable: repeating)
    }

    private static func media(_ name: String, repeating: Bool = false) -> MappedAction {
        MappedAction(kind: .media, mediaKey: name, repeatable: repeating)
    }

    private static func system(_ name: String) -> MappedAction {
        MappedAction(kind: .system, systemAction: name)
    }

    private static func modifier(_ kind: ActionKind, _ name: String) -> MappedAction {
        MappedAction(kind: kind, modifier: name)
    }

    private static func bindings() throws {
        let expected: [(String, String, String, MappedAction)] = [
            ("voice", "语音键 (Assistant)", "mic.fill", modifier(.modifierTap, "fn")),
            ("0x0042", "上方向键", "chevron.up.circle", key(126, repeating: true)),
            ("0x0043", "下方向键", "chevron.down.circle", key(125, repeating: true)),
            ("0x0044", "左方向键", "chevron.left.circle", key(123, repeating: true)),
            ("0x0045", "右方向键", "chevron.right.circle", key(124, repeating: true)),
            ("0x0041", "确认键 (OK)", "circle.inset.filled", key(36)),
            ("0x0224", "返回键 (Back)", "arrow.uturn.backward.circle", key(53)),
            ("0x0223", "主页键 (Home)", "house.circle", key(49)),
            ("0x00E9", "音量加", "speaker.plus", media("volume_up", repeating: true)),
            ("0x00EA", "音量减", "speaker.minus", media("volume_down", repeating: true)),
            ("0x00E2", "静音键", "speaker.slash", media("mute")),
            ("0x0077", "YouTube 键", "play.rectangle", media("previous")),
            ("0x0078", "Netflix 键", "film", media("next")),
            ("0x0189", "信号源键 (Input)", "rectangle.on.rectangle", .init(kind: .toggleMouseMode)),
            ("0x019E", "电源键", "power.circle", media("play_pause"))
        ]
        let rows = RemoteButtonCatalog.defaultBindings()
        try equal(rows.count, expected.count)
        try equal(RemoteButtonCatalog.chromecastVID, 0x18D1)
        try equal(RemoteButtonCatalog.chromecastPID, 0x9450)
        for (row, reference) in zip(rows, expected) {
            try equal(row.id, reference.0)
            try equal(row.label, reference.1)
            try equal(row.symbol, reference.2)
            try equal(row.press, reference.3)
            try equal(row.longPress, row.code == "0x019E" ? system("lockScreen") : nil)
        }
    }

    private static func presets() throws {
        let expected: [(String, String, MappedAction)] = [
            ("none", "无动作（禁用）", .none),
            ("fn-tap", "单击 fn（MagicSpeak 听写）", modifier(.modifierTap, "fn")),
            ("fn-hold", "按住 fn（按住说话）", modifier(.modifierHold, "fn")),
            ("fn-lshift", "fn + 左⇧（MagicSpeak 翻译）", .init(kind: .modifierChord, modifiers: ["fn", "shift"])),
            ("opt-a", "⌥A（MagicSpeak 指哪说哪）", key(0, ["option"])),
            ("ropt-tap", "单击 右 ⌥ Option", modifier(.modifierTap, "rightOption")),
            ("ropt-hold", "按住 右 ⌥ Option", modifier(.modifierHold, "rightOption")),
            ("dbl-opt", "双击 ⌥ Option", modifier(.doubleModifier, "option")),
            ("dbl-cmd", "双击 ⌘ Command", modifier(.doubleModifier, "command")),
            ("dbl-fn", "双击 fn", modifier(.doubleModifier, "fn")),
            ("up", "上方向键 ↑", key(126, repeating: true)), ("down", "下方向键 ↓", key(125, repeating: true)),
            ("left", "左方向键 ←", key(123, repeating: true)), ("right", "右方向键 →", key(124, repeating: true)),
            ("return", "回车 Return ↩", key(36)), ("cmd-return", "发送 ⌘Return", key(36, ["command"])),
            ("esc", "退出 Escape ⎋", key(53)), ("space", "空格 Space", key(49)),
            ("copy", "复制 ⌘C", key(8, ["command"])), ("paste", "粘贴 ⌘V", key(9, ["command"])),
            ("undo", "撤销 ⌘Z", key(6, ["command"])),
            ("vol-up", "音量加", media("volume_up", repeating: true)),
            ("vol-down", "音量减", media("volume_down", repeating: true)),
            ("mute", "静音", media("mute")), ("play", "播放 / 暂停", media("play_pause")),
            ("prev", "上一曲", media("previous")), ("next", "下一曲", media("next")),
            ("mouse-mode", "切换方向键飞鼠模式", .init(kind: .toggleMouseMode)),
            ("app-switch", "切换上一应用 (⌘Tab)", system("appSwitch")),
            ("spotlight", "聚焦搜索 (⌘Space)", system("spotlight")),
            ("mission", "调度中心 · F3 (⌃↑)", system("missionControl")),
            ("desktop", "显示桌面 (F11)", system("showDesktop")),
            ("shot", "区域截图 (⇧⌘4)", system("screenshotArea")),
            ("lock", "锁定屏幕 (⌃⌘Q)", system("lockScreen")), ("sleep-display", "关闭显示器", system("sleepDisplay"))
        ]
        try equal(RemoteButtonCatalog.presets.count, expected.count)
        for (preset, reference) in zip(RemoteButtonCatalog.presets, expected) {
            try equal(preset.id, reference.0)
            try equal(preset.title, reference.1)
            try equal(preset.action, reference.2)
        }
    }

    private static func profiles() throws {
        let mouse = MappedAction(kind: .toggleMouseMode)
        let expected: [(String, String, String, [String: (MappedAction, MappedAction?)])] = [
            ("default", "默认 · 日常通用", "语音=单击 fn · 方向/回车/Esc/空格 · 音量媒体 · 信号源切飞鼠", [:]),
            ("magicspeak-toggle", "MagicSpeak 听写办公（单击切换）",
             "语音=单击 fn · OK=回车(长按⌘↩发送) · 返回=Esc取消 · YT=撤销 · NF=粘贴", [
                "voice": (modifier(.modifierTap, "fn"), nil), "0x0041": (key(36), key(36, ["command"])),
                "0x0224": (key(53), nil), "0x0223": (key(8, ["command"]), nil),
                "0x0077": (key(6, ["command"]), nil), "0x0078": (key(9, ["command"]), nil),
                "0x0189": (system("appSwitch"), mouse)
             ]),
            ("magicspeak-ptt", "MagicSpeak 按住说话 (PTT)",
             "语音=按住 fn 松手停 · OK=⌘↩发送 · 返回=Esc取消 · YT=撤销 · NF=粘贴", [
                "voice": (modifier(.modifierHold, "fn"), nil), "0x0041": (key(36, ["command"]), key(36)),
                "0x0224": (key(53), nil), "0x0223": (key(8, ["command"]), nil),
                "0x0077": (key(6, ["command"]), nil), "0x0078": (key(9, ["command"]), nil)
             ]),
            ("media-present", "影音 / 演示遥控", "OK=空格播放暂停 · 左右=切页/快进 · 主页=调度中心 · 电源=熄屏", [
                "voice": (system("spotlight"), nil), "0x0041": (key(49), nil), "0x0224": (key(53), nil),
                "0x0223": (system("missionControl"), nil), "0x0077": (media("previous"), nil),
                "0x0078": (media("next"), nil), "0x0189": (mouse, nil),
                "0x019E": (media("play_pause"), system("sleepDisplay"))
            ]),
            ("clear-all", "全部清空（均设为无动作）", "保留全部 15 颗按键行，清空单击与长按动作", [:])
        ]
        let defaults = RemoteButtonCatalog.defaultBindings()
        try equal(RemoteButtonCatalog.batchProfiles.count, expected.count)
        for (profile, reference) in zip(RemoteButtonCatalog.batchProfiles, expected) {
            try equal(profile.id, reference.0)
            try equal(profile.title, reference.1)
            try equal(profile.subtitle, reference.2)
            let rows = profile.makeBindings()
            try equal(rows.count, defaults.count)
            for (row, original) in zip(rows, defaults) {
                var wanted = original
                if profile.id == "clear-all" {
                    wanted.press = .none
                    wanted.longPress = nil
                } else if let override = reference.3[row.code] {
                    wanted.press = override.0
                    wanted.longPress = override.1
                }
                try equal(row, wanted)
            }
        }
    }

    private static func keyNames() throws {
        let first: [String?] = [
            "A","S","D","F","H","G","Z","X","C","V",nil,"B","Q","W","E","R","Y","T","1","2","3","4","6","5",
            "=","9","7","-","8","0","]","O","U","[","I","P","↩","L","J","'","K",";","\\",",","/","N","M",".",
            "⇥","Space","`","⌫",nil,"⎋","右⌘","⌘","⇧","⇪","⌥","⌃","右⇧","右⌥","右⌃","fn"
        ]
        let other: [UInt16: String] = [
            115:"Home",116:"PgUp",117:"⌦",119:"End",121:"PgDn",123:"←",124:"→",125:"↓",126:"↑",
            122:"F1",120:"F2",99:"F3",118:"F4",96:"F5",97:"F6",98:"F7",100:"F8",101:"F9",109:"F10",
            103:"F11",111:"F12",105:"F13",107:"F14",113:"F15"
        ]
        for code: UInt16 in 0...130 {
            let expected = (Int(code) < first.count ? first[Int(code)] : other[code]) ?? "Key(\(code))"
            try equal(KeyCodeNames.name(for: code), expected)
        }
        try equal(KeyCodeNames.name(for: 65535), "Key(65535)")
    }

    private static func legacy() throws {
        let decoder = JSONDecoder()
        let json = #"{"bindings":[{"code":"x","label":"A","symbol":"b","press":{"kind":"keyCombo","keyCode":5}}]}"#
        let decoded = try decoder.decode(AppConfig.self, from: Data(json.utf8))
        try equal(decoded, AppConfig(version: 1, enabled: true, mouseModeEnabled: false, longPressMs: 550,
                                     micBridgeEnabled: true, micAutoHandsFree: true, micHighNibbleFirst: true,
                                     micGain: 1.8, autoSwitchDefaultInput: true, fallbackInputDeviceName: "",
                                     bindings: [.init(code: "x", label: "A", symbol: "b",
                                                      press: .init(kind: .keyCombo, keyCode: 5, repeatable: false),
                                                      longPress: nil)]))
        try expect((try? decoder.decode(AppConfig.self, from: Data("{}".utf8))) == nil)
        let data = try JSONEncoder().encode(decoded)
        try expect(String(decoding: data, as: UTF8.self).contains("\"repeatable\":false"))
    }

    private static func configStore() throws {
        let dir = URL(fileURLWithPath: ".tmp").appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/mappings.json")
        let store = ConfigStore(fileURL: url)
        try equal(store.load(), .defaultConfig())
        var config = AppConfig.defaultConfig()
        config.version = 2
        config.enabled = false
        config.micGain = 0.8
        config.micBridgeEnabled = false
        config.micAutoHandsFree = false
        config.micHighNibbleFirst = false
        config.autoSwitchDefaultInput = false
        config.fallbackInputDeviceName = "External"
        config.bindings[0].press = .init(kind: .openApp, payload: "/Applications/Test.app")
        store.save(config)
        let before = try Data(contentsOf: url)
        try equal(store.load(), config)
        let after = try Data(contentsOf: url)
        try equal(after, before)
        try expect(String(decoding: after, as: UTF8.self).contains("/Applications/Test.app"))
        for bad in ["invalid", #"{"bindings":[]}"#] {
            try Data(bad.utf8).write(to: url)
            try equal(store.load(), .defaultConfig())
            let data = try Data(contentsOf: url)
            try equal(try JSONDecoder().decode(AppConfig.self, from: data) == .defaultConfig(), true)
        }
    }

    private static func battery() throws {
        let scanner = RemoteButtonCatalog.parsePmsetBatteryPercent
        try equal(scanner("Other 44%\r\ncHrOmEcAsT\t1234%; 101%; 56% 23%", ""), 56)
        try equal(scanner("Other 44%\nremote abc\t100%", "REMOTE ABC"), 100)
        try equal(scanner("Chromecast ١٢% ４% 1000%\nOther 20%", ""), nil)
        try equal(scanner("Chromecast 0%", ""), 0)
        try equal(scanner("Chromecast 001%", ""), 1)
        try equal(scanner("Unrelated 99%", ""), nil)
        try equal(scanner("Chromecast 42 %", ""), nil)
    }

    private static func routing() throws {
        let virtual = AudioInputDeviceOption(id: 1, uid: "virtual", name: "Virtual", isVirtual: true, isBlackHole: false)
        let physical = AudioInputDeviceOption(id: 2, uid: "physical", name: "Default", isVirtual: false, isBlackHole: false)
        let display = AudioInputDeviceOption(id: 3, uid: "display", name: "Studio Display Mic", isVirtual: false, isBlackHole: false)
        let wireless = AudioInputDeviceOption(id: 4, uid: "wireless", name: "Wireless Mic Rx Pro", isVirtual: false, isBlackHole: false)
        let loopback = AudioInputDeviceOption(id: 5, uid: "bridge", name: "Skylance Audio", isVirtual: true, isBlackHole: true)
        let devices = [loopback, virtual, physical, display, wireless]
        let fallback = SystemAudioRouter.resolveFallbackDevice
        try equal(fallback(devices, " default ", "virtual"), physical)
        try equal(fallback(devices, "display", "virtual"), display)
        try equal(fallback(devices, "", "virtual"), virtual)
        try equal(fallback(devices, "bridge", nil), wireless)
        try equal(fallback(devices, "", "bridge"), wireless)
        try equal(fallback(devices, "", nil), wireless)
        try equal(fallback(Array(devices.dropLast()), "", nil), display)
        try equal(fallback([virtual, physical], "", nil), physical)
        try equal(fallback([virtual, loopback], "", nil), virtual)
        try equal(fallback([loopback], "", nil), nil)
        try expect(loopback.isLoopbackBridge && !virtual.isLoopbackBridge)
        try expect(SystemAudioRouter.isLoopbackDeviceName("blackhole audio"))
        try expect(SystemAudioRouter.isLoopbackDeviceName("SKYLANCE cable"))
        try expect(!SystemAudioRouter.isLoopbackDeviceName("Physical mic"))
        try expect(!SystemAudioRouter.isLoopbackDeviceName("Physical mic", hints: [""]))
    }

    private static func idle() throws {
        let now = Date(timeIntervalSince1970: 0)
        var state = MicInputIdleTracker()
        try equal(state.update(hasActiveInputClient: true, at: now), nil)
        try expect(!state.sawActiveClient)
        state.begin(at: now, enabled: true)
        try equal(state.update(hasActiveInputClient: nil, at: now.addingTimeInterval(20)), nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(11.9)), nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(12)), .neverOpened)
        try equal(state.update(hasActiveInputClient: true, at: now.addingTimeInterval(13)), nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(14)), nil)
        try equal(state.update(hasActiveInputClient: true, at: now.addingTimeInterval(14.5)), nil)
        try equal(state.idleSince, nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(15)), nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(15.9)), nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(16)), .clientStopped)
        state.reset()
        try expect(!state.enabled && !state.sawActiveClient && state.startedAt == nil && state.idleSince == nil)
        try equal(state.update(hasActiveInputClient: false, at: now.addingTimeInterval(40)), nil)
    }

    private static func unicode() throws {
        let message = String(repeating: "a", count: 19) + "😀" + String(repeating: "🎙中", count: 30)
        let chunks = ActionDispatcher.chunkUTF16(message)
        try equal(chunks.first?.count, 19)
        try equal(chunks.flatMap { $0 }, Array(message.utf16))
        for chunk in chunks {
            try expect(chunk.count <= 20)
            try equal(Array(String(decoding: chunk, as: UTF16.self).utf16), chunk)
        }
        try equal(ActionDispatcher.chunkUTF16("", maxUnits: 1), [])
        try equal(ActionDispatcher.chunkUTF16("abcdef", maxUnits: 2).map(\.count), [2, 2, 2])
        try equal(ActionDispatcher.chunkUTF16("😀", maxUnits: 1).map(\.count), [2])
        try equal(ActionDispatcher.chunkUTF16("abc", maxUnits: 0).map(\.count), [1, 1, 1])
    }

    private static func actionMath() throws {
        let vector = ActionDispatcher.mouseVector(horizontal: 1, vertical: -1, speed: 22)
        try near(Float(hypot(vector.dx, vector.dy)), 22)
        try near(Float(vector.dx), Float(22 / sqrt(2.0)))
        try near(Float(vector.dy), Float(-22 / sqrt(2.0)))
        try equal(ActionDispatcher.mouseVector(horizontal: 0, vertical: 1, speed: 22).dy, 22)
        try equal(ActionDispatcher.mouseVector(horizontal: 0, vertical: 0, speed: 22).dx, 0)
        try equal(ActionDispatcher.modifierFlags([.control, .shift, .command, .rightCommand, .option, .rightOption, .fn]).rawValue,
                  0x009E017B)
        try equal(ActionDispatcher.modifierFlags([.rightOption]).rawValue, 0x00080140)
        try equal(ActionDispatcher.modifierFlags([]).rawValue, 0x100)
    }

    private static func schedulerOnce() throws {
        let queue = DispatchQueue(label: "tests.once")
        let marker = DispatchSpecificKey<Int>()
        queue.setSpecific(key: marker, value: 1)
        let scheduler = KeyHoldScheduler(queue: queue)
        let long = DispatchSemaphore(value: 0)
        let timeout = DispatchSemaphore(value: 0)
        let stale = DispatchSemaphore(value: 0)
        scheduler.scheduleLongPress(after: 0.03) { stale.signal() }
        scheduler.scheduleLongPress(after: 0.02) {
            if DispatchQueue.getSpecific(key: marker) == 1 { long.signal() }
        }
        scheduler.scheduleSafetyTimeout(after: 0.04) { timeout.signal() }
        try equal(long.wait(timeout: .now() + 2), .success)
        try equal(timeout.wait(timeout: .now() + 2), .success)
        try equal(stale.wait(timeout: .now() + 0.05), .timedOut)
    }

    private static func schedulerCancel() throws {
        let queue = DispatchQueue(label: "tests.cancel")
        let scheduler = KeyHoldScheduler(queue: queue)
        let entered = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        let stale = DispatchSemaphore(value: 0)
        queue.async {
            entered.signal()
            unblock.wait()
        }
        try equal(entered.wait(timeout: .now() + 2), .success)
        scheduler.scheduleLongPress(after: 0) { stale.signal() }
        scheduler.scheduleSafetyTimeout(after: 0) { stale.signal() }
        scheduler.scheduleRepeat(initialDelay: 0, interval: 0.01) { stale.signal() }
        scheduler.cancelAll()
        unblock.signal()
        try equal(stale.wait(timeout: .now() + 0.09), .timedOut)
    }

    private static func schedulerRepeat() throws {
        let queue = DispatchQueue(label: "tests.repeat")
        let scheduler = KeyHoldScheduler(queue: queue)
        let began = DispatchTime.now().uptimeNanoseconds
        let fired = DispatchSemaphore(value: 0)
        let stale = DispatchSemaphore(value: 0)
        var times: [UInt64] = []
        scheduler.scheduleRepeat(initialDelay: 0.08, interval: 0.035) { stale.signal() }
        scheduler.scheduleRepeat(initialDelay: 0.08, interval: 0.035) {
            times.append(DispatchTime.now().uptimeNanoseconds)
            if times.count == 3 {
                scheduler.cancelAll()
                fired.signal()
            }
        }
        try equal(fired.wait(timeout: .now() + 2), .success)
        try equal(stale.wait(timeout: .now() + 0.1), .timedOut)
        let observed = queue.sync { times }
        try equal(observed.count, 3)
        try expect(observed[0] - began >= 65_000_000)
        try expect(observed[2] - observed[0] >= 50_000_000)
    }

    private static func schedulerLifetime() throws {
        let stale = DispatchSemaphore(value: 0)
        var scheduler: KeyHoldScheduler? = KeyHoldScheduler(queue: DispatchQueue(label: "tests.lifetime"))
        let weakScheduler = { [weak scheduler] in scheduler }
        scheduler?.scheduleLongPress(after: 0.04) { stale.signal() }
        scheduler?.scheduleRepeat(initialDelay: 0.04, interval: 0.01) { stale.signal() }
        scheduler = nil
        try expect(weakScheduler() == nil)
        try equal(stale.wait(timeout: .now() + 0.09), .timedOut)
    }
}
