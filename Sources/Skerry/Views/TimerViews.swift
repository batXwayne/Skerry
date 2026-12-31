import SwiftUI

struct Countdown: View {
    @ObservedObject var timer: TimerService

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
            // Round up, so a fresh 5-minute timer reads 5:00 and hits 0:00 when it rings.
            Text(timer.remaining(at: timeline.date).rounded(.up).clock)
        }
    }
}

struct TimerRing: View {
    @ObservedObject var timer: TimerService
    let lineWidth: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            Circle().stroke(.orange.opacity(0.3), lineWidth: lineWidth)
                .overlay(Circle()
                    .trim(from: 0, to: timer.duration > 0 ? timer.remaining(at: timeline.date) / timer.duration : 0)
                    .stroke(.orange, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90)))
        }
    }
}

struct TimerPage: View {
    @ObservedObject var timer: TimerService
    let collapse: () -> Void

    var body: some View {
        if timer.phase == .idle { setup } else { active }
    }

    private var setup: some View {
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                round("minus", .white.opacity(0.16), .white, "Less time") { timer.minutes = max(1, timer.minutes - 1) }
                Text(TimeInterval(timer.minutes * 60).clock)
                    .font(.system(size: 34, weight: .light).monospacedDigit())
                    .contentTransition(.numericText(value: Double(timer.minutes)))
                    .animation(.snappy, value: timer.minutes)
                    .frame(minWidth: 116)
                round("plus", .white.opacity(0.16), .white, "More time") { timer.minutes = min(600, timer.minutes + 1) }
                Spacer(minLength: 0)
                round("play.fill", .orange.opacity(0.3), .orange, "Start timer") {
                    timer.start(TimeInterval(timer.minutes * 60))
                    collapse()
                }
            }
            HStack(spacing: 6) {
                ForEach([1, 5, 10, 15, 25, 60], id: \.self) { value in
                    Button { timer.minutes = value } label: {
                        Text("\(value)m").font(.system(size: 11, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 24)
                            .background(Capsule().fill(.white.opacity(timer.minutes == value ? 0.28 : 0.12)))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("\(value) minutes")
                }
            }
        }
    }

    private var active: some View {
        HStack(spacing: 12) {
            if timer.phase == .finished {
                round("arrow.clockwise", .orange.opacity(0.3), .orange, "Repeat timer") {
                    timer.start(timer.duration)
                    collapse()
                }
            } else {
                round(isPaused ? "play.fill" : "pause.fill", .orange.opacity(0.3), .orange,
                      isPaused ? "Resume" : "Pause", timer.togglePause)
            }
            round("xmark", .white.opacity(0.2), .white, timer.phase == .finished ? "Stop" : "Cancel timer") {
                timer.cancel()
                collapse()
            }
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(timer.phase == .finished ? "Timer Done" : (isPaused ? "Paused" : "Timer"))
                    .font(.system(size: 13, weight: .medium))
                Countdown(timer: timer).font(.system(size: 36, weight: .light).monospacedDigit())
            }
            .foregroundStyle(.orange)
        }
        .padding(.top, 4)
    }

    private var isPaused: Bool { if case .paused = timer.phase { true } else { false } }

    private func round(_ symbol: String, _ fill: Color, _ tint: Color, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint).frame(width: 42, height: 42)
                .background(Circle().fill(fill))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}
