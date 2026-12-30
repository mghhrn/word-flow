import CoreAudio
import Foundation

public struct Microphone: Identifiable, Hashable, Sendable {
    public let id: String  // Core Audio's stable device UID
    public let name: String
}

/// Small typed wrappers around the Core Audio property calls the app needs.
enum AudioDevices {
    static func address(
        _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func read<T>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        return status == noErr ? value : nil
    }

    static func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func readIDs(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func hasInput(_ device: AudioDeviceID) -> Bool {
        !readIDs(device, address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)).isEmpty
    }

    static func isAlive(_ device: AudioDeviceID) -> Bool {
        (read(device, address(kAudioDevicePropertyDeviceIsAlive), UInt32(0)) ?? 0) != 0
    }

    static var defaultInput: AudioDeviceID? {
        guard let id = read(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultInputDevice), AudioDeviceID(0)),
              id != kAudioObjectUnknown, hasInput(id) else { return nil }
        return id
    }

    static var inputs: [AudioDeviceID] {
        readIDs(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDevices)).filter { device in
            hasInput(device) && (read(device, address(kAudioDevicePropertyIsHidden), UInt32(0)) ?? 0) == 0
        }
    }

    /// The chosen microphone if it is connected, otherwise the system's.
    static func input(preferring uid: String?) -> AudioDeviceID? {
        if let uid, let match = inputs.first(where: { readString($0, kAudioDevicePropertyDeviceUID) == uid }), isAlive(match) {
            return match
        }
        return defaultInput
    }

    static func inputFormat(_ device: AudioDeviceID) -> AudioStreamBasicDescription? {
        guard let stream = readIDs(device, address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)).first else { return nil }
        return read(stream, address(kAudioStreamPropertyVirtualFormat), AudioStreamBasicDescription())
    }
}

public extension Microphone {
    static var connected: [Microphone] {
        AudioDevices.inputs.compactMap { device in
            guard let uid = AudioDevices.readString(device, kAudioDevicePropertyDeviceUID),
                  let name = AudioDevices.readString(device, kAudioObjectPropertyName) else { return nil }
            return Microphone(id: uid, name: name)
        }
    }
}
