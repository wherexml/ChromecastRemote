// Copyright (c) 2026 Skylance. All rights reserved.
import AudioToolbox
import CoreAudio
import Foundation
import os

enum ATVVVersion: String, Equatable {
    case v04 = "v0.4"
    case v10 = "v1.0"
}

enum ATVVCodec: UInt8, Equatable {
    case adpcm8k = 0x01
    case adpcm16k = 0x02

    var sampleRate: Double { self == .adpcm8k ? 8_000 : 16_000 }
    var label: String { self == .adpcm8k ? "8 kHz ADPCM" : "16 kHz ADPCM" }
}

struct ATVVCapabilities: Equatable {
    let version: ATVVVersion
    let codecs: UInt8
    let interactionModel: UInt8
    let frameSize: Int

    var preferredCodec: ATVVCodec { codecs & 0x02 != 0 ? .adpcm16k : .adpcm8k }
    var summary: String { "\(version.rawValue) · \(preferredCodec.label) · 帧长 \(frameSize)" }
}

enum ATVVControlPacket: Equatable {
    case audioStop(reason: UInt8)
    case audioStart(reason: UInt8, codec: ATVVCodec, streamID: UInt8)
    case startSearch
    case audioSync(codec: ATVVCodec, sequence: UInt16, predictor: Int16, stepIndex: UInt8)
    case capabilities(ATVVCapabilities)
    case micOpenError(UInt16)
    case unknown([UInt8])

    static func parse(_ bytes: [UInt8], version: ATVVVersion?) -> ATVVControlPacket {
        guard let command = bytes.first else { return .unknown(bytes) }
        func word(at index: Int) -> UInt16 {
            UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
        }
        switch command {
        case 0x00:
            return .audioStop(reason: bytes.count > 1 ? bytes[1] : 0)
        case 0x04:
            guard bytes.count >= 3, let codec = ATVVCodec(rawValue: bytes[2]) else {
                return .audioStart(reason: 0, codec: .adpcm16k, streamID: 0)
            }
            return .audioStart(reason: bytes[1], codec: codec, streamID: bytes.count >= 4 ? bytes[3] : 0)
        case 0x08:
            return .startSearch
        case 0x0A:
            guard version != .v04, bytes.count >= 7, let codec = ATVVCodec(rawValue: bytes[1]) else {
                return .unknown(bytes)
            }
            return .audioSync(codec: codec, sequence: word(at: 2),
                              predictor: Int16(bitPattern: word(at: 4)), stepIndex: bytes[6])
        case 0x0B:
            guard bytes.count >= 3 else { return .unknown(bytes) }
            switch word(at: 1) {
            case 0x0100 where bytes.count >= 7:
                return .capabilities(.init(version: .v10, codecs: bytes[3], interactionModel: bytes[4],
                                           frameSize: Int(word(at: 5))))
            case 0x0004 where bytes.count >= 9:
                return .capabilities(.init(version: .v04, codecs: bytes[4], interactionModel: 0,
                                           frameSize: Int(word(at: 5))))
            default:
                return .unknown(bytes)
            }
        case 0x0C where bytes.count >= 3:
            return .micOpenError(word(at: 1))
        default:
            return .unknown(bytes)
        }
    }
}

struct ATVVADPCMDecoder {
    private static let indexTable = [-1, -1, -1, -1, 2, 4, 6, 8]
    private static let stepTable = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60,
        66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371,
        408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878,
        2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845,
        8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086,
        29794, 32767
    ]

    private(set) var predictor = 0
    private(set) var stepIndex = 0
    var highNibbleFirst = true

    mutating func reset(predictor: Int16 = 0, stepIndex: UInt8 = 0) {
        self.predictor = Int(predictor)
        self.stepIndex = min(88, Int(stepIndex))
    }

    mutating func decode(
        bytes: [UInt8], version: ATVVVersion, expectedFrameSize: Int, gain: Float
    ) -> (samples: [Float], rms: Float, dcOffset: Float) {
        let hasHeader = version == .v04 && bytes.count == expectedFrameSize && bytes.count >= 6
        var samples: [Float] = []
        var squares: Double = 0
        var rawSum: Double = 0
        let payload = bytes.dropFirst(hasHeader ? 6 : 0)
        samples.reserveCapacity(payload.count * 2 + (hasHeader ? 1 : 0))

        func record(_ predictor: Int) {
            let raw = Float(predictor) / 32768
            let scaled = min(1, max(-1, raw * gain))
            samples.append(scaled)
            squares += Double(scaled) * Double(scaled)
            rawSum += Double(raw)
        }
        if hasHeader {
            reset(predictor: Int16(bitPattern: UInt16(bytes[3]) << 8 | UInt16(bytes[4])), stepIndex: bytes[5])
            record(predictor)
        }
        for byte in payload {
            let high = Int(byte >> 4)
            let low = Int(byte & 0x0F)
            record(decodeNibble(highNibbleFirst ? high : low))
            record(decodeNibble(highNibbleFirst ? low : high))
        }
        guard !samples.isEmpty else { return (samples, 0, 0) }
        let divisor = Double(samples.count)
        return (samples, Float(sqrt(squares / divisor)), Float(abs(rawSum / divisor)))
    }

    private mutating func decodeNibble(_ nibble: Int) -> Int {
        let step = Self.stepTable[stepIndex]
        var delta = step >> 3
        if nibble & 4 != 0 { delta += step }
        if nibble & 2 != 0 { delta += step >> 1 }
        if nibble & 1 != 0 { delta += step >> 2 }
        predictor += nibble & 8 == 0 ? delta : -delta
        predictor = min(32767, max(-32768, predictor))
        stepIndex = min(88, max(0, stepIndex + Self.indexTable[nibble & 7]))
        return predictor
    }
}

final class AudioRingBuffer {
    private struct State {
        let samples: UnsafeMutablePointer<Float>
        let capacity: Int
        var head = 0
        var count = 0

        func advancing(_ index: Int, by distance: Int) -> Int {
            let end = index + distance
            return end < capacity ? end : end - capacity
        }
    }

    private let lock: OSAllocatedUnfairLock<State>

    init(capacity: Int) {
        let capacity = max(1024, capacity)
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        samples.initialize(repeating: 0, count: capacity)
        lock = OSAllocatedUnfairLock(uncheckedState: State(samples: samples, capacity: capacity))
    }

    deinit {
        lock.withLockUnchecked { $0.samples.deallocate() }
    }

    func clear() {
        lock.withLockUnchecked { state in
            state.head = 0
            state.count = 0
        }
    }

    func write(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { input in
            guard let source = input.baseAddress, input.count > 0 else { return }
            lock.withLockUnchecked { state in
                let capacity = state.capacity
                if input.count >= capacity {
                    state.samples.update(from: source + (input.count - capacity), count: capacity)
                    state.head = 0
                    state.count = capacity
                    return
                }
                let tail = state.advancing(state.head, by: state.count)
                let first = min(input.count, capacity - tail)
                (state.samples + tail).update(from: source, count: first)
                if first < input.count {
                    state.samples.update(from: source + first, count: input.count - first)
                }
                let total = state.count + input.count
                state.head = state.advancing(state.head, by: max(0, total - capacity))
                state.count = min(capacity, total)
            }
        }
    }

    func read(into left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>?, frames: Int) {
        guard frames > 0 else { return }
        let copied = lock.withLockUnchecked { state in
            let available = min(state.count, frames)
            let first = min(available, state.capacity - state.head)
            if first > 0 {
                left.update(from: state.samples + state.head, count: first)
                right?.update(from: state.samples + state.head, count: first)
            }
            if first < available {
                (left + first).update(from: state.samples, count: available - first)
                (right.map { $0 + first })?.update(from: state.samples, count: available - first)
            }
            state.count -= available
            state.head = state.advancing(state.head, by: available)
            return available
        }
        if copied < frames {
            (left + copied).update(repeating: 0, count: frames - copied)
            (right.map { $0 + copied })?.update(repeating: 0, count: frames - copied)
        }
    }
}

struct AudioInputDeviceOption: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isVirtual: Bool
    let isBlackHole: Bool

    var isLoopbackBridge: Bool { isBlackHole }
}

private enum AudioProperties {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T) -> Bool {
        var property = address(selector)
        return withUnsafeMutableBytes(of: &value) { bytes in
            guard let data = bytes.baseAddress else { return false }
            var size = UInt32(bytes.count)
            return AudioObjectGetPropertyData(id, &property, 0, nil, &size, data) == noErr
                && size == bytes.count
        }
    }

    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var value: Unmanaged<CFString>?
        guard read(id, selector, into: &value) else { return nil }
        return value.map { $0.takeRetainedValue() as String }
    }

    static func ids(_ selector: AudioObjectPropertySelector) -> [AudioObjectID]? {
        var property = address(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr else { return nil }
        let stride = MemoryLayout<AudioObjectID>.stride
        guard size % UInt32(stride) == 0 else { return nil }
        if size == 0 { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / stride)
        let status = ids.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return false }
            return AudioObjectGetPropertyData(system, &property, 0, nil, &size, base) == noErr
        }
        guard status, Int(size) % stride == 0, Int(size) / stride <= ids.count else { return nil }
        return Array(ids.prefix(Int(size) / stride))
    }

    static func hasStreams(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var property = address(kAudioDevicePropertyStreams, scope: scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &property, 0, nil, &size) == noErr
            && size >= MemoryLayout<AudioStreamID>.size
    }
}

enum SystemAudioRouter {
    static let defaultLoopbackHints = ["Skylance", "BlackHole"]

    static func isLoopbackDeviceName(_ name: String, hints: [String] = defaultLoopbackHints) -> Bool {
        hints.contains { !$0.isEmpty && name.range(of: $0, options: .caseInsensitive) != nil }
    }

    static func preferredLoopbackInputDevice(
        from devices: [AudioInputDeviceOption],
        preferredHints: [String] = defaultLoopbackHints
    ) -> AudioInputDeviceOption? {
        for hint in preferredHints where !hint.isEmpty {
            if let match = devices.first(where: { isLoopbackDeviceName($0.name, hints: [hint]) }) {
                return match
            }
        }
        return devices.first { $0.isLoopbackBridge }
    }

    static func listInputDevices() -> [AudioInputDeviceOption] {
        (AudioProperties.ids(kAudioHardwarePropertyDevices) ?? []).compactMap { id in
            guard AudioProperties.hasStreams(id, scope: kAudioObjectPropertyScopeInput),
                  let name = AudioProperties.string(id, kAudioObjectPropertyName),
                  let uid = AudioProperties.string(id, kAudioDevicePropertyDeviceUID)
            else { return nil }
            var transport: UInt32 = 0
            _ = AudioProperties.read(id, kAudioDevicePropertyTransportType, into: &transport)
            let loopback = isLoopbackDeviceName(name)
            let isVirtual = loopback
                || transport == kAudioDeviceTransportTypeVirtual
                || transport == kAudioDeviceTransportTypeAggregate
            return AudioInputDeviceOption(id: id, uid: uid, name: name,
                                          isVirtual: isVirtual,
                                          isBlackHole: loopback)
        }
    }

    static func defaultInputDevice() -> AudioInputDeviceOption? {
        var id = AudioDeviceID()
        guard AudioProperties.read(AudioProperties.system, kAudioHardwarePropertyDefaultInputDevice, into: &id)
        else { return nil }
        return listInputDevices().first { $0.id == id }
    }

    @discardableResult
    static func setDefaultInputDevice(_ id: AudioDeviceID) -> Bool {
        var property = AudioProperties.address(kAudioHardwarePropertyDefaultInputDevice)
        var value = id
        return AudioObjectSetPropertyData(AudioProperties.system, &property, 0, nil,
                                          UInt32(MemoryLayout<AudioDeviceID>.size), &value) == noErr
    }

    static func resolveFallbackDevice(
        from devices: [AudioInputDeviceOption], preferredName: String, priorUID: String? = nil
    ) -> AudioInputDeviceOption? {
        let candidates = devices.filter { !$0.isBlackHole }
        let preferred = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !preferred.isEmpty,
           let match = candidates.first(where: {
               $0.uid == preferred || $0.name.compare(preferred, options: .caseInsensitive) == .orderedSame
           }) {
            return match
        }
        if let priorUID, !priorUID.isEmpty,
           let match = candidates.first(where: { $0.uid == priorUID }) {
            return match
        }
        return candidates.first { $0.name.range(of: "Wireless Mic Rx", options: .caseInsensitive) != nil }
            ?? candidates.first { $0.name.range(of: "Studio Display", options: .caseInsensitive) != nil }
            ?? candidates.first { !$0.isVirtual }
            ?? candidates.first
    }

    static func hasExternalRunningInputClient(excludingPID: pid_t = getpid()) -> Bool? {
        guard #available(macOS 14.2, *),
              let processes = AudioProperties.ids(kAudioHardwarePropertyProcessObjectList) else { return nil }
        for process in processes {
            var pid: pid_t = 0
            // Ignore short-lived process objects that exited between enumeration and property read.
            guard AudioProperties.read(process, kAudioProcessPropertyPID, into: &pid) else { continue }
            if pid == excludingPID { continue }
            var running: UInt32 = 0
            guard AudioProperties.read(process, kAudioProcessPropertyIsRunningInput, into: &running) else { continue }
            if running != 0 { return true }
        }
        return false
    }
}

enum MicIdleStopReason: Equatable {
    case clientStopped, neverOpened
}

struct MicInputIdleTracker {
    var enabled = false
    var startedAt: Date?
    var sawActiveClient = false
    var idleSince: Date?
    var stopAfterClientIdleSeconds: TimeInterval = 1.0
    var stopIfNeverOpenedSeconds: TimeInterval = 12.0

    mutating func begin(at now: Date, enabled: Bool) {
        reset()
        self.enabled = enabled
        startedAt = now
    }

    mutating func reset() {
        enabled = false
        startedAt = nil
        sawActiveClient = false
        idleSince = nil
    }

    mutating func update(hasActiveInputClient: Bool?, at now: Date) -> MicIdleStopReason? {
        guard enabled, let hasActiveInputClient else { return nil }
        if hasActiveInputClient {
            sawActiveClient = true
            idleSince = nil
            return nil
        }
        if sawActiveClient {
            let since = idleSince ?? now
            idleSince = since
            return now.timeIntervalSince(since) >= stopAfterClientIdleSeconds ? .clientStopped : nil
        }
        if let startedAt, now.timeIntervalSince(startedAt) >= stopIfNeverOpenedSeconds {
            return .neverOpened
        }
        return nil
    }
}

final class VirtualMicAudioBridge {
    private let lock = NSLock()
    private var audioUnit: AudioUnit?
    private var ring: AudioRingBuffer?
    private var outputRate = 48_000.0
    private var inputRate: Double?
    private var nextInputPosition = 1.0
    private var previousSample: Float?
    private var deviceName: String?

    var targetDeviceName: String? { lock.withLock { deviceName } }
    var isRunning: Bool { lock.withLock { audioUnit != nil } }

    deinit { stop() }

    static func findLoopbackDevice(
        preferredHints: [String] = SystemAudioRouter.defaultLoopbackHints
    ) -> (id: AudioDeviceID, name: String, sampleRate: Double)? {
        let devices: [(id: AudioDeviceID, name: String)] =
            (AudioProperties.ids(kAudioHardwarePropertyDevices) ?? []).compactMap { id in
                guard AudioProperties.hasStreams(id, scope: kAudioObjectPropertyScopeOutput),
                      let name = AudioProperties.string(id, kAudioObjectPropertyName) else { return nil }
                return (id, name)
            }
        for hint in preferredHints where !hint.isEmpty {
            if let device = devices.first(where: { SystemAudioRouter.isLoopbackDeviceName($0.name, hints: [hint]) }) {
                var rate: Double = 0
                if !AudioProperties.read(device.id, kAudioDevicePropertyNominalSampleRate, into: &rate)
                    || !rate.isFinite || rate <= 0 || rate > Double(UInt32.max) {
                    rate = 48_000
                }
                return (device.id, device.name, rate)
            }
        }
        return nil
    }

    static func findBlackHoleDevice() -> (id: AudioDeviceID, name: String, sampleRate: Double)? {
        findLoopbackDevice()
    }

    @discardableResult
    func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if audioUnit != nil { return true }
        guard let target = Self.findLoopbackDevice() else { return false }
        var componentType = AudioComponentDescription(
            componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &componentType) else { return false }
        var instance: AudioUnit?
        guard AudioComponentInstanceNew(component, &instance) == noErr, let unit = instance else { return false }

        var output: UInt32 = 1
        var input: UInt32 = 0
        var device = target.id
        var format = AudioStreamBasicDescription(
            mSampleRate: target.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
        )
        let buffer = AudioRingBuffer(capacity: max(48_000, Int(target.sampleRate.rounded(.up))))
        var initialized = false
        var started = false
        defer {
            withExtendedLifetime(buffer) {
                if !started {
                    if initialized { AudioUnitUninitialize(unit) }
                    AudioComponentInstanceDispose(unit)
                }
            }
        }
        var render = AURenderCallbackStruct(
            inputProc: { context, _, _, _, frames, list in
                guard let list, frames > 0 else { return noErr }
                let channels = UnsafeMutableAudioBufferListPointer(list)
                guard !channels.isEmpty, let left = channels[0].mData?.assumingMemoryBound(to: Float.self)
                else { return noErr }
                let right = channels.count > 1 ? channels[1].mData?.assumingMemoryBound(to: Float.self) : nil
                let ring = Unmanaged<AudioRingBuffer>.fromOpaque(context).takeUnretainedValue()
                ring.read(into: left, right: right, frames: Int(frames))
                return noErr
            },
            inputProcRefCon: Unmanaged.passUnretained(buffer).toOpaque()
        )

        let uintSize = UInt32(MemoryLayout<UInt32>.size)
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0,
                                   &output, uintSize) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1,
                                   &input, uintSize) == noErr,
              AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                   &device, uintSize) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0,
                                   &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr,
              AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0,
                                   &render, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr,
              AudioUnitInitialize(unit) == noErr
        else { return false }
        initialized = true
        guard AudioOutputUnitStart(unit) == noErr else { return false }
        started = true
        audioUnit = unit
        ring = buffer
        outputRate = target.sampleRate
        deviceName = target.name
        return true
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        if let audioUnit {
            AudioOutputUnitStop(audioUnit)
            AudioUnitUninitialize(audioUnit)
            AudioComponentInstanceDispose(audioUnit)
        }
        audioUnit = nil
        ring?.clear()
        ring = nil
        resetResampler()
        deviceName = nil
    }

    func enqueueMono(_ samples: [Float], inputSampleRate: Double) {
        lock.lock()
        defer { lock.unlock() }
        guard let ring, let first = samples.first, let last = samples.last,
              inputSampleRate > 0, inputSampleRate.isFinite else { return }
        if inputRate != inputSampleRate {
            resetResampler()
            inputRate = inputSampleRate
        }
        if abs(inputSampleRate - outputRate) < 1 {
            previousSample = last
            ring.write(samples)
            return
        }

        let step = inputSampleRate / outputRate
        let end = Double(samples.count)
        guard step > 0 else { return }
        var resampled: [Float] = []
        var position = nextInputPosition
        // The ring discards old output, so skip any part of an unusually large packet that cannot survive.
        let capacity = max(48_000, Int(outputRate.rounded(.up)))
        if (end - position) / step >= Double(capacity) {
            let remainder = (end - position).truncatingRemainder(dividingBy: step)
            position = end - remainder - Double(capacity - 1) * step
        }
        let prior = previousSample ?? first
        while position <= end && resampled.count < capacity {
            let clamped = max(0, position)
            let lower = Int(clamped)
            let fraction = Float(clamped - Double(lower))
            let a = lower == 0 ? prior : samples[lower - 1]
            let b = lower == samples.count ? a : samples[lower]
            resampled.append(a + (b - a) * fraction)
            position += step
        }
        nextInputPosition = position - end
        previousSample = last
        ring.write(resampled)
    }

    private func resetResampler() {
        inputRate = nil
        nextInputPosition = 1
        previousSample = nil
    }
}
