import CoreAudio
import Foundation

struct MicrophoneDevice: Sendable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isBuiltIn: Bool
    let isBluetooth: Bool
    let isRunning: Bool
}

/// Device IDs can change after reconnecting. Persist UIDs, resolve IDs at use.
enum MicrophoneDevices {
    /// An idle Bluetooth endpoint can remain the default while another device
    /// owns the headset. Automatic must not open it just to test availability.
    static func automaticInput(in devices: [MicrophoneDevice], defaultID: AudioDeviceID)
        -> MicrophoneDevice?
    {
        guard let preferred = devices.first(where: { $0.id == defaultID }) else {
            return devices.first(where: \.isBuiltIn)
        }
        if preferred.isBluetooth && !preferred.isRunning,
            let builtIn = devices.first(where: \.isBuiltIn)
        {
            return builtIn
        }
        return preferred
    }
    static func defaultRouteSignature() -> [AudioDeviceID]? {
        var route: [AudioDeviceID] = []
        for selector in [
            kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDefaultOutputDevice,
        ] {
            var property = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var id = AudioDeviceID(kAudioObjectUnknown),
                size = UInt32(MemoryLayout<AudioDeviceID>.size)
            guard
                AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &id) == noErr
            else { return nil }
            route.append(id)
        }
        return route
    }

    static func available() -> [MicrophoneDevice] {
        var property = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard
            ids.withUnsafeMutableBytes({
                AudioObjectGetPropertyData(system, &property, 0, nil, &size, $0.baseAddress!)
            }) == noErr
        else { return [] }
        return ids.compactMap { id in
            var streams = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &streamSize) == noErr,
                streamSize > 0
            else { return nil }
            func text(_ selector: AudioObjectPropertySelector) -> String? {
                var address = AudioObjectPropertyAddress(
                    mSelector: selector,
                    mScope: kAudioObjectPropertyScopeGlobal,
                    mElement: kAudioObjectPropertyElementMain)
                var value: Unmanaged<CFString>?
                var bytes = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
                guard AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &value) == noErr,
                    let value
                else { return nil }
                return value.takeRetainedValue() as String
            }
            guard let uid = text(kAudioDevicePropertyDeviceUID),
                let name = text(kAudioObjectPropertyName),
                !name.hasPrefix("CADefaultDeviceAggregate-")
            else { return nil }
            var hidden: UInt32 = 0
            var hiddenBytes = UInt32(MemoryLayout<UInt32>.size)
            var visibility = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyIsHidden,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if AudioObjectGetPropertyData(id, &visibility, 0, nil, &hiddenBytes, &hidden) == noErr,
                hidden != 0
            {
                return nil
            }
            var transport: UInt32 = 0
            var bytes = UInt32(MemoryLayout<UInt32>.size)
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyTransportType,
                mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            _ = AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &transport)
            var running: UInt32 = 1
            address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
            bytes = UInt32(MemoryLayout<UInt32>.size)
            _ = AudioObjectGetPropertyData(id, &address, 0, nil, &bytes, &running)
            return MicrophoneDevice(
                id: id, uid: uid, name: name,
                isBuiltIn: transport == kAudioDeviceTransportTypeBuiltIn,
                isBluetooth: transport == kAudioDeviceTransportTypeBluetooth
                    || transport == kAudioDeviceTransportTypeBluetoothLE,
                isRunning: running != 0)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
