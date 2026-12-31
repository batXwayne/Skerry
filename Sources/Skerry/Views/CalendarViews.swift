import AppKit
import SwiftUI

struct CalendarPage: View {
    @ObservedObject var calendar: CalendarService
    let collapse: () -> Void

    var body: some View {
        switch calendar.access {
        case .notAsked:
            message("Your Next Event", "See what's coming up and join calls.", "Connect", calendar.requestAccess)
        case .denied:
            message("No Calendar Access", "Allow Skerry in Privacy settings.", "Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            }
        case .granted:
            if let next = calendar.upcoming.first {
                TimelineView(.periodic(from: .now, by: 10)) { timeline in
                    VStack(alignment: .leading, spacing: 12) {
                        main(next, timeline.date)
                        if calendar.upcoming.count > 1 { later(calendar.upcoming[1]) }
                    }
                }
                .padding(.top, 4)
            } else {
                message("All Clear", "No events coming up.", nil) {}
            }
        }
    }

    private func main(_ event: CalendarEvent, _ now: Date) -> some View {
        HStack(spacing: 11) {
            Capsule().fill(event.color).frame(width: 4, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title).font(.system(size: 14, weight: .semibold))
                (Text(event.countdown(at: now)).foregroundStyle(event.color) + Text("  ·  \(times(event))"))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if let link = event.link {
                Button {
                    NSWorkspace.shared.open(link)
                    collapse()
                } label: {
                    Label("Join", systemImage: "video.fill").font(.system(size: 12, weight: .semibold)).fixedSize()
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(.green.opacity(0.28)))
                        .foregroundStyle(.green)
                }
                .buttonStyle(PressStyle())
                .help(link.host ?? "")
            }
        }
    }

    private func later(_ event: CalendarEvent) -> some View {
        HStack(spacing: 11) {
            Capsule().fill(event.color.opacity(0.6)).frame(width: 4, height: 14)
            Text(event.title).lineLimit(1)
            Spacer(minLength: 8)
            Text(day(event) + event.start.formatted(date: .omitted, time: .shortened)).fixedSize()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
    }

    private func times(_ event: CalendarEvent) -> String {
        day(event) + (event.start..<max(event.start, event.end)).formatted(.interval.hour().minute())
    }

    private func day(_ event: CalendarEvent) -> String {
        Calendar.current.isDateInTomorrow(event.start) ? "Tomorrow " : ""
    }

    private func message(_ title: String, _ detail: String, _ button: String?, _ action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if let button { PillButton(title: button, action: action) }
        }
        .padding(.top, 8)
    }
}

struct EventCountdown: View {
    let event: CalendarEvent
    var short = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { timeline in
            let text = event.countdown(at: timeline.date)
            Text(short ? text.filter(\.isNumber).isEmpty ? "!" : text.filter(\.isNumber) : text)
        }
    }
}

struct LevelBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.white.opacity(0.22))
                .overlay(alignment: .leading) { Rectangle().fill(.white).frame(width: geometry.size.width * value) }
                .clipShape(Capsule())
        }
        .frame(height: 6)
        .animation(.spring(response: 0.25, dampingFraction: 0.9), value: value)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
    }
}

extension LevelService.Kind {
    func symbol(_ value: Double) -> String {
        if self == .brightness { return value < 0.5 ? "sun.min.fill" : "sun.max.fill" }
        return value <= 0 ? "speaker.slash.fill" : (value < 0.34 ? "speaker.wave.1.fill" : (value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
    }
}
