import AppKit
import AudioToolbox
import CoreAudio

/// Shows volume and brightness in the island instead of the macOS display.
///
/// The only way to do that is to receive the volume and brightness keys before
/// macOS does, which needs Accessibility permission. The tap is limited to those
/// special keys; it never receives ordinary typing. Anything it can't handle is
/// passed on, so macOS behaves as usual.
@MainActor
final class LevelService {
    enum Kind: Equatable { case volume, brightness }

    var onLevel: (_ kind: Kind, _ value: Double) -> Void = { _, _ in }
    /// False while the island can't be seen, such as in full screen.
    var canDisplay: () -> Bool = { true }

    private(set) var isEnabled = UserDefaults.standard.object(forKey: "levels") as? Bool ?? true
    var isTrusted: Bool { AXIsProcessTrusted() }
    var isRunning: Bool { tap != nil }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var timer: Timer?
    private var heldKeys = Set<Int>()

    func start() {
        if isEnabled, !isTrusted, !UserDefaults.standard.bool(forKey: "askedAccessibility") {
            UserDefaults.standard.set(true, forKey: "askedAccessibility")
            askForPermission()
        }
        sync()
        // Notice permission being granted, and let go of the keys at once if it is revoked.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func toggle() {
        if isEnabled && !isTrusted { return askForPermission() }
        isEnabled.toggle()
        UserDefaults.standard.set(isEnabled, forKey: "levels")
        if isEnabled && !isTrusted { askForPermission() }
        sync()
    }

    private func askForPermission() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    // MARK: Key tap

    private func sync() {
        let wanted = isEnabled && isTrusted
        if wanted, tap == nil { install() } else if !wanted, tap != nil { remove() }
    }

    private func install() {
        let systemDefined: UInt32 = 14      // NX_SYSDEFINED: media keys, never letters
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<LevelService>.fromOpaque(context).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { service.receive(type, event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: CGEventMask(1) << systemDefined, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        self.source = source
    }

    private func remove() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        heldKeys = []
    }

    /// Returns true when the key was handled here and macOS should not see it.
    private func receive(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let event = NSEvent(cgEvent: event), event.type == .systemDefined, event.subtype.rawValue == 8 else { return false }
        let key = (event.data1 & 0xFFFF_0000) >> 16
        guard (event.data1 & 0xFF00) >> 8 == 0xA else { return heldKeys.remove(key) != nil }   // key up
        let handled = press(key, event.modifierFlags)
        if handled { heldKeys.insert(key) } else { heldKeys.remove(key) }
        return handled
    }

    func press(_ key: Int, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        // Option alone opens System Settings; with Shift it means quarter steps.
        let fine = modifiers.contains([.option, .shift])
        guard canDisplay(), fine || !modifiers.contains(.option) else { return false }
        switch key {
        case 0: return changeVolume(by: 1, fine: fine)
        case 1: return changeVolume(by: -1, fine: fine)
        case 7: return toggleMute()
        case 2: return changeBrightness(by: 1, fine: fine)
        case 3: return changeBrightness(by: -1, fine: fine)
        default: return false
        }
    }

    /// Moves to the next of 16 steps (or 64), like the macOS keys.
    nonisolated static func step(_ value: Double, by direction: Double, fine: Bool) -> Double {
        let steps = fine ? 64.0 : 16.0
        return min(1, max(0, ((value * steps).rounded() + direction) / steps))
    }

    // MARK: Volume

    private func changeVolume(by direction: Double, fine: Bool) -> Bool {
        guard let device = Self.outputDevice, let current: Float32 = Self.read(device, Self.volume, 0) else { return false }
        let value = Self.step(Double(current), by: direction, fine: fine)
        guard Self.write(device, Self.volume, Float32(value)) else { return false }
        if direction > 0 { _ = Self.write(device, kAudioDevicePropertyMute, UInt32(0)) }
        let muted = Self.read(device, kAudioDevicePropertyMute, UInt32(0)) == 1
        onLevel(.volume, muted ? 0 : value)
        return true
    }

    private func toggleMute() -> Bool {
        guard let device = Self.outputDevice, let muted = Self.read(device, kAudioDevicePropertyMute, UInt32(0)),
              Self.write(device, kAudioDevicePropertyMute, UInt32(muted == 0 ? 1 : 0)) else { return false }
        onLevel(.volume, muted == 0 ? 0 : Double(Self.read(device, Self.volume, Float32(0)) ?? 0))
        return true
    }

    private static let volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    private static var outputDevice: AudioObjectID? {
        CoreAudioProperty.uint32(CoreAudioProperty.system, kAudioHardwarePropertyDefaultOutputDevice)
    }

    private static func output(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = output(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private static func write<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector, _ new: T) -> Bool {
        var address = output(selector), value = new, settable: DarwinBoolean = false
        guard AudioObjectHasProperty(device, &address),
              AudioObjectIsPropertySettable(device, &address, &settable) == noErr, settable.boolValue else { return false }
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    #if DEBUG
    /// Writes the current values back, so nothing audible or visible changes.
    static func canControl() -> (volume: Bool, brightness: Bool) {
        var volumeWorks = false, brightnessWorks = false
        if let device = outputDevice, let now = read(device, volume, Float32(0)) { volumeWorks = write(device, volume, now) }
        var level: Float = 0
        if let api = brightness, let display = builtInDisplay, api.get(display, &level) == 0 { brightnessWorks = api.set(display, level) == 0 }
        return (volumeWorks, brightnessWorks)
    }
    #endif

    // MARK: Brightness

    // There is no public API for the built-in display's brightness.
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let brightness: (get: GetBrightness, set: SetBrightness)? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let get = dlsym(library, "DisplayServicesGetBrightness"),
              let set = dlsym(library, "DisplayServicesSetBrightness") else { return nil }
        return (unsafeBitCast(get, to: GetBrightness.self), unsafeBitCast(set, to: SetBrightness.self))
    }()

    private static var builtInDisplay: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    private func changeBrightness(by direction: Double, fine: Bool) -> Bool {
        var current: Float = 0
        guard let api = Self.brightness, let display = Self.builtInDisplay, api.get(display, &current) == 0 else { return false }
        let value = Self.step(Double(current), by: direction, fine: fine)
        guard api.set(display, Float(value)) == 0 else { return false }
        onLevel(.brightness, value)
        return true
    }
}
