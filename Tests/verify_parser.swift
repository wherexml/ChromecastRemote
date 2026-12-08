import Foundation

@main
struct VerifyParser {
    static func assertEq<T: Equatable>(_ a: T, _ b: T, _ msg: String) {
        if a != b {
            fputs("FAIL: \(msg)\n  got:  \(a)\n  want: \(b)\n", stderr)
            exit(1)
        }
    }

    static func assertTrue(_ cond: Bool, _ msg: String) {
        if !cond {
            fputs("FAIL: \(msg)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        // 1. BTLEServer ID #2 2-byte LE short packets (0x011B zhuhai_jieli)
        let lineUp = #"2026-12-08 00:15:10.123 Df BTLEServer[634:1a] [com.apple.bluetooth:BTLEServer] Updated input report for ID #2: {length = 2, bytes = 0x4200}"#
        assertEq(BTLEServerLogParser.parse(line: lineUp), .report(reportID: 2, bytes: [0x42, 0x00]), "parse ID #2 up")
        assertEq(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0x42, 0x00]), 0x0042, "decode up usage")

        let lineBack = #"Updated input report for ID #2: {length = 2, bytes = 0x2402}"#
        assertEq(BTLEServerLogParser.parse(line: lineBack), .report(reportID: 2, bytes: [0x24, 0x02]), "parse ID #2 back")
        assertEq(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0x24, 0x02]), 0x0224, "decode back usage")

        let lineInput = #"Updated input report for ID #2: {length = 3, bytes = 0x890100}"#
        assertEq(BTLEServerLogParser.parse(line: lineInput), .report(reportID: 2, bytes: [0x89, 0x01, 0x00]), "parse ID #2 3B input")
        assertEq(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0x89, 0x01, 0x00]), 0x0189, "decode input usage")

        let lineRel = #"Updated input report for ID #2: {length = 2, bytes = 0x0000}"#
        assertEq(BTLEServerLogParser.parse(line: lineRel), .report(reportID: 2, bytes: [0x00, 0x00]), "parse ID #2 release")
        assertEq(BTLEServerLogParser.decodeUsage(reportID: 2, bytes: [0x00, 0x00]), 0x0000, "decode release")

        // 2. Angle-bracket fallback format
        let lineBracket = #"Updated input report for ID #2: <4100>"#
        assertEq(BTLEServerLogParser.parse(line: lineBracket), .report(reportID: 2, bytes: [0x41, 0x00]), "parse angle-bracket")

        // 3. BTLEServer ID #1 1-byte short packets (Google 26.7 / 26.0)
        let line267 = #"Updated input report for ID #1: {length = 1, bytes = 0x03}"#
        assertEq(BTLEServerLogParser.parse(line: line267), .report(reportID: 1, bytes: [0x03]), "parse ID #1 1B")
        assertEq(BTLEServerLogParser.decodeUsage(reportID: 1, bytes: [0x03]), 0x0042, "decode ID #1 index 3 -> Up")
        assertEq(BTLEServerLogParser.decodeUsage(reportID: 1, bytes: [0x00]), 0x0000, "decode ID #1 release")
        assertEq(RemoteButtonCatalog.normalizeUsageCode(0x0089), "0x0189", "normalize Input alias")
        assertEq(RemoteButtonCatalog.normalizeUsageCode(0x0030), "0x019E", "normalize Power alias")

        // 4. Redacted <private> detection
        let linePriv = #"Updated input report for ID #2: <private>"#
        assertEq(BTLEServerLogParser.parse(line: linePriv), .redacted(reportID: 2), "parse redacted")

        // 5. bluetoothd GATT dispatch + release-without-dispatch attribution (prevents stuck keys)
        let lineDisp = #"Dispatching GATT indication for device "cfaf6f13-9829-496a-21b5-570b658c8206" to session "com.apple.BTLEServer""#
        assertEq(BTLEServerLogParser.parse(line: lineDisp), .dispatch(deviceUUID: "CFAF6F13-9829-496A-21B5-570B658C8206"), "parse dispatch")

        var attr = ReportAttributionState(targetDeviceUUID: "CFAF6F13-9829-496A-21B5-570B658C8206")
        let t0 = Date()
        attr.recordDispatch(uuid: "00000000-0000-0000-0000-000000000001", at: t0)
        assertTrue(!attr.shouldAccept(usage: 0x0042, at: t0.addingTimeInterval(0.05)), "reject press from other BLE device")
        attr.recordDispatch(uuid: "CFAF6F13-9829-496A-21B5-570B658C8206", at: t0.addingTimeInterval(0.1))
        assertTrue(attr.shouldAccept(usage: 0x0042, at: t0.addingTimeInterval(0.146)), "accept press from target within 250ms")
        attr.activeUsage = 0x0042
        attr.recordDispatch(uuid: "00000000-0000-0000-0000-000000000001", at: t0.addingTimeInterval(0.25))
        assertTrue(attr.shouldAccept(usage: 0x0000, at: t0.addingTimeInterval(0.26)), "always accept release while held")

        // 6. Config round-trip & Optional<ActionKind>.none check
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("cc-remote-bar-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        let store = ConfigStore(fileURL: tmpURL)
        var cfg = AppConfig.defaultConfig()
        assertEq(cfg.bindings.count, 15, "default 15 bindings")
        cfg.bindings[0].longPress = MappedAction(kind: .none)
        let hasLP = (cfg.bindings[0].longPress.map { $0.kind != ActionKind.none } ?? false)
        assertTrue(!hasLP, "MappedAction(.none) must not count as active long-press")
        cfg.mouseModeEnabled = true
        store.save(cfg)
        let loaded = store.load()
        assertEq(loaded, cfg, "config JSON round-trip")

        // 7. pmset battery parser & batch profiles
        let pmsetOut = """
        Now drawing from 'AC Power'
         -Magic Trackpad 3 (id=63766528)\t29%; discharging present: true
         -Chromecast Remote (id=42669241)\t88%; 
        """
        assertEq(RemoteButtonCatalog.parsePmsetBatteryPercent(pmsetOut, deviceName: "Chromecast Remote"), 88, "pmset battery parse")
        assertTrue(RemoteButtonCatalog.batchProfiles.count == 5, "5 batch profiles defined")
        for p in RemoteButtonCatalog.batchProfiles {
            assertEq(p.makeBindings().count, 15, "profile \(p.id) has 15 bindings")
        }

        // 8. Legacy mappings.json backwards compatibility (no micBridge fields)
        let legacyJSON = #"{"version":1,"enabled":true,"mouseModeEnabled":false,"longPressMs":550,"bindings":[{"code":"voice","label":"语音","symbol":"mic.fill","press":{"kind":"modifierTap","modifier":"fn","repeatable":false}}]}"#
        let legacyCfg = try! JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        assertTrue(legacyCfg.micBridgeEnabled && legacyCfg.micHighNibbleFirst && abs(legacyCfg.micGain - 1.8) < 0.001 && legacyCfg.autoSwitchDefaultInput && legacyCfg.fallbackInputDeviceName.isEmpty, "legacy config defaults micBridge + 1.8x + autoSwitch")

        // 9. ATVV CAPS v1.0 & v0.4 parsing + ADPCM decode & ring buffer
        let caps011B: [UInt8] = [0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0xF7, 0x01, 0x00]
        if case .capabilities(let caps) = ATVVControlPacket.parse(caps011B, version: nil) {
            assertEq(caps.version, .v10, "0x011B ATVV v1.0")
            assertEq(caps.preferredCodec, .adpcm16k, "0x011B 16kHz ADPCM")
            assertEq(caps.frameSize, 247, "0x011B frame 247")
        } else {
            assertTrue(false, "failed to parse 0x011B CAPS")
        }
        var dec = ATVVADPCMDecoder()
        let silenceBytes = [UInt8](repeating: 0x08, count: 128) // alternating small +/- steps
        let res = dec.decode(bytes: silenceBytes, version: .v10, expectedFrameSize: 247, gain: 2.0)
        assertEq(res.samples.count, 256, "128 ADPCM bytes -> 256 samples")
        assertTrue(res.dcOffset < 0.05, "low DC offset on balanced stream")

        let rb = AudioRingBuffer(capacity: 1024)
        rb.write([0.25, -0.5, 0.75])
        var left = [Float](repeating: 0, count: 4)
        var right = [Float](repeating: 0, count: 4)
        rb.read(into: &left, right: &right, frames: 4)
        assertEq(left, [0.25, -0.5, 0.75, 0.0], "ring buffer read + silence pad")
        assertEq(right, left, "stereo mirror")

        // 10. modifierChord (fn + shift for MagicSpeak translation) & showDesktop
        let chordAction = MappedAction(kind: .modifierChord, modifiers: ["fn", "shift"])
        assertEq(chordAction.summary, "fn + ⇧", "chord summary")
        let deskAction = MappedAction(kind: .system, systemAction: SystemAction.showDesktop.rawValue)
        assertEq(deskAction.summary, "显示桌面 (F11)", "show desktop summary")

        // 11. Fallback input device resolution priority
        let mockInputs = [
            AudioInputDeviceOption(id: 78, uid: "bh", name: "BlackHole 2ch", isVirtual: true, isBlackHole: true),
            AudioInputDeviceOption(id: 107, uid: "sd", name: "Studio Display Microphone", isVirtual: false, isBlackHole: false),
            AudioInputDeviceOption(id: 112, uid: "dji", name: "Wireless Mic Rx", isVirtual: false, isBlackHole: false),
        ]
        assertEq(SystemAudioRouter.resolveFallbackDevice(from: mockInputs, preferredName: "")?.name, "Wireless Mic Rx", "default prefers DJI Wireless Mic Rx")
        assertEq(SystemAudioRouter.resolveFallbackDevice(from: mockInputs, preferredName: "", priorUID: "sd")?.name, "Studio Display Microphone", "honors prior non-BlackHole mic when auto")
        assertEq(SystemAudioRouter.resolveFallbackDevice(from: mockInputs, preferredName: "Studio Display Microphone", priorUID: "dji")?.name, "Studio Display Microphone", "honors explicit preferred fallback")
        let noDJI = mockInputs.filter { $0.id != 112 }
        assertEq(SystemAudioRouter.resolveFallbackDevice(from: noDJI, preferredName: "")?.name, "Studio Display Microphone", "falls back to Studio Display when DJI unplugged")

        // 12. MicInputIdleTracker (cross-device stop when keyboard fn / capsule closes MagicSpeak)
        let idleT0 = Date(timeIntervalSince1970: 1_000)
        var manual = MicInputIdleTracker()
        manual.begin(at: idleT0, enabled: false)
        assertEq(manual.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(60)), nil, "manual mic never auto-stops")

        var auto = MicInputIdleTracker()
        auto.begin(at: idleT0, enabled: true)
        assertEq(auto.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(0.5)), nil, "waiting for recorder to open")
        assertEq(auto.update(hasActiveInputClient: true, at: idleT0.addingTimeInterval(1.0)), nil, "recorder opened")
        assertEq(auto.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(5.0)), nil, "recorder just stopped")
        assertEq(auto.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(5.6)), nil, "under 1.0s debounce")
        assertEq(auto.update(hasActiveInputClient: true, at: idleT0.addingTimeInterval(5.8)), nil, "brief blip resets idle")
        assertEq(auto.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(10.0)), nil, "stopped again")
        assertEq(auto.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(11.05)), .clientStopped, "auto-stops after 1.0s idle")

        var orphan = MicInputIdleTracker()
        orphan.begin(at: idleT0, enabled: true)
        assertEq(orphan.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(11.5)), nil, "under 12s never-opened cap")
        assertEq(orphan.update(hasActiveInputClient: false, at: idleT0.addingTimeInterval(12.1)), .neverOpened, "auto-stops when no app opens mic")

        // 13. BluetoothLogProfileDetector plist checks
        let validSub: NSDictionary = [
            "DEFAULT-OPTIONS": [
                "Enable-Private-Data": true,
                "Level": ["Enable": "Debug"],
            ]
        ]
        let noPrivateSub: NSDictionary = [
            "DEFAULT-OPTIONS": [
                "Enable-Private-Data": false,
                "Level": ["Enable": "Debug"],
            ]
        ]
        let infoLevelSub: NSDictionary = [
            "DEFAULT-OPTIONS": [
                "Enable-Private-Data": true,
                "Level": ["Enable": "Info"],
            ]
        ]
        let validManaged: NSDictionary = [
            "Subsystems": [
                "com.apple.bluetooth": [
                    "DEFAULT-OPTIONS": [
                        "Enable-Private-Data": 1,
                        "Level": ["Enable": "debug"],
                    ]
                ]
            ]
        ]
        assertEq(BluetoothLogProfileDetector.hasDebugPrivateData(subsystemPlist: nil, managedPlist: nil), false, "nil plists => not installed")
        assertEq(BluetoothLogProfileDetector.hasDebugPrivateData(subsystemPlist: validSub, managedPlist: nil), true, "valid subsystem plist")
        assertEq(BluetoothLogProfileDetector.hasDebugPrivateData(subsystemPlist: noPrivateSub, managedPlist: nil), false, "private data disabled")
        assertEq(BluetoothLogProfileDetector.hasDebugPrivateData(subsystemPlist: infoLevelSub, managedPlist: nil), false, "info level insufficient")
        assertEq(BluetoothLogProfileDetector.hasDebugPrivateData(subsystemPlist: nil, managedPlist: validManaged), true, "valid managed profile plist")

        print("ALL PARSER & CONFIG CHECKS PASSED")
    }
}
