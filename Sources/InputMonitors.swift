// Copyright (c) 2026 Skylance. All rights reserved.
import CoreBluetooth
import Foundation
import IOKit.hid
import IOKit.ps

enum ParsedBTLELogLine: Equatable {
    case dispatch(deviceUUID: String)
    case report(reportID: Int, bytes: [UInt8])
    case redacted(reportID: Int)
}

enum BTLEServerLogParser {
    static func parse(line: String) -> ParsedBTLELogLine? {
        for marker in ["Dispatching GATT indication for device \"", "Dispatching GATT notification for device \""] {
            if let start = line.range(of: marker)?.upperBound {
                let tail = line[start...]
                guard let end = tail.firstIndex(of: "\"") else { return nil }
                let uuid = tail[..<end]
                guard !uuid.isEmpty, uuid.utf8.allSatisfy({ $0 == 45 || hexDigit($0) != nil }) else { return nil }
                return .dispatch(deviceUUID: uuid.uppercased())
            }
        }

        guard let start = line.range(of: "Updated input report for ID #")?.upperBound else { return nil }
        let tail = line[start...]
        let digits = tail.prefix { character in
            character.asciiValue.map { (48...57).contains($0) } ?? false
        }
        guard let reportID = Int(digits), digits.endIndex < tail.endIndex,
              tail[digits.endIndex] == ":" else { return nil }
        let body = tail[tail.index(after: digits.endIndex)...].drop(while: \.isWhitespace)
        if body.hasPrefix("<private>") { return .redacted(reportID: reportID) }

        let hex: Substring
        if body.first == "<", let end = body.firstIndex(of: ">") {
            hex = body[body.index(after: body.startIndex)..<end]
        } else if body.first == "{", let field = bytesField(in: body) {
            hex = field
        } else {
            return nil
        }
        guard let bytes = decodeHex(String(hex.filter { $0 != " " })) else { return nil }
        return .report(reportID: reportID, bytes: bytes)
    }

    private static func bytesField(in body: Substring) -> Substring? {
        var depth = 0
        guard let end = body.firstIndex(where: { character in
            if character == "{" { depth += 1 }
            if character == "}" { depth -= 1 }
            return depth == 0
        }) else { return nil }

        let fields = body[body.index(after: body.startIndex)..<end]
        var remaining = fields
        while let key = remaining.range(of: "bytes") {
            let left = key.lowerBound == fields.startIndex ? nil : fields[fields.index(before: key.lowerBound)]
            remaining = remaining[key.upperBound...]
            if let left, left.isLetter || left.isNumber || left == "_" { continue }
            let equals = remaining.drop(while: \.isWhitespace)
            guard equals.first == "=" else { continue }
            let value = equals.dropFirst().drop(while: \.isWhitespace)
            guard value.hasPrefix("0x") || value.hasPrefix("0X") else { return nil }
            return value.dropFirst(2).prefix(while: { $0 != "," && $0 != "}" })
        }
        return nil
    }

    private static func hexDigit(_ value: UInt8) -> UInt8? {
        switch value {
        case 48...57: value - 48
        case 65...70: value - 55
        case 97...102: value - 87
        default: nil
        }
    }

    static func decodeHex(_ hex: String) -> [UInt8]? {
        let text = hex.utf8
        let count = text.count
        guard count > 0, count.isMultiple(of: 2) else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(count / 2)
        var digits = text.makeIterator()
        while let high = digits.next(), let low = digits.next() {
            guard let a = hexDigit(high), let b = hexDigit(low) else { return nil }
            bytes.append(a << 4 | b)
        }
        return bytes
    }

    static func decodeUsage(reportID: Int, bytes: [UInt8]) -> UInt16? {
        switch reportID {
        case 2 where bytes.count >= 2:
            return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        case 1 where (1...2).contains(bytes.count):
            let index = bytes[0] == 0 && bytes.count == 2 ? bytes[1] : bytes[0]
            return index == 0 ? 0 : RemoteButtonCatalog.report1IndexToUsage[index]
        default:
            return nil
        }
    }

    static func formatHex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", UInt32($0)) }.joined(separator: " ")
    }
}

struct ReportAttributionState {
    var targetDeviceUUID: String?
    var lastDispatchUUID: String?
    var lastDispatchTime: Date?
    var activeUsage: UInt16?
    let attributionWindow: TimeInterval

    init(targetDeviceUUID: String? = nil, attributionWindow: TimeInterval = 0.25) {
        self.targetDeviceUUID = targetDeviceUUID
        self.attributionWindow = attributionWindow
    }

    mutating func recordDispatch(uuid: String, at now: Date) {
        lastDispatchUUID = uuid.uppercased()
        lastDispatchTime = now
    }

    func shouldAccept(usage: UInt16, at now: Date) -> Bool {
        if usage == 0 && activeUsage != nil { return true }
        guard let target = targetDeviceUUID, !target.isEmpty,
              let uuid = lastDispatchUUID, let time = lastDispatchTime else { return true }
        let delta = now.timeIntervalSince(time)
        return abs(delta) > attributionWindow || uuid == target.uppercased()
    }
}

final class IOHIDRemoteMonitor {
    var onDeviceInfoChanged: ((RemoteDeviceInfo) -> Void)?
    var onUsageEvent: ((UInt16, Int, [UInt8]) -> Void)?
    var onStatusNote: ((String, Bool) -> Void)?
    var onAccessDenied: ((Bool) -> Void)?
    private(set) var currentInfo = RemoteDeviceInfo()
    private(set) var physicalUUID: String?
    private(set) var isDeviceOpened = false

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var reportBuffer: UnsafeMutablePointer<UInt8>?
    private let reportCapacity = 64
    private var batteryTimer: Timer?
    private var batteryQueryInFlight = false
    private var deviceGeneration: UInt64 = 0

    deinit {
        batteryTimer?.invalidate()
        closeDevice()
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
    }

    func start() {
        if !Thread.isMainThread {
            DispatchQueue.main.sync { start() }
            return
        }
        if manager != nil { stop() }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDVendorIDKey: RemoteButtonCatalog.chromecastVID,
            kIOHIDProductIDKey: RemoteButtonCatalog.chromecastPID
        ] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, result, _, device in
            guard let context, result == kIOReturnSuccess else { return }
            Unmanaged<IOHIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue().attach(device)
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            Unmanaged<IOHIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue().detach(device)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            stop()
            onStatusNote?("IOHID 无法启动 (\(result))", true)
            return
        }
        guard self.manager == manager else { return }
        if self.device == nil,
           let connected = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
           let first = connected.first {
            attach(first)
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.refreshBattery() }
        batteryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        if !Thread.isMainThread {
            DispatchQueue.main.sync { stop() }
            return
        }
        batteryTimer?.invalidate()
        batteryTimer = nil
        closeDevice()
        if let manager {
            IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
            IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
            IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        manager = nil
        publish(RemoteDeviceInfo())
    }

    private func attach(_ device: IOHIDDevice) {
        guard manager != nil, self.device == nil else { return }
        self.device = device
        deviceGeneration += 1
        func property(_ key: String) -> CFTypeRef? {
            IOHIDDeviceGetProperty(device, key as CFString)
        }
        let name = property(kIOHIDProductKey) as? String ?? RemoteDeviceInfo().name
        physicalUUID = (property(kIOHIDPhysicalDeviceUniqueIDKey) as? String)?.uppercased()
        let firmware = (property("kBTFirmwareRevisionKey") as? String)
            ?? (property("BTFirmwareRevision") as? String)
            ?? (property("FirmwareRevision") as? String)
            ?? (property("FirmwareVersion") as? String)
            ?? ""
        var info = RemoteDeviceInfo(
            connected: true, name: name, manufacturer: property(kIOHIDManufacturerKey) as? String ?? "",
            versionNumber: (property(kIOHIDVersionNumberKey) as? NSNumber)?.intValue ?? 0,
            firmware: firmware,
            serial: property(kIOHIDSerialNumberKey) as? String ?? "",
            address: property("DeviceAddress") as? String ?? ""
        )

        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if result == kIOReturnSuccess {
            isDeviceOpened = true
            onAccessDenied?(false)
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: reportCapacity)
            reportBuffer = buffer
            IOHIDDeviceRegisterInputReportCallback(device, buffer, reportCapacity, {
                context, result, _, _, reportID, bytes, length in
                guard let context, result == kIOReturnSuccess, (0...64).contains(length) else { return }
                let monitor = Unmanaged<IOHIDRemoteMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.receive(reportID: Int(reportID), bytes: Array(UnsafeBufferPointer(start: bytes, count: length)))
            }, Unmanaged.passUnretained(self).toOpaque())
        }
        info.batteryPercent = Self.powerSourceBattery(name: name) ?? Self.hidBattery(device)
        publish(info)
        guard self.device == device else { return }
        if result == kIOReturnNotPermitted { onAccessDenied?(true) }
        if result != kIOReturnSuccess { onStatusNote?("IOHID 无法打开遥控器 (\(result))", true) }
        if info.batteryPercent == nil { refreshBattery() }
    }

    private func detach(_ device: IOHIDDevice) {
        guard self.device == device else { return }
        closeDevice()
        publish(RemoteDeviceInfo())
        if let manager, let available = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
           let next = available.first(where: { $0 != device }) {
            attach(next)
        }
    }

    private func closeDevice() {
        if let device, let buffer = reportBuffer {
            IOHIDDeviceRegisterInputReportCallback(device, buffer, reportCapacity, nil, nil)
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
            buffer.deallocate()
        }
        reportBuffer = nil
        device = nil
        physicalUUID = nil
        isDeviceOpened = false
        deviceGeneration += 1
    }

    private func receive(reportID: Int, bytes: [UInt8]) {
        let payload = reportID != 0 && bytes.first.map(Int.init) == reportID ? Array(bytes.dropFirst()) : bytes
        guard let usage = BTLEServerLogParser.decodeUsage(reportID: reportID, bytes: payload) else { return }
        // The manager delivers input on the main run loop.
        onUsageEvent?(usage, reportID, payload)
    }

    func refreshBattery() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.refreshBattery() }
            return
        }
        guard let device, currentInfo.connected else { return }
        let name = currentInfo.name
        if let percent = Self.powerSourceBattery(name: name) ?? Self.hidBattery(device) {
            updateBattery(percent)
            return
        }
        guard !batteryQueryInFlight else { return }
        batteryQueryInFlight = true
        let generation = deviceGeneration
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let percent = Self.pmsetBattery(name: name)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.batteryQueryInFlight = false
                if self.deviceGeneration != generation {
                    self.refreshBattery()
                } else if let percent {
                    self.updateBattery(percent)
                }
            }
        }
    }

    private func publish(_ info: RemoteDeviceInfo) {
        guard currentInfo != info else { return }
        currentInfo = info
        onDeviceInfoChanged?(info)
    }

    private func updateBattery(_ percent: Int) {
        var info = currentInfo
        info.batteryPercent = percent
        publish(info)
    }

    private static func hidBattery(_ device: IOHIDDevice) -> Int? {
        guard let value = IOHIDDeviceGetProperty(device, "BatteryStrength" as CFString) as? NSNumber,
              (0...100).contains(value.intValue) else { return nil }
        return value.intValue
    }

    private static func powerSourceBattery(name: String) -> Int? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let label = details[kIOPSNameKey] as? String,
                  label.range(of: "Chromecast", options: .caseInsensitive) != nil
                    || (!name.isEmpty && label.range(of: name, options: .caseInsensitive) != nil),
                  let current = (details[kIOPSCurrentCapacityKey] as? NSNumber)?.doubleValue else { continue }
            let maxCapacity = (details[kIOPSMaxCapacityKey] as? NSNumber)?.doubleValue ?? 100
            guard maxCapacity > 0 else { continue }
            let percent = (current / maxCapacity * 100).rounded()
            if (0...100).contains(percent) { return Int(percent) }
        }
        return nil
    }

    private static func pmsetBattery(name: String) -> Int? {
        let child = Process()
        let stdout = Pipe()
        child.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        child.arguments = ["-g", "accps"]
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { return nil }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else { return nil }
        return RemoteButtonCatalog.parsePmsetBatteryPercent(String(decoding: data, as: UTF8.self), deviceName: name)
    }
}

final class BTLEServerLogMonitor {
    var onRunningChanged: ((Bool) -> Void)?
    var onUsageEvent: ((UInt16, Int, [UInt8]) -> Void)?
    var onRedactedPacket: ((Int) -> Void)?
    var onError: ((String) -> Void)?

    private let queue = DispatchQueue(label: "skylance.remote.bluetooth-log")
    private let queueKey = DispatchSpecificKey<UInt8>()
    private var attribution = ReportAttributionState()
    private var lineBuffer = Data()
    private var discardingLine = false
    private let lineLimit = 64 * 1024
    private var process: Process?
    private var output: FileHandle?
    private var errorOutput: FileHandle?
    private var desiredRunning = false
    private var generation: UInt64 = 0

    init() { queue.setSpecific(key: queueKey, value: 1) }

    deinit { stop() }

    var targetDeviceUUID: String? {
        get { onQueue { attribution.targetDeviceUUID } }
        set {
            onQueue {
                let target = newValue?.uppercased()
                if attribution.targetDeviceUUID != target {
                    attribution.targetDeviceUUID = target
                    attribution.lastDispatchUUID = nil
                    attribution.lastDispatchTime = nil
                }
            }
        }
    }

    func updateActiveUsage(_ usage: UInt16?) {
        onQueue { attribution.activeUsage = usage }
    }

    func start() {
        onQueue {
            if desiredRunning || process != nil {
                let previous = process
                resetProcessState()
                if let previous, previous.isRunning { previous.terminate() }
            }
            desiredRunning = true
            generation += 1
            launch()
        }
    }

    func stop() {
        onQueue {
            guard desiredRunning else { return }
            desiredRunning = false
            generation += 1
            let previous = process
            resetProcessState()
            if let previous, previous.isRunning { previous.terminate() }
            notify { $0.onRunningChanged?(false) }
        }
    }

    private func onQueue<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return work() }
        return queue.sync(execute: work)
    }

    private func launch() {
        guard desiredRunning, process == nil else { return }
        let child = Process()
        let pipe = Pipe()
        let errPipe = Pipe()
        let reader = pipe.fileHandleForReading
        let errReader = errPipe.fileHandleForReading
        child.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        let predicate = """
        subsystem == "com.apple.bluetooth" AND (
            ((process == "BTLEServer" OR category == "BTLEServer") AND eventMessage CONTAINS "Updated input report for ID #")
            OR (process == "bluetoothd" AND eventMessage CONTAINS "Dispatching GATT")
        )
        """
        child.arguments = ["stream", "--style", "compact", "--level", "debug", "--predicate", predicate]
        child.standardOutput = pipe
        child.standardError = errPipe
        reader.readabilityHandler = { [weak self, weak child] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            guard let self, let child else { return }
            self.queue.async { [weak self, weak child] in
                guard let self, let child, self.process === child else { return }
                self.consume(data)
            }
        }
        errReader.readabilityHandler = { [weak self, weak child] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, let self, let child else { return }
            self.queue.async { [weak self, weak child] in
                guard let self, let child, self.process === child else { return }
                self.notify { $0.onError?(text) }
            }
        }
        child.terminationHandler = { [weak self] terminated in
            guard let self else { return }
            self.queue.async { [weak self] in
                guard let self, self.process === terminated else { return }
                self.resetProcessState()
                self.notify { $0.onRunningChanged?(false) }
                self.retry(message: "蓝牙日志流已退出 (\(terminated.terminationStatus))")
            }
        }
        process = child
        output = reader
        errorOutput = errReader
        do {
            try child.run()
            notify { $0.onRunningChanged?(true) }
        } catch {
            resetProcessState()
            retry(message: "蓝牙日志流无法启动：\(error.localizedDescription)")
        }
    }

    private func resetProcessState() {
        output?.readabilityHandler = nil
        output = nil
        errorOutput?.readabilityHandler = nil
        errorOutput = nil
        process = nil
        lineBuffer.removeAll(keepingCapacity: true)
        discardingLine = false
        attribution.lastDispatchUUID = nil
        attribution.lastDispatchTime = nil
        attribution.activeUsage = nil
    }

    private func retry(message: String) {
        guard desiredRunning else { return }
        notify { $0.onError?(message) }
        let token = generation
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.generation == token else { return }
            self.launch()
        }
    }

    private func notify(_ callback: @escaping (BTLEServerLogMonitor) -> Void) {
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.onQueue({ self.generation }) == token else { return }
            callback(self)
        }
    }

    private func consume(_ data: Data) {
        var start = data.startIndex
        while start < data.endIndex {
            let newline = data[start...].firstIndex(of: 10)
            let end = newline ?? data.endIndex
            if !discardingLine {
                if end - start <= lineLimit - lineBuffer.count {
                    lineBuffer.append(contentsOf: data[start..<end])
                } else {
                    lineBuffer.removeAll(keepingCapacity: true)
                    discardingLine = true
                }
            }
            guard let newline else { break }
            if !discardingLine { parseBufferedLine() }
            lineBuffer.removeAll(keepingCapacity: true)
            discardingLine = false
            start = data.index(after: newline)
        }
    }

    private func parseBufferedLine() {
        let slice = lineBuffer.last == 13 ? lineBuffer.dropLast() : lineBuffer[...]
        guard let line = BTLEServerLogParser.parse(line: String(decoding: slice, as: UTF8.self)) else { return }
        let now = Date()
        switch line {
        case let .dispatch(uuid):
            attribution.recordDispatch(uuid: uuid, at: now)
        case let .redacted(reportID):
            notify { $0.onRedactedPacket?(reportID) }
        case let .report(reportID, bytes):
            guard let usage = BTLEServerLogParser.decodeUsage(reportID: reportID, bytes: bytes),
                  attribution.shouldAccept(usage: usage, at: now) else { return }
            attribution.activeUsage = usage == 0 ? nil : usage
            notify { $0.onUsageEvent?(usage, reportID, bytes) }
        }
    }
}

enum ATVVConnectionState: String {
    case idle = "未启动"
    case unauthorized = "未授权蓝牙"
    case bluetoothOff = "蓝牙已关闭"
    case searching = "等待连接…"
    case ready = "已就绪 (ATVV)"
}

final class ATVVVoiceMonitor: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let serviceUUID = CBUUID(string: "AB5E0001-5A21-4F05-BC7D-AF01F617B664")
    static let txCharUUID = CBUUID(string: "AB5E0002-5A21-4F05-BC7D-AF01F617B664")
    static let rxCharUUID = CBUUID(string: "AB5E0003-5A21-4F05-BC7D-AF01F617B664")
    static let ctlCharUUID = CBUUID(string: "AB5E0004-5A21-4F05-BC7D-AF01F617B664")

    var onStateChanged: ((ATVVConnectionState) -> Void)?
    var onVoicePressed: (([UInt8]) -> Void)?
    var onVoiceReleased: (([UInt8]) -> Void)?
    var onCapabilities: ((ATVVCapabilities) -> Void)?
    var onAudioStart: ((UInt8, ATVVCodec, UInt8, [UInt8]) -> Void)?
    var onAudioStop: ((UInt8, [UInt8]) -> Void)?
    var onAudioSync: ((ATVVCodec, UInt16, Int16, UInt8) -> Void)?
    var onAudioPacket: (([UInt8]) -> Void)?
    var onControlPacket: (([UInt8]) -> Void)?

    private(set) var capabilities: ATVVCapabilities?
    private(set) var lastStreamID: UInt8 = 0
    private(set) var state: ATVVConnectionState = .idle

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var transmitter: CBCharacteristic?
    private var connectionTimer: Timer?
    private var voicePressed = false

    deinit {
        connectionTimer?.invalidate()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
    }

    func start() {
        if central != nil { stop() }
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionShowPowerAlertKey: false])
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tryConnectIfNeeded() }
        connectionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        setState(.searching)
    }

    func stop() {
        connectionTimer?.invalidate()
        connectionTimer = nil
        let previous = central
        central = nil
        previous?.delegate = nil
        if let peripheral { previous?.cancelPeripheralConnection(peripheral) }
        clearConnection()
        if central == nil { setState(.idle) }
    }

    func tryConnectIfNeeded() {
        guard let central, central.state == .poweredOn, peripheral == nil else { return }
        let candidates = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID])
        guard let device = candidates.first(where: {
            $0.name?.range(of: "Chromecast", options: .caseInsensitive) != nil
        }) ?? candidates.first else { return }
        peripheral = device
        device.delegate = self
        central.connect(device)
    }

    func sendMicOpen() {
        if let capabilities, capabilities.version == .v04 {
            send([0x0C, 0x00, capabilities.preferredCodec.rawValue])
        } else {
            send([0x0C, 0x00])
        }
    }

    func sendMicClose() {
        send(capabilities?.version == .v04 ? [0x0D] : [0x0D, lastStreamID])
    }

    func sendMicExtend() {
        if capabilities?.version == .v04 { sendMicOpen() }
        else { send([0x0E, lastStreamID]) }
    }

    private func send(_ bytes: [UInt8]) {
        guard let peripheral, let transmitter, peripheral.state == .connected else { return }
        let type: CBCharacteristicWriteType = transmitter.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(Data(bytes), for: transmitter, type: type)
    }

    private func setState(_ next: ATVVConnectionState) {
        guard state != next else { return }
        state = next
        onStateChanged?(next)
    }

    private func clearConnection() {
        peripheral?.delegate = nil
        peripheral = nil
        transmitter = nil
        capabilities = nil
        lastStreamID = 0
        releaseVoice([])
    }

    private func pressVoice(_ bytes: [UInt8]) {
        guard !voicePressed else { return }
        voicePressed = true
        onVoicePressed?(bytes)
    }

    private func releaseVoice(_ bytes: [UInt8]) {
        guard voicePressed else { return }
        voicePressed = false
        onVoiceReleased?(bytes)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        switch central.state {
        case .poweredOn:
            if state != .ready { setState(.searching) }
            tryConnectIfNeeded()
        case .unauthorized, .unsupported, .poweredOff, .unknown, .resetting:
            clearConnection()
            guard self.central === central else { return }
            switch central.state {
            case .unauthorized, .unsupported: setState(.unauthorized)
            case .poweredOff: setState(.bluetoothOff)
            default: setState(.searching)
            }
        @unknown default:
            clearConnection()
            if self.central === central { setState(.searching) }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central, self.peripheral === peripheral else { return }
        peripheral.discoverServices([Self.serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnected(central, peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnected(central, peripheral)
    }

    private func disconnected(_ central: CBCentralManager, _ peripheral: CBPeripheral) {
        guard self.central === central, self.peripheral === peripheral else { return }
        clearConnection()
        if self.central === central, self.peripheral == nil, central.state == .poweredOn {
            setState(.searching)
        }
    }

    private func cancelDiscovery(_ peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        central?.cancelPeripheralConnection(peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else {
            cancelDiscovery(peripheral)
            return
        }
        peripheral.discoverCharacteristics([Self.txCharUUID, Self.rxCharUUID, Self.ctlCharUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral, service.uuid == Self.serviceUUID else { return }
        let characteristics = service.characteristics ?? []
        guard error == nil, let tx = characteristics.first(where: { $0.uuid == Self.txCharUUID }),
              let rx = characteristics.first(where: { $0.uuid == Self.rxCharUUID }),
              let ctl = characteristics.first(where: { $0.uuid == Self.ctlCharUUID }) else {
            cancelDiscovery(peripheral)
            return
        }
        transmitter = tx
        peripheral.setNotifyValue(true, for: rx)
        peripheral.setNotifyValue(true, for: ctl)
        send([0x0A, 0x01, 0x00, 0x00, 0x03, 0x03])
    }

    func peripheral(
        _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?
    ) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, characteristic.isNotifying else {
            cancelDiscovery(peripheral)
            return
        }
        if characteristic.uuid == Self.ctlCharUUID { setState(.ready) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, error == nil, let value = characteristic.value else { return }
        let bytes = Array(value)
        if characteristic.uuid == Self.rxCharUUID {
            if !bytes.isEmpty { onAudioPacket?(bytes) }
        } else if characteristic.uuid == Self.ctlCharUUID {
            onControlPacket?(bytes)
            if self.peripheral === peripheral { receiveControl(bytes) }
        }
    }

    private func receiveControl(_ bytes: [UInt8]) {
        switch ATVVControlPacket.parse(bytes, version: capabilities?.version) {
        case let .capabilities(caps):
            capabilities = caps
            onCapabilities?(caps)
        case let .audioSync(codec, sequence, predictor, index):
            onAudioSync?(codec, sequence, predictor, index)
        case let .audioStart(reason, codec, streamID):
            lastStreamID = streamID
            let connected = peripheral
            onAudioStart?(reason, codec, streamID, bytes)
            if reason != 0, connected === peripheral { pressVoice(bytes) }
        case .startSearch:
            pressVoice(bytes)
        case let .audioStop(reason):
            let connected = peripheral
            onAudioStop?(reason, bytes)
            if connected === peripheral { releaseVoice(bytes) }
        case .micOpenError, .unknown:
            break
        }
    }
}
