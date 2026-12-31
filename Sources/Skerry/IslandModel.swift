import AppKit
import Combine
import SwiftUI

/// How the island is drawn. `automatic` follows the hardware.
enum IslandStyle: String, CaseIterable {
    case automatic, pill, notch

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .pill: "Floating Pill"
        case .notch: "Notch"
        }
    }
}

/// Screen-dependent measurements.
struct IslandMetrics: Equatable {
    var attached = false            // true: grows out of the notch / top edge
    var barHeight: CGFloat = 30
    var notchWidth: CGFloat = 0     // space nothing may be drawn in
    /// Free menu bar on each side of the screen's centre.
    var leftRoom: CGFloat = .infinity
    var rightRoom: CGFloat = .infinity

    var topInset: CGFloat { attached ? 0 : 3 }
    var compactHeight: CGFloat { attached ? barHeight : max(20, barHeight - 6) }
}

/// Short-lived messages that briefly widen the pill.
enum IslandAlert: Equatable {
    case charging(Int), unplugged(Int), lowBattery(Int)
    case audioDevice(name: String, symbol: String)
    case unlocked
    case event(CalendarEvent)
    case level(LevelService.Kind, Double)

    var duration: Double {
        switch self {
        case .level: 1.6
        case .event: 7
        default: 2.8
        }
    }
}

enum IslandPage: Equatable { case music, calendar, timer }

@MainActor
final class IslandModel: ObservableObject {
    static let motion = Animation.spring(response: 0.42, dampingFraction: 0.76)

    let music = MusicService()
    let timer = TimerService()
    let power = PowerService()
    let privacy = PrivacyService()
    let calendar = CalendarService()
    let levels = LevelService()
    private let audio = AudioDeviceService()

    @Published private(set) var expanded = false
    @Published private(set) var alert: IslandAlert?
    @Published var page: IslandPage = .music
    @Published var hovering = false
    @Published var metrics = IslandMetrics()
    @Published var style = IslandStyle(rawValue: UserDefaults.standard.string(forKey: "style") ?? "") ?? .automatic {
        didSet { UserDefaults.standard.set(style.rawValue, forKey: "style") }
    }

    var showMenu: () -> Void = {}

    private var bag = Set<AnyCancellable>()
    private var alertTask: Task<Void, Never>?
    private var unlockObserver: NSObjectProtocol?

    init() {
        for change in [music.objectWillChange, timer.objectWillChange, power.objectWillChange, privacy.objectWillChange, calendar.objectWillChange] {
            change.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)
        }
        power.onAlert = { [weak self] in self?.show($0) }
        audio.onConnect = { [weak self] name, symbol in self?.show(.audioDevice(name: name, symbol: symbol)) }
        calendar.onReminder = { [weak self] in self?.show(.event($0)) }
        levels.onLevel = { [weak self] in self?.show(.level($0, $1)) }
        timer.onFinish = { [weak self] in self?.expand(.timer) }
        unlockObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.show(.unlocked) } }
    }

    // MARK: Actions

    func expand(_ target: IslandPage? = nil) {
        if let target {
            page = target
        } else if timer.phase == .finished {
            page = .timer
        } else if case .event = alert {
            page = .calendar
        } else if let activity = activities.first {
            page = activity.page
        }
        dismissAlert()
        expanded = true
        music.refresh()
    }

    func collapse() {
        guard expanded else { return }
        if timer.phase == .finished { timer.cancel() }
        expanded = false
    }

    func show(_ new: IslandAlert) {
        // An open island only makes room for volume and brightness, in its header.
        if expanded { guard case .level = new else { return } }
        alert = new
        alertTask?.cancel()
        alertTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(new.duration))
            guard !Task.isCancelled else { return }
            self?.alert = nil
        }
    }

    private func dismissAlert() {
        alertTask?.cancel()
        alert = nil
    }

    // MARK: Layout

    enum Activity: Equatable { case music, timer, event }

    /// What is going on, most important first. The first fills the pill and the
    /// second gets its own bubble.
    var activities: [Activity] {
        var list: [Activity] = []
        if music.isActive { list.append(.music) }
        if timer.isActive { list.append(.timer) }
        if calendar.imminent != nil { list.append(.event) }
        return list
    }

    var bubble: Activity? {
        guard !expanded, alert == nil else { return nil }
        return activities.dropFirst().first
    }
    var bubbleSize: CGFloat { metrics.attached ? metrics.barHeight - 6 : metrics.compactHeight }

    var layout: IslandLayout {
        if expanded { return IslandLayout(size: CGSize(width: expandedWidth, height: headerHeight + bodyHeight)) }

        // `side` is the space needed on each side of a notch.
        var width: CGFloat, minimum: CGFloat, side: CGFloat
        switch alert {
        case .unlocked: (width, minimum, side) = (132, 110, 95)
        case .level: (width, minimum, side) = (190, 100, 104)
        case .some: (width, minimum, side) = (236, 150, 115)
        case nil:
            switch activities.first {
            case .music: (width, minimum, side) = (158, 62, 38)
            case .timer: (width, minimum, side) = (124, 90, 62)
            case .event: (width, minimum, side) = (112, 90, 62)
            case nil: (width, minimum, side) = (88, 40, metrics.attached && privacy.isActive ? 26 : 0)
            }
            if privacy.isActive, !activities.isEmpty { width += 16; minimum += 16; side += 16 }
        }
        var height = metrics.compactHeight
        if hovering {
            width += 8
            side += 4
            height += metrics.attached ? 3 : 2
        }
        let bubbleSize = bubble == nil ? nil : bubbleSize
        if metrics.attached {
            return .notch(metrics.notchWidth, side: side, height: height, bubble: bubbleSize, rightRoom: metrics.rightRoom)
        }
        return .pill(width: width, minimum: minimum, height: height, bubble: bubbleSize,
                     leftRoom: metrics.leftRoom, rightRoom: metrics.rightRoom)
    }

    /// Wide enough that the header's buttons and battery clear a real notch.
    private var expandedWidth: CGFloat { max(372, metrics.notchWidth + 256) }

    private var bodyHeight: CGFloat {
        switch page {
        case .music: music.track == nil ? 68 : 142
        case .timer: timer.phase == .idle ? 98 : 66
        case .calendar: calendar.access == .granted && calendar.upcoming.count > 1 ? 90 : 64
        }
    }

    var headerHeight: CGFloat { metrics.attached ? max(metrics.barHeight, 32) : 40 }
}

extension IslandModel.Activity {
    var page: IslandPage {
        switch self {
        case .music: .music
        case .timer: .timer
        case .event: .calendar
        }
    }
}
