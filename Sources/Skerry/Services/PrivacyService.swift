import CoreAudio
import CoreMediaIO
import Foundation

/// The orange (microphone) and green (camera) dots. Only reads whether a device
/// is in use; it never opens one, so no permission is involved.
@MainActor
final class PrivacyService: ObservableObject {
    @Published private(set) var microphone = false
    @Published private(set) var camera = false
    var isActive: Bool { microphone || camera }

    private var watchedProcesses = Set<AudioObjectID>()
    private var watchedCameras = Set<CMIOObjectID>()

    init() {
        CoreAudioProperty.listen(CoreAudioProperty.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in
            self?.updateMicrophone()
        }
        updateMicrophone()

        var address = Self.cmio(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        CMIOObjectAddPropertyListenerBlock(CMIOObjectID(kCMIOObjectSystemObject), &address, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.updateCamera() }
        }
        updateCamera()
    }

    private func updateMicrophone() {
        let processes = CoreAudioProperty.objects(CoreAudioProperty.system, kAudioHardwarePropertyProcessObjectList)
        watchedProcesses.formIntersection(processes)
        for process in processes where watchedProcesses.insert(process).inserted {
            CoreAudioProperty.listen(process, kAudioProcessPropertyIsRunningInput) { [weak self] in self?.updateMicrophone() }
        }
        let active = processes.contains { process in
            guard CoreAudioProperty.uint32(process, kAudioProcessPropertyIsRunningInput) == 1 else { return false }
            // "Hey Siri" listens permanently; macOS doesn't show a dot for it either.
            let id = CoreAudioProperty.string(process, kAudioProcessPropertyBundleID) ?? ""
            return !id.lowercased().contains("corespeech")
        }
        if active != microphone { microphone = active }
    }

    private func updateCamera() {
        var address = Self.cmio(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        var size: UInt32 = 0, used: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        if size > 0 { CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) }

        watchedCameras.formIntersection(devices)
        var running = Self.cmio(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var active = false
        for device in devices {
            if watchedCameras.insert(device).inserted {
                CMIOObjectAddPropertyListenerBlock(device, &running, .main) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.updateCamera() }
                }
            }
            var value: UInt32 = 0
            if CMIOObjectGetPropertyData(device, &running, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value) == noErr {
                active = active || value != 0
            }
        }
        if active != camera { camera = active }
    }

    private static func cmio(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector,
                                  mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
    }
}
