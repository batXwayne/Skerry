import Foundation
import IOKit.ps

@MainActor
final class PowerService: ObservableObject {
    struct State: Equatable { var percent: Int; var pluggedIn: Bool }

    @Published private(set) var state: State?      // nil on Macs without a battery
    var onAlert: (IslandAlert) -> Void = { _ in }

    init() {
        state = Self.read()
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let service = Unmanaged<PowerService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.update() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private func update() {
        guard let new = Self.read(), new != state else { return }
        let old = state
        state = new
        guard let old else { return }
        if new.pluggedIn != old.pluggedIn {
            onAlert(new.pluggedIn ? .charging(new.percent) : .unplugged(new.percent))
        } else if !new.pluggedIn, [20, 10, 5].contains(where: { old.percent > $0 && new.percent <= $0 }) {
            onAlert(.lowBattery(new.percent))
        }
    }

    private static func read() -> State? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Int,
                  let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return State(percent: current * 100 / max,
                         pluggedIn: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }
}
