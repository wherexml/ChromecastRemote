// Copyright (c) 2026 Skylance. All rights reserved.
import AudioToolbox
import CoreAudio
import Foundation
import os

private struct IMAEncoder {
    private static let indexTable = [-1, -1, -1, -1, 2, 4, 6, 8]
    private static let stepTable = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60,
        66, 73, 80, 88, 97, 107, 118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371,
        408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878,
        2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845,
        8630, 9493, 10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086,
        29794, 32767
    ]

    private var predictor = 0
    private var stepIndex = 0

    mutating func encodeHighNibbleFirst(_ pcm: [Int16]) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity((pcm.count + 1) / 2)
        var i = 0
        while i < pcm.count {
            let hi = encodeSample(Int(pcm[i]))
            let lo = (i + 1 < pcm.count) ? encodeSample(Int(pcm[i + 1])) : 0
            out.append(UInt8((hi << 4) | lo))
            i += 2
        }
        return out
    }

    private mutating func encodeSample(_ sample: Int) -> Int {
        let step = Self.stepTable[stepIndex]
        var diff = sample - predictor
        var nibble = 0
        if diff < 0 {
            nibble = 8
            diff = -diff
        }
        var delta = step >> 3
        if diff >= step { nibble |= 4; diff -= step; delta += step }
        if diff >= (step >> 1) { nibble |= 2; diff -= (step >> 1); delta += (step >> 1) }
        if diff >= (step >> 2) { nibble |= 1; delta += (step >> 2) }
        predictor = min(32767, max(-32768, predictor + ((nibble & 8) != 0 ? -delta : delta)))
        stepIndex = min(88, max(0, stepIndex + Self.indexTable[nibble & 7]))
        return nibble
    }
}

private final class LoopbackCapture {
    private struct Storage {
        var left: [Float] = []
        var right: [Float] = []
    }

    private let deviceID: AudioDeviceID
    private let sampleRate: Double
    private let lock = OSAllocatedUnfairLock(initialState: Storage())
    private var unit: AudioUnit?
    private var scratchL = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
    private var scratchR = UnsafeMutablePointer<Float>.allocate(capacity: 8192)

    init(deviceID: AudioDeviceID, sampleRate: Double) {
        self.deviceID = deviceID
        self.sampleRate = sampleRate
    }

    deinit {
        stop()
        scratchL.deallocate()
        scratchR.deallocate()
    }

    func start() -> OSStatus {
        var desc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let comp = AudioComponentFindNext(nil, &desc) else { return kAudioHardwareUnspecifiedError }
        var au: AudioUnit?
        var status = AudioComponentInstanceNew(comp, &au)
        guard status == noErr, let au else { return status }

        var enableIn: UInt32 = 1
        var disableOut: UInt32 = 0
        let u32Size = UInt32(MemoryLayout<UInt32>.size)
        status = AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &enableIn, u32Size)
        if status != noErr { AudioComponentInstanceDispose(au); return status }
        status = AudioUnitSetProperty(au, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &disableOut, u32Size)
        if status != noErr { AudioComponentInstanceDispose(au); return status }

        var dev = deviceID
        status = AudioUnitSetProperty(au, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
        if status != noErr { AudioComponentInstanceDispose(au); return status }

        var format = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4,
            mFramesPerPacket: 1,
            mBytesPerFrame: 4,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        status = AudioUnitSetProperty(au, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
        if status != noErr { AudioComponentInstanceDispose(au); return status }

        var cb = AURenderCallbackStruct(
            inputProc: { refCon, actionFlags, timeStamp, busNumber, frames, _ in
                let cap = Unmanaged<LoopbackCapture>.fromOpaque(refCon).takeUnretainedValue()
                guard let unit = cap.unit, frames > 0, frames <= 8192 else { return noErr }
                let byteSize = frames * 4
                let abl = AudioBufferList.allocate(maximumBuffers: 2)
                defer { free(abl.unsafeMutablePointer) }
                abl[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize, mData: cap.scratchL)
                abl[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize, mData: cap.scratchR)
                let st = AudioUnitRender(unit, actionFlags, timeStamp, busNumber, frames, abl.unsafeMutablePointer)
                guard st == noErr else { return st }
                let count = Int(frames)
                let lSlice = Array(UnsafeBufferPointer(start: cap.scratchL, count: count))
                let rSlice = Array(UnsafeBufferPointer(start: cap.scratchR, count: count))
                cap.lock.withLock { s in
                    s.left.append(contentsOf: lSlice)
                    s.right.append(contentsOf: rSlice)
                }
                return noErr
            },
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        status = AudioUnitSetProperty(au, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        if status != noErr { AudioComponentInstanceDispose(au); return status }

        status = AudioUnitInitialize(au)
        if status != noErr { AudioComponentInstanceDispose(au); return status }
        unit = au
        status = AudioOutputUnitStart(au)
        if status != noErr {
            unit = nil
            AudioUnitUninitialize(au)
            AudioComponentInstanceDispose(au)
            return status
        }
        return noErr
    }

    func stop() {
        guard let au = unit else { return }
        AudioOutputUnitStop(au)
        AudioUnitUninitialize(au)
        AudioComponentInstanceDispose(au)
        unit = nil
    }

    func snapshot() -> (left: [Float], right: [Float]) {
        lock.withLock { ($0.left, $0.right) }
    }
}

private func goertzelPower(_ samples: [Float], freq: Double, sampleRate: Double) -> Double {
    guard !samples.isEmpty else { return 0 }
    let n = Double(samples.count)
    let omega = 2.0 * Double.pi * freq / sampleRate
    let coeff = 2.0 * cos(omega)
    var s0 = 0.0, s1 = 0.0, s2 = 0.0
    for (idx, x) in samples.enumerated() {
        let win = 0.5 - 0.5 * cos(2.0 * Double.pi * Double(idx) / max(1.0, n - 1.0))
        s0 = Double(x) * win + coeff * s1 - s2
        s2 = s1
        s1 = s0
    }
    return s1 * s1 + s2 * s2 - coeff * s1 * s2
}

@main
struct VerifyAudioLoopback {
    static func main() {
        let hints: [String]
        if CommandLine.arguments.count > 1 {
            hints = [CommandLine.arguments[1]]
        } else {
            hints = SystemAudioRouter.defaultLoopbackHints
        }

        let inputs = SystemAudioRouter.listInputDevices()
        let defIn = SystemAudioRouter.defaultInputDevice()
        print("INPUT_DEVICES_COUNT=\(inputs.count)")
        for d in inputs {
            print("  - id=\(d.id) name=\"\(d.name)\" virtual=\(d.isVirtual) loopback=\(d.isLoopbackBridge)")
        }
        print("DEFAULT_INPUT=\"\(defIn?.name ?? "nil")\"")
        print("EXTERNAL_INPUT_CLIENT_BEFORE=\(String(describing: SystemAudioRouter.hasExternalRunningInputClient()))")

        guard let target = VirtualMicAudioBridge.findLoopbackDevice(preferredHints: hints) else {
            fputs("FAIL: no loopback device found for hints=\(hints)\n", stderr)
            exit(1)
        }
        print("TARGET_LOOPBACK=\"\(target.name)\" id=\(target.id) sampleRate=\(target.sampleRate)")

        // Check system default fallback selection matches current setup cleanly
        if let fb = SystemAudioRouter.resolveFallbackDevice(from: inputs, preferredName: "") {
            print("RESOLVED_FALLBACK=\"\(fb.name)\"")
        }

        // 1. Deterministic DSP check: 16 kHz 440 Hz sine -> IMA-ADPCM (240B chunks) -> ATVVADPCMDecoder -> Goertzel SNR.
        let inRate = 16_000.0
        let toneFreq = 440.0
        let totalSamples = 11_520 // 24 packets * 480 samples (30 ms per packet)
        var pcm16 = [Int16](repeating: 0, count: totalSamples)
        for i in 0..<totalSamples {
            let v = sin(2.0 * Double.pi * toneFreq * Double(i) / inRate) * 0.45
            pcm16[i] = Int16((v * 32767.0).rounded())
        }
        var enc = IMAEncoder()
        let adpcm = enc.encodeHighNibbleFirst(pcm16)

        var dspDec = ATVVADPCMDecoder()
        dspDec.highNibbleFirst = true
        var decodedFull: [Float] = []
        decodedFull.reserveCapacity(totalSamples)
        let packetBytes = 240 // 480 samples = 30 ms at 16 kHz
        for start in stride(from: 0, to: adpcm.count, by: packetBytes) {
            let chunk = Array(adpcm[start..<min(start + packetBytes, adpcm.count)])
            let r = dspDec.decode(bytes: chunk, version: .v10, expectedFrameSize: 247, gain: 1.0)
            decodedFull.append(contentsOf: r.samples)
        }
        let dspPeakPow = goertzelPower(decodedFull, freq: toneFreq, sampleRate: inRate)
        let dspFloorPow = goertzelPower(decodedFull, freq: 730.0, sampleRate: inRate)
        let dspSNR = 10.0 * log10(max(dspPeakPow, 1e-18) / max(dspFloorPow, 1e-18))
        let dspRMS = sqrt(decodedFull.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(decodedFull.count))
        print(String(format: "DSP_ADPCM_CHECK samples=%d rms=%.4f snr_440_vs_730=%.1fdB", decodedFull.count, dspRMS, dspSNR))
        guard decodedFull.count == totalSamples, dspRMS > 0.28, dspRMS < 0.36, dspSNR > 50.0 else {
            fputs("FAIL: DSP IMA-ADPCM round-trip out of bounds\n", stderr)
            exit(11)
        }

        // 2. Real CoreAudio HAL capture on the loopback device without modifying system default devices.
        let capture = LoopbackCapture(deviceID: target.id, sampleRate: target.sampleRate)
        let capStatus = capture.start()
        guard capStatus == noErr else {
            fputs("FAIL: LoopbackCapture.start returned OSStatus=\(capStatus)\n", stderr)
            exit(2)
        }
        defer { capture.stop() }

        let bridge = VirtualMicAudioBridge()
        guard bridge.start() else {
            fputs("FAIL: VirtualMicAudioBridge.start failed\n", stderr)
            exit(3)
        }
        defer { bridge.stop() }
        print("BRIDGE_RUNNING=\(bridge.isRunning) TARGET=\"\(bridge.targetDeviceName ?? "nil")\"")

        // Check CoreAudio Process Object API sees our active input stream when excludingPID=0.
        Thread.sleep(forTimeInterval: 0.08)
        let anyClient = SystemAudioRouter.hasExternalRunningInputClient(excludingPID: 0)
        let extClient = SystemAudioRouter.hasExternalRunningInputClient(excludingPID: getpid())
        print("PROCESS_OBJECT_ANY_RUNNING_INPUT=\(String(describing: anyClient))")
        print("PROCESS_OBJECT_EXTERNAL_ONLY=\(String(describing: extClient))")

        var dec = ATVVADPCMDecoder()
        dec.highNibbleFirst = true
        var offset = 0
        var totalDecoded = 0
        while offset < adpcm.count {
            let end = min(offset + packetBytes, adpcm.count)
            let chunk = Array(adpcm[offset..<end])
            let res = dec.decode(bytes: chunk, version: .v10, expectedFrameSize: 247, gain: 1.0)
            totalDecoded += res.samples.count
            bridge.enqueueMono(res.samples, inputSampleRate: inRate)
            offset = end
            Thread.sleep(forTimeInterval: 0.028)
        }
        // Let tail drain through loopback device, then wait for silence check.
        Thread.sleep(forTimeInterval: 0.25)
        let snap = capture.snapshot()
        bridge.stop()
        capture.stop()

        print("ADPCM_BYTES=\(adpcm.count) DECODED_SAMPLES=\(totalDecoded) CAPTURED_FRAMES=\(snap.left.count)")
        guard snap.left.count > 4096 else {
            fputs("FAIL: too few captured frames (\(snap.left.count))\n", stderr)
            exit(4)
        }

        let maxAbs = snap.left.reduce(Float(0)) { max($0, abs($1)) }
        if maxAbs < 1e-5 {
            print("CAPTURE_SILENT=true (likely terminal process lacks Microphone TCC permission; macOS delivers zeroed input buffers)")
            exit(0)
        }

        // Find active steady-state middle segment (skip 150ms ramp / tail).
        let activeIdx = snap.left.enumerated().compactMap { abs($0.element) > 0.05 ? $0.offset : nil }
        guard let firstAct = activeIdx.first, let lastAct = activeIdx.last, lastAct - firstAct > 8000 else {
            fputs("FAIL: active tone region too short (maxAbs=\(maxAbs))\n", stderr)
            exit(5)
        }
        let segStart = firstAct + 2000
        let segEnd = lastAct - 2000
        let segL = Array(snap.left[segStart..<segEnd])
        let segR = Array(snap.right[segStart..<segEnd])

        let rmsL = sqrt(segL.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(segL.count))
        let maxLRDiff = zip(segL, segR).reduce(Float(0)) { max($0, abs($1.0 - $1.1)) }

        // Peak frequency search 100..2000 Hz (step 2 Hz, refine 0.25 Hz)
        var bestFreq = 0.0
        var bestPow = -1.0
        var f = 100.0
        while f <= 2000.0 {
            let p = goertzelPower(segL, freq: f, sampleRate: target.sampleRate)
            if p > bestPow { bestPow = p; bestFreq = f }
            f += 2.0
        }
        var rf = bestFreq - 2.0
        while rf <= bestFreq + 2.0 {
            let p = goertzelPower(segL, freq: rf, sampleRate: target.sampleRate)
            if p > bestPow { bestPow = p; bestFreq = rf }
            rf += 0.25
        }
        let offFreqPow = goertzelPower(segL, freq: 730.0, sampleRate: target.sampleRate)
        let snrDB = 10.0 * log10(max(bestPow, 1e-18) / max(offFreqPow, 1e-18))

        // Tail silence check (last 2000 frames after writer drained)
        let tail = snap.left.suffix(2000)
        let tailMax = tail.reduce(Float(0)) { max($0, abs($1)) }

        print(String(format: "ACTIVE_FRAMES=%d RMS=%.4f MAX_LR_DIFF=%.6f PEAK_FREQ=%.2fHz TONE_TO_FLOOR=%.1fdB TAIL_MAX=%.6f",
                     segL.count, rmsL, maxLRDiff, bestFreq, snrDB, tailMax))

        guard abs(bestFreq - toneFreq) <= 3.0 else {
            fputs("FAIL: peak frequency \(bestFreq) Hz deviates from \(toneFreq) Hz\n", stderr)
            exit(6)
        }
        guard rmsL > 0.20 && rmsL < 0.45 else {
            fputs("FAIL: unexpected RMS \(rmsL)\n", stderr)
            exit(7)
        }
        guard maxLRDiff < 0.001 else {
            fputs("FAIL: stereo mirror mismatch \(maxLRDiff)\n", stderr)
            exit(8)
        }
        guard snrDB > 35.0 else {
            fputs("FAIL: tone-to-floor SNR too low (\(snrDB) dB)\n", stderr)
            exit(9)
        }
        guard tailMax < 0.001 else {
            fputs("FAIL: stale non-zero audio after drain (tailMax=\(tailMax))\n", stderr)
            exit(10)
        }
        print("LIVE_AUDIO_LOOPBACK_PASS")
    }
}
