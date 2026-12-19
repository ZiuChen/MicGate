import Foundation
import CoreAudio
import AudioToolbox

enum AudioRouterError: LocalizedError {
    case audioDevice(OSStatus, String)
    case invalidFormat(String)

    var errorDescription: String? {
        switch self {
        case .audioDevice(let status, let stage):
            return "CoreAudio 失败（\(stage)，状态 \(status)）"
        case .invalidFormat(let detail):
            return "音频格式不支持：\(detail)"
        }
    }
}

private final class AudioGateState {
    private let lock = NSLock()
    private var open = false

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return open
    }

    func setOpen(_ value: Bool) {
        lock.lock()
        open = value
        lock.unlock()
    }
}

private final class GainState {
    var value: Float = 0
}

/// A small, lock-protected stereo ring buffer shared by the two real-time
/// CoreAudio callbacks. Capacity is capped at 100 ms so that clock drift cannot
/// build up a long latency tail; excess input is dropped oldest-first.
private final class StereoRingBuffer {
    private let capacityFrames: Int
    private let storage: UnsafeMutablePointer<Float>
    private let lock = NSLock()
    private var readIndex = 0
    private var writeIndex = 0
    private var count = 0

    init(capacityFrames: Int) {
        self.capacityFrames = capacityFrames
        storage = UnsafeMutablePointer<Float>.allocate(capacity: capacityFrames * 2)
        storage.initialize(repeating: 0, count: capacityFrames * 2)
    }

    deinit {
        storage.deinitialize(count: capacityFrames * 2)
        storage.deallocate()
    }

    func clear() {
        lock.lock()
        readIndex = 0
        writeIndex = 0
        count = 0
        lock.unlock()
    }

    func push(interleaved samples: UnsafePointer<Float>, channels: Int, frames: Int) {
        guard channels > 0, frames > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        for frame in 0..<frames {
            let left = samples[frame * channels]
            let right = channels > 1 ? samples[frame * channels + 1] : left
            storage[writeIndex * 2] = left
            storage[writeIndex * 2 + 1] = right
            writeIndex = (writeIndex + 1) % capacityFrames
            if count == capacityFrames {
                readIndex = (readIndex + 1) % capacityFrames
            } else {
                count += 1
            }
        }
    }

    func read(into destination: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let available = min(frames, count)
        for frame in 0..<available {
            destination[frame * 2] = storage[readIndex * 2]
            destination[frame * 2 + 1] = storage[readIndex * 2 + 1]
            readIndex = (readIndex + 1) % capacityFrames
        }
        count -= available
        return available
    }
}

/// Routes a 48 kHz microphone to BlackHole 2ch using two independent CoreAudio
/// device I/O procs.  AVAudioEngine on current macOS shares one IO AudioUnit
/// between inputNode and outputNode, so it cannot use a microphone and BlackHole
/// as separate devices (setting CurrentDevice returns -10851).  Two device-level
/// procs avoid that limitation.
final class AudioRouter {
    private let log = AppLog.shared
    private let gate = AudioGateState()
    private let ring = StereoRingBuffer(capacityFrames: 4_800) // 100 ms at 48 kHz

    private var inputDeviceID: AudioDeviceID = 0
    private var outputDeviceID: AudioDeviceID = 0
    private var inputProc: AudioDeviceIOProcID?
    private var outputProc: AudioDeviceIOProcID?
    private var inputIsRunning = false

    private(set) var isRunning = false
    private(set) var routeSummary = ""

    deinit { stop() }

    func start(input: AudioDeviceInfo, blackHole: AudioDeviceInfo) throws {
        stop()

        guard input.nominalSampleRate == 48_000, blackHole.nominalSampleRate == 48_000 else {
            throw AudioRouterError.invalidFormat("需要麦克风和 BlackHole 都是 48 kHz")
        }
        guard let inputFormat = AudioDevices.streamFormat(deviceID: input.id, scope: kAudioObjectPropertyScopeInput) else {
            throw AudioRouterError.invalidFormat("读不到麦克风 \(input.name) 的流格式")
        }
        guard let outputFormat = AudioDevices.streamFormat(deviceID: blackHole.id, scope: kAudioObjectPropertyScopeOutput) else {
            throw AudioRouterError.invalidFormat("读不到 BlackHole 2ch 的流格式")
        }

        guard inputFormat.mFormatID == kAudioFormatLinearPCM,
              (inputFormat.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
              (inputFormat.mFormatFlags & kAudioFormatFlagIsPacked) != 0,
              (inputFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0,
              inputFormat.mBitsPerChannel == 32,
              inputFormat.mChannelsPerFrame > 0 else {
            throw AudioRouterError.invalidFormat("麦克风必须是打包的 Float32 PCM（当前 \(inputFormat)")
        }
        guard outputFormat.mFormatID == kAudioFormatLinearPCM,
              (outputFormat.mFormatFlags & kAudioFormatFlagIsFloat) != 0,
              (outputFormat.mFormatFlags & kAudioFormatFlagIsPacked) != 0,
              (outputFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0,
              outputFormat.mBitsPerChannel == 32,
              outputFormat.mChannelsPerFrame == 2 else {
            throw AudioRouterError.invalidFormat("BlackHole 输出必须是 2 声道 Float32 PCM（当前 \(outputFormat)")
        }

        let inputChannels = Int(inputFormat.mChannelsPerFrame)
        let inputBytesPerFrame = Int(inputFormat.mBytesPerFrame)
        let outputBytesPerFrame = Int(outputFormat.mBytesPerFrame)
        inputDeviceID = input.id
        outputDeviceID = blackHole.id

        var newInputProc: AudioDeviceIOProcID?
        let inputStatus = AudioDeviceCreateIOProcIDWithBlock(&newInputProc, input.id, nil) { [gate, ring] _, inInputData, _, _, _ in
            guard gate.isOpen else { return }
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard list.count == 1, let data = list[0].mData else { return }
            let frames = Int(list[0].mDataByteSize) / inputBytesPerFrame
            guard frames > 0 else { return }
            ring.push(interleaved: data.assumingMemoryBound(to: Float.self), channels: inputChannels, frames: frames)
        }
        guard inputStatus == noErr, let newInputProc else {
            throw AudioRouterError.audioDevice(inputStatus, "创建麦克风 IOProc")
        }
        inputProc = newInputProc

        let gainState = GainState()
        let fadePerFrame: Float = 1.0 / (0.020 * 48_000) // 20 ms ramp
        let outputStatus = AudioDeviceCreateIOProcIDWithBlock(&self.outputProc, blackHole.id, nil) { [gate, ring, gainState, fadePerFrame, outputBytesPerFrame] _, _, _, outOutputData, _ in
            let list = UnsafeMutableAudioBufferListPointer(outOutputData)
            guard list.count == 1, let data = list[0].mData else { return }
            let frames = Int(list[0].mDataByteSize) / outputBytesPerFrame
            guard frames > 0 else { return }

            let destination = data.assumingMemoryBound(to: Float.self)
            let copied = ring.read(into: destination, frames: frames)
            if copied < frames {
                let start = copied * 2
                destination.advanced(by: start).update(repeating: 0, count: (frames - copied) * 2)
            }

            let target: Float = gate.isOpen ? 1.0 : 0.0
            var gain = gainState.value
            for frame in 0..<frames {
                if gain < target {
                    gain = min(target, gain + fadePerFrame)
                } else if gain > target {
                    gain = max(target, gain - fadePerFrame)
                }
                if gain != 1.0 {
                    destination[frame * 2] *= gain
                    destination[frame * 2 + 1] *= gain
                }
            }
            gainState.value = gain
        }
        guard outputStatus == noErr, self.outputProc != nil else {
            stop()
            throw AudioRouterError.audioDevice(outputStatus, "创建 BlackHole 输出 IOProc")
        }

        let startOutput = AudioDeviceStart(blackHole.id, self.outputProc)
        guard startOutput == noErr else {
            stop()
            throw AudioRouterError.audioDevice(startOutput, "启动 BlackHole 输出")
        }

        isRunning = true
        routeSummary = "输入 \(input.name) [\(inputChannels)ch \(Int(inputFormat.mSampleRate))Hz] → BlackHole 2ch [2ch \(Int(outputFormat.mSampleRate))Hz]"
        log.write("AudioRouter started (2 device IOProcs): \(routeSummary)")
    }

    func stop() {
        gate.setOpen(false)
        ring.clear()

        if inputIsRunning, let inputProc {
            _ = AudioDeviceStop(inputDeviceID, inputProc)
            inputIsRunning = false
        }
        if let inputProc {
            AudioDeviceDestroyIOProcID(inputDeviceID, inputProc)
            self.inputProc = nil
        }
        if let outputProc {
            _ = AudioDeviceStop(outputDeviceID, outputProc)
            AudioDeviceDestroyIOProcID(outputDeviceID, outputProc)
            self.outputProc = nil
        }
        isRunning = false
        routeSummary = ""
    }

    /// Open or close the gate.  Opening also starts microphone capture; closing
    /// stops the microphone IOProc so the system microphone indicator goes off.
    @discardableResult
    func setGate(open: Bool) -> Bool {
        guard isRunning else { return false }
        if open == gate.isOpen { return true }

        if open {
            guard let inputProc else { return false }
            ring.clear()
            gate.setOpen(true)
            if !inputIsRunning {
                let status = AudioDeviceStart(inputDeviceID, inputProc)
                guard status == noErr else {
                    gate.setOpen(false)
                    log.write("AudioDeviceStart microphone failed: \(status)")
                    return false
                }
                inputIsRunning = true
            }
        } else {
            gate.setOpen(false)
            ring.clear()
            if inputIsRunning, let inputProc {
                _ = AudioDeviceStop(inputDeviceID, inputProc)
                inputIsRunning = false
            }
        }
        return true
    }
}
