import AppKit
import EventKit
import SwiftUI

struct CalendarEvent: Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var link: URL?
    var color: Color

    /// "in 12m", "Now", "in 2h"
    func countdown(at date: Date) -> String {
        let minutes = Int((start.timeIntervalSince(date) / 60).rounded(.up))
        if minutes <= 0 { return "Now" }
        return minutes < 60 ? "in \(minutes)m" : "in \(Int((Double(minutes) / 60).rounded()))h"
    }
}

/// Finds video-call links in an event. Invitations come from other people, so
/// only https links to known meeting services ever get a Join button.
enum MeetingLink {
    private static let services: [(host: String, path: String)] = [
        ("zoom.us", "/j/"), ("zoom.us", "/my/"), ("zoom.us", "/w/"), ("zoom.us", "/wc/"),
        ("meet.google.com", "/"), ("teams.microsoft.com", "/"), ("teams.live.com", "/meet"),
        ("webex.com", "/"), ("facetime.apple.com", "/join"), ("whereby.com", "/"),
        ("app.slack.com", "/huddle"), ("meet.jit.si", "/"),
    ]

    static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, let host = url.host?.lowercased() else { return false }
        return services.contains { service in
            (host == service.host || host.hasSuffix("." + service.host)) && url.path.hasPrefix(service.path) && url.path.count > 1
        }
    }

    static func find(url: URL?, texts: [String?]) -> URL? {
        if let url, isMeeting(url) { return url }
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let url = match.url, isMeeting(url) { return url }
            }
        }
        return nil
    }
}

@MainActor
final class CalendarService: ObservableObject {
    enum Access { case notAsked, granted, denied }

    @Published private(set) var access = Access.notAsked
    /// The next event, and the one after it.
    @Published private(set) var upcoming: [CalendarEvent] = []
    /// Set from ten minutes before an event until shortly after it starts.
    @Published private(set) var imminent: CalendarEvent?
    var onReminder: (CalendarEvent) -> Void = { _ in }

    private let store = EKEventStore()
    private var events: [CalendarEvent] = []
    private var fetched = Date.distantPast
    private var reminded = Set<String>()
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    init() {
        readAccess()
        if access == .granted { begin() }
    }

    func requestAccess() {
        Task {
            _ = try? await store.requestFullAccessToEvents()
            readAccess()
            if access == .granted { begin() }
        }
    }

    private func readAccess() {
        access = switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    private func begin() {
        guard timer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fetch() }
        }
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        fetch()
    }

    private func fetch() {
        let now = Date()
        fetched = now
        let range = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(36 * 3600), calendars: nil)
        events = store.events(matching: range).filter { event in
            !event.isAllDay && event.status != .canceled
                && event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
        }.map { event in
            CalendarEvent(id: "\(event.calendarItemIdentifier)|\(event.startDate.timeIntervalSince1970)",
                          title: event.title?.isEmpty == false ? event.title : "Untitled Event",
                          start: event.startDate, end: event.endDate,
                          link: MeetingLink.find(url: event.url, texts: [event.location, event.notes]),
                          color: Color(nsColor: event.calendar?.color ?? .systemRed))
        }.sorted { $0.start < $1.start }
        update(at: now)
    }

    private func tick() {
        let now = Date()
        if now.timeIntervalSince(fetched) > 600 { fetch() } else { update(at: now) }
    }

    private func update(at now: Date) {
        let live = events.filter { $0.end > now }
        // Once a meeting is well under way, the next one is more useful.
        let first = live.firstIndex { $0.start > now.addingTimeInterval(-600) } ?? live.startIndex
        let next = Array(live[first...].prefix(2))
        if next != upcoming { upcoming = next }
        let soon = live.first { (-120...600).contains($0.start.timeIntervalSince(now)) }
        if soon != imminent { imminent = soon }

        for event in live {
            let wait = event.start.timeIntervalSince(now)
            // Once five minutes before, once when it starts.
            let stage = wait > 0 && wait <= 300 ? "soon" : (wait <= 0 && wait > -60 ? "now" : nil)
            if let stage, reminded.insert(event.id + stage).inserted { onReminder(event) }
        }
    }

    #if DEBUG
    func setSample(_ sample: [CalendarEvent]) {
        timer?.invalidate()
        access = .granted
        events = sample
        fetched = Date()
        update(at: Date())
    }
    #endif
}
