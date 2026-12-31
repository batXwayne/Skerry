import AppKit
import Combine
import ServiceManagement
import SwiftUI

private final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Allow sitting on top of the menu bar instead of being pushed below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class IslandHostingView: NSHostingView<IslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the window: placement, click-through, and the settings menu.
@MainActor
final class IslandController: NSObject {
    private let model: IslandModel
    private let panel: IslandPanel
    private var monitors: [Any] = []
    private var bag = Set<AnyCancellable>()

    private let space = MenuBarSpace()
    private static let canvas = CGSize(width: 900, height: 300)

    init(model: IslandModel) {
        self.model = model
        panel = IslandPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = true
        panel.ignoresMouseEvents = true

        let host = IslandHostingView(rootView: IslandView(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host

        model.showMenu = { [weak self] in self?.popUpMenu() }
        place()
        panel.orderFrontRegardless()

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.place() }.store(in: &bag)
        // The island changes size on its own (alerts, timers), so recheck the pointer.
        model.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.trackPointer() }.store(in: &bag)
        installMonitors()
        #if DEBUG
        if SelfTest.isRunning { runSelfTest(); return }
        #endif
        space.onChange = { [weak self] in self?.place() }
        space.start()
        // In full screen the island is hidden, so macOS should show its own display.
        model.levels.canDisplay = { [weak self] in self?.panel.occlusionState.contains(.visible) == true }
        model.levels.start()
    }

    #if DEBUG
    /// Stands in for the measured menu bar during the self-test.
    private var testRoom: (left: CGFloat, right: CGFloat)?

    private func runSelfTest() {
        SelfTest.runIfRequested(model: model, panel: panel) { [weak self] in
            self?.simulatedNotchWidth = 190      // a 14-inch MacBook Pro is about this wide
            self?.testRoom = $0
            self?.place()
        }
    }
    #endif

    // MARK: Placement

    /// Used by the Notch style on displays that don't have one.
    var simulatedNotchWidth: CGFloat = 120

    private func place() {
        // Prefer the built-in notched display, otherwise the one that owns the menu bar.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        let hasNotch = screen.safeAreaInsets.top > 0

        var metrics = IslandMetrics()
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY - 1
        metrics.barHeight = hasNotch ? screen.safeAreaInsets.top : (menuBar > 15 ? menuBar : NSStatusBar.system.thickness)
        metrics.attached = model.style == .notch || (model.style == .automatic && hasNotch)
        if hasNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            metrics.notchWidth = right.minX - left.maxX
        } else if metrics.attached {
            metrics.notchWidth = simulatedNotchWidth
        }
        // A floating pill would be hidden behind a real notch.
        if hasNotch { metrics.attached = true }
        if let inset = space.iconsInset { metrics.rightRoom = screen.frame.width / 2 - inset }
        if let end = space.menusEnd, screen.frame.minX...screen.frame.maxX ~= end { metrics.leftRoom = screen.frame.midX - end }
        #if DEBUG
        if let testRoom { (metrics.leftRoom, metrics.rightRoom) = testRoom }
        #endif
        if model.metrics != metrics { model.metrics = metrics }

        panel.setFrame(NSRect(x: screen.frame.midX - Self.canvas.width / 2,
                              y: screen.frame.maxY - Self.canvas.height,
                              width: Self.canvas.width, height: Self.canvas.height), display: true)
    }

    // MARK: Pointer

    private var islandRect: NSRect {
        let layout = model.layout, size = layout.size
        // One extra point so the very top edge of the screen counts.
        return NSRect(x: panel.frame.midX + layout.offset - size.width / 2,
                      y: panel.frame.maxY - model.metrics.topInset - size.height,
                      width: size.width, height: size.height + model.metrics.topInset + 1)
    }

    private var bubbleRect: NSRect? {
        guard let offset = model.layout.bubbleOffset else { return nil }
        let island = islandRect
        return NSRect(x: panel.frame.midX + offset - model.bubbleSize / 2, y: island.minY, width: model.bubbleSize, height: island.height)
    }

    private func trackPointer() {
        let point = NSEvent.mouseLocation
        let overIsland = islandRect.contains(point)
        let inside = overIsland || bubbleRect?.contains(point) == true
        // The window is larger than the island; everything outside it must stay clickable.
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        let hovering = overIsland && !model.expanded
        if model.hovering != hovering { model.hovering = hovering }
    }

    private func installMonitors() {
        func add(_ monitor: Any?) { if let monitor { monitors.append(monitor) } }

        add(NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        })
        add(NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            MainActor.assumeIsolated { self?.trackPointer() }
            return event
        })
        add(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            #if DEBUG
            if SelfTest.isRunning { return }     // real clicks would derail the test
            #endif
            MainActor.assumeIsolated { self?.model.collapse() }
        })
        add(NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.popUpMenu() }
            return nil
        })
    }

    // MARK: Menu

    private func popUpMenu() {
        let menu = NSMenu()
        let styles = NSMenu()
        for style in IslandStyle.allCases {
            let item = NSMenuItem(title: style.title, action: #selector(pickStyle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = style.rawValue
            item.state = model.style == style ? .on : .off
            styles.addItem(item)
        }
        // On a notched display there is only one sensible style.
        if !NSScreen.screens.contains(where: { $0.safeAreaInsets.top > 0 }) {
            let parent = NSMenuItem(title: "Style", action: nil, keyEquivalent: "")
            parent.submenu = styles
            menu.addItem(parent)
        }
        let levels = NSMenuItem(title: "Volume & Brightness in Island", action: #selector(toggleLevels), keyEquivalent: "")
        levels.target = self
        levels.state = model.levels.isRunning ? .on : .off
        menu.addItem(levels)
        let login = NSMenuItem(title: "Open at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Skerry", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func pickStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let style = IslandStyle(rawValue: raw) else { return }
        model.style = style
        place()
    }

    @objc private func toggleLevels() { model.levels.toggle() }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}
