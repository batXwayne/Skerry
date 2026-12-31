import CoreAudio
import Foundation

/// Small typed wrappers over the CoreAudio property API.
enum CoreAudioProperty {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector), value: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> [AudioObjectID] {
        var address = address(selector), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ action: @escaping @MainActor () -> Void) {
        var address = address(selector)
        AudioObjectAddPropertyListenerBlock(object, &address, .main) { _, _ in MainActor.assumeIsolated { action() } }
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)
}

/// Announces headphones and speakers when they become the output device.
@MainActor
final class AudioDeviceService {
    var onConnect: (_ name: String, _ symbol: String) -> Void = { _, _ in }
    private var current: UInt32?

    init() {
        current = CoreAudioProperty.uint32(CoreAudioProperty.system, kAudioHardwarePropertyDefaultOutputDevice)
        CoreAudioProperty.listen(CoreAudioProperty.system, kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            self?.changed()
        }
    }

    private func changed() {
        guard let device = CoreAudioProperty.uint32(CoreAudioProperty.system, kAudioHardwarePropertyDefaultOutputDevice),
              device != current else { return }
        current = device
        let transport = CoreAudioProperty.uint32(device, kAudioDevicePropertyTransportType)
        guard transport != kAudioDeviceTransportTypeBuiltIn, transport != kAudioDeviceTransportTypeVirtual,
              transport != kAudioDeviceTransportTypeAggregate,
              let name = CoreAudioProperty.string(device, kAudioObjectPropertyName) else { return }
        let bluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
        onConnect(name, Self.symbol(for: name, bluetooth: bluetooth))
    }

    private static func symbol(for name: String, bluetooth: Bool) -> String {
        if name.contains("AirPods Max") { return "airpods.max" }
        if name.contains("AirPods Pro") { return "airpods.pro" }
        if name.contains("AirPods") { return "airpods" }
        return bluetooth ? "headphones" : "hifispeaker.fill"
    }
}
