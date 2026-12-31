import AppKit

/// Finds the free stretch of menu bar between the current app's menus and the
/// status icons, so the island can stay inside it.
///
/// macOS doesn't tell apps where other icons are. Instead Skerry adds its own
/// empty status item, which macOS places left of all the others, and reads where
/// it ended up.
@MainActor
final class MenuBarSpace {
    /// Distance from the right edge of the screen to the leftmost icon.
    private(set) var iconsInset: CGFloat?
    /// Where the current app's last menu ends. Needs Accessibility permission.
    private(set) var menusEnd: CGFloat?
    var onChange: () -> Void = {}

    private static let markerName = "SkerryMarker"
    private var marker: NSStatusItem?
    private var timer: Timer?
    private var observers: [Any] = []
    private var appsObservation: NSKeyValueObservation?
    private var rebuild: Task<Void, Never>?
    private let queue = DispatchQueue(label: "skerry.menus", qos: .utility)

    func start() {
        placeMarker()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readMarker() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.readMenus()
                // Some apps finish building their menus after they come forward.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.readMenus() }
            }
        })
        // A new app's icon can land left of the marker; a fresh marker goes back to the front.
        appsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, change in
            guard change.kind == .insertion else { return }
            DispatchQueue.main.async { self?.scheduleRebuild() }
        }
        readMenus()
    }

    private func scheduleRebuild() {
        rebuild?.cancel()
        rebuild = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.placeMarker() }
        }
    }

    private func placeMarker() {
        if let marker { NSStatusBar.system.removeStatusItem(marker) }
        UserDefaults.standard.set(100_000, forKey: "NSStatusItem Preferred Position \(Self.markerName)")
        let item = NSStatusBar.system.statusItem(withLength: 0)
        item.autosaveName = Self.markerName
        item.button?.setAccessibilityHidden(true)
        marker = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.readMarker() }
    }

    private func readMarker() {
        guard let frame = marker?.button?.window?.frame,
              // Until it is placed, and while macOS hides it, the frame is meaningless.
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }),
              frame.midY > screen.frame.maxY - 60, frame.minX > screen.frame.minX + 40 else { return }
        let inset = screen.frame.maxX - frame.maxX
        guard inset != iconsInset else { return }
        iconsInset = inset
        onChange()
    }

    func readMenus() {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return updateMenus(nil) }
        let pid = app.processIdentifier
        // Off the main thread: an app that has hung would otherwise hang the island too.
        queue.async { [weak self] in
            let end = Self.menusEnd(of: pid)
            DispatchQueue.main.async { self?.updateMenus(end) }
        }
    }

    private func updateMenus(_ end: CGFloat?) {
        guard end != menusEnd else { return }
        menusEnd = end
        onChange()
    }

    nonisolated private static func menusEnd(of pid: pid_t) -> CGFloat? {
        func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let bar = value(app, kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID(),
              let menus = value(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement], let last = menus.last,
              let position = value(last, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(last, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent), extent.width > 0 else { return nil }
        return point.x + extent.width
    }
}
