#if DEBUG
import AppKit

/// `SKERRY_SELFTEST=<folder> .build/debug/Skerry` walks the island through its
/// states, clicks it with synthetic events, and saves a picture of each step.
/// Compiled into debug builds only.
@MainActor
enum SelfTest {
    typealias Room = (left: CGFloat, right: CGFloat)
    private static let open: Room = (.infinity, .infinity)
    nonisolated static var isRunning: Bool { ProcessInfo.processInfo.environment["SKERRY_SELFTEST"] != nil }

    static func runIfRequested(model: IslandModel, panel: NSPanel, place: @escaping (Room) -> Void) {
        guard let folder = ProcessInfo.processInfo.environment["SKERRY_SELFTEST"] else { return }
        // SKERRY_STYLE limits the run to one style, so both can run side by side.
        let only = ProcessInfo.processInfo.environment["SKERRY_STYLE"].flatMap(IslandStyle.init)
        let savedStyle = model.style, savedMinutes = model.timer.minutes
        model.timer.isSilent = true
        Task {
            checkRules()
            if only != .notch {
                let space = MenuBarSpace()
                space.start()
                try? await Task.sleep(for: .seconds(1.5))
                print("      icons start", space.iconsInset ?? -1, "pt from the right edge")
                check("finds the menu bar icons", space.iconsInset != nil)
                let control = LevelService.canControl()
                check("volume can be set", control.volume)
                check("brightness can be set", control.brightness)
            }
            for style in only.map({ [$0] }) ?? [IslandStyle.pill, .notch] {
                model.style = style
                place(open)
                await run(model, panel, place, folder + "/" + style.rawValue)
            }
            model.style = savedStyle
            model.timer.minutes = savedMinutes
            exit(failures == 0 ? 0 : 1)
        }
    }

    private static var failures = 0

    private static func check(_ name: String, _ passed: Bool) {
        if !passed { failures += 1 }
        print(passed ? "ok   " : "FAIL ", name)
    }

    private static func run(_ model: IslandModel, _ panel: NSPanel, _ place: (Room) -> Void, _ prefix: String) async {
        print("--", (prefix as NSString).lastPathComponent)
        let mid = panel.frame.width / 2, top = panel.frame.height
        func settle(_ seconds: Double = 0.65) async { try? await Task.sleep(for: .seconds(seconds)) }
        func click(_ x: CGFloat, _ yFromTop: CGFloat) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: mid + x, y: top - yFromTop), modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    panel.sendEvent(event)
                }
                try? await Task.sleep(for: .milliseconds(60))
            }
            await settle()
        }
        func shot(_ name: String) { snapshot(panel, to: "\(prefix)-\(name).png") }

        await settle()
        shot("01-idle")
        await click(0, 12)
        check("click opens the island", model.expanded)
        shot("02-empty")
        if !NSRect(x: panel.frame.minX, y: panel.frame.minY, width: panel.frame.width, height: panel.frame.height).contains(NSEvent.mouseLocation) {
            check("clicks elsewhere pass through", panel.ignoresMouseEvents)
        }
        model.collapse()
        await settle()

        DistributedNotificationCenter.default().postNotificationName(
            Player.spotify.notification, object: nil,
            userInfo: ["SelfTest": getpid(), "Player State": "Playing", "Name": "Midnight Test Drive (Extended Version)", "Artist": "The Placeholders",
                       "Album": "Sample", "Duration": 214_000, "Playback Position": 73.5], deliverImmediately: true)
        await settle(1.2)
        check("broadcast starts music", model.music.isActive && model.music.isPlaying)
        check("position is read", abs(model.music.position(at: Date()) - 74.7) < 1.5)
        shot("03-music")
        model.music.setSampleArtwork()
        await settle()
        shot("04-music-art")
        check("waveform is moving", bars(in: panel.contentView).contains { $0.presentation().map { $0.bounds.height > 4 } ?? false })
        await click(0, 12)
        check("click opens the music page", model.expanded && model.page == .music)
        shot("05-music-open")
        let header = model.metrics.topInset + model.headerHeight
        await click(0, header + 54 + 10 + 8)
        check("clicking the scrubber seeks to the middle", abs(model.music.position(at: Date()) - 108) < 4)
        await click(0, header + 54 + 10 + 16 + 10 + 17)
        check("pause button pauses", !model.music.isPlaying)
        shot("06-music-paused")
        await click(0, header + 54 + 10 + 16 + 10 + 17)
        check("play button resumes", model.music.isPlaying)
        model.page = .timer
        await settle()
        shot("07-timer-setup")
        model.timer.start(300)
        model.collapse()
        await settle()
        check("second activity gets a bubble", model.bubble == .timer)
        shot("08-bubble")
        await click(model.layout.bubbleOffset ?? 0, 14)
        check("bubble opens the timer", model.expanded && model.page == .timer)
        shot("09-timer-open")
        model.show(.level(.volume, 0.5))
        await settle()
        shot("09b-level-while-open")
        model.collapse()

        // Icons 19pt right of centre, as on a crowded menu bar.
        place((.infinity, 19))
        await settle(1.6)       // let the volume display go away
        check("crowded bar: bubble is still there", model.bubble == .timer)
        let layout = model.layout
        let right = max(layout.offset + layout.size.width / 2, layout.bubbleOffset.map { $0 + model.bubbleSize / 2 } ?? -999)
        check("crowded bar: icons stay clear", right <= max(15, model.metrics.notchWidth / 2))
        shot("09c-crowded-bubble")
        await click(layout.offset, 12)
        check("crowded bar: moved island still opens", model.expanded)
        model.collapse()
        place((60, 19))
        await settle()
        shot("09d-crowded-both-sides")
        place(open)

        DistributedNotificationCenter.default().postNotificationName(
            Player.spotify.notification, object: nil, userInfo: ["SelfTest": getpid(), "Player State": "Stopped"], deliverImmediately: true)
        await settle(1.2)
        check("stop clears music", !model.music.isActive)
        shot("10-timer")
        model.timer.start(1)
        await settle(1.9)
        check("finished timer opens itself", model.expanded && model.timer.phase == .finished)
        shot("11-timer-done")
        model.collapse()
        check("dismissing stops the alarm", model.timer.phase == .idle)
        await settle()
        for (index, alert) in [IslandAlert.charging(64), .lowBattery(10), .audioDevice(name: "Sam’s AirPods Pro", symbol: "airpods.pro"), .unlocked,
                                       .level(.volume, 0.7), .level(.brightness, 0.3), .event(sampleEvents[0])].enumerated() {
            model.show(alert)
            await settle()
            shot("12-alert\(index)")
        }
        model.show(.level(.volume, 0))
        await settle(2)
        check("alerts go away", model.alert == nil)

        model.calendar.setSample(sampleEvents)
        await settle()
        check("reminder appears five minutes before", { if case .event = model.alert { true } else { false } }())
        await click(0, 12)
        check("clicking the reminder opens the calendar", model.page == .calendar)
        shot("13-calendar")
        model.collapse()
        await settle()
        check("event waits in the pill", model.activities == [.event])
        shot("14-event")
        model.calendar.setSample([])
        model.expand(.calendar)
        await settle()
        check("empty calendar stays open", model.expanded)
        shot("15-calendar-empty")
        model.collapse()
    }

    private static let sampleEvents: [CalendarEvent] = [
        CalendarEvent(id: "a", title: "Design review with the team", start: Date().addingTimeInterval(290), end: Date().addingTimeInterval(2090),
                      link: URL(string: "https://meet.google.com/abc-defg-hij"), color: .blue),
        CalendarEvent(id: "b", title: "Lunch", start: Date().addingTimeInterval(7200), end: Date().addingTimeInterval(9000), link: nil, color: .pink),
    ]

    /// Logic that doesn't need a window.
    private static func checkRules() {
        func meeting(_ text: String) -> Bool { MeetingLink.find(url: nil, texts: [text]) != nil }
        check("finds meeting links", meeting("Join: https://us02web.zoom.us/j/123?pwd=x thanks") && meeting("https://meet.google.com/abc-defg-hij")
              && meeting("<https://teams.microsoft.com/l/meetup-join/19%3a>"))
        check("rejects look-alike links", !meeting("https://zoom.us.example.com/j/1") && !meeting("https://notzoom.us/j/1")
              && !meeting("http://zoom.us/j/1") && !meeting("https://zoom.us@example.com/j/1") && !meeting("https://example.com"))
        check("volume steps like macOS", LevelService.step(0.5, by: 1, fine: false) == 0.5625 && LevelService.step(0.98, by: 1, fine: false) == 1
              && LevelService.step(0.01, by: -1, fine: false) == 0 && LevelService.step(0.5, by: -1, fine: true) == 0.484375)
        let pill = IslandLayout.pill(width: 158, minimum: 62, height: 24, bubble: nil, leftRoom: .infinity, rightRoom: 39)
        check("pill slides left at full width", pill.size.width == 158 && pill.offset + 79 == 35)
        let tight = IslandLayout.pill(width: 158, minimum: 62, height: 24, bubble: nil, leftRoom: 80, rightRoom: 39)
        check("pill shrinks between menus and icons", tight.size.width == 111 && tight.offset - 55.5 == -76)
        let free = IslandLayout.pill(width: 158, minimum: 62, height: 24, bubble: 24, leftRoom: .infinity, rightRoom: .infinity)
        check("pill stays centred when there is room", free.offset == 0 && free.size.width == 158)
    }

    private static func bars(in view: NSView?) -> [CALayer] {
        guard let view else { return [] }
        if view is WaveformView { return view.layer?.sublayers ?? [] }
        return view.subviews.flatMap { bars(in: $0) }
    }

    private static func snapshot(_ panel: NSPanel, to path: String) {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size, flipped: false) { rect in
            NSGradient(starting: .systemTeal, ending: .systemIndigo)?.draw(in: rect, angle: -60)
            NSColor.white.withAlphaComponent(0.55).setFill()
            NSRect(x: 0, y: rect.maxY - 30, width: rect.width, height: 30).fill(using: .sourceOver)
            return rep.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}
#endif
