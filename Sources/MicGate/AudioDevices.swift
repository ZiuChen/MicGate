import Foundation
import CoreAudio
import AudioToolbox

struct AudioDeviceInfo: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputChannels: Int
    let outputChannels: Int
    let nominalSampleRate: Double

    var isBlackHole: Bool {
        name.localizedCaseInsensitiveContains("blackhole") || uid.localizedCaseInsensitiveContains("blackhole")
    }
}

enum AudioDevices {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    static func all() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        var readSize = size
        let status = ids.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return kAudio_ParamError }
            return AudioObjectGetPropertyData(system, &address, 0, nil, &readSize, base)
        }
        guard status == noErr else { return [] }

        return ids.compactMap(info(for:)).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func inputCandidates() -> [AudioDeviceInfo] {
        all().filter { $0.inputChannels > 0 && !$0.isBlackHole }
    }

    static func defaultInputDeviceID() -> AudioDeviceID? {
        defaultDeviceID(kAudioHardwarePropertyDefaultInputDevice)
    }

    static func defaultOutputDeviceID() -> AudioDeviceID? {
        defaultDeviceID(kAudioHardwarePropertyDefaultOutputDevice)
    }

    static func blackHole2ch() -> AudioDeviceInfo? {
        all().first {
            $0.outputChannels > 0 && ($0.name.caseInsensitiveCompare("BlackHole 2ch") == .orderedSame
                || $0.name.localizedCaseInsensitiveContains("blackhole 2ch"))
        }
    }

    static func device(uid: String) -> AudioDeviceInfo? {
        all().first { $0.uid == uid }
    }

    static func name(for id: AudioDeviceID) -> String {
        info(for: id)?.name ?? "id \(id)"
    }

    static func streamFormat(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamFormat,
                                                 mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &format)
        return status == noErr ? format : nil
    }

    private static func defaultDeviceID(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &id) { pointer in
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, pointer)
        }
        return status == noErr && id != 0 ? id : nil
    }

    private static func info(for id: AudioDeviceID) -> AudioDeviceInfo? {
        let name = getCF(id, kAudioObjectPropertyName) as? String ?? "Unknown device"
        let uid = getCF(id, kAudioDevicePropertyDeviceUID) as? String ?? ""
        return AudioDeviceInfo(id: id,
                               uid: uid,
                               name: name,
                               inputChannels: channelCount(id: id, scope: kAudioObjectPropertyScopeInput),
                               outputChannels: channelCount(id: id, scope: kAudioObjectPropertyScopeOutput),
                               nominalSampleRate: nominalSampleRate(id: id))
    }

    private static func getCF(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> CFTypeRef? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFTypeRef>?
        var size = UInt32(MemoryLayout<Unmanaged<CFTypeRef>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue()
    }

    private static func channelCount(id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size),
                                                   alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func nominalSampleRate(id: AudioDeviceID) -> Double {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &rate)
        return status == noErr ? rate : 0
    }
}
