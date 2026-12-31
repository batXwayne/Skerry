import SwiftUI

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @Namespace private var space

    var body: some View {
        let layout = model.layout, size = layout.size
        let metrics = model.metrics
        let shape = IslandShape(attached: metrics.attached,
                                radius: model.expanded ? (metrics.attached ? 26 : 34) : (metrics.attached ? 10 : size.height / 2),
                                flare: model.expanded ? 12 : 6)
        ZStack(alignment: .top) {
            if let activity = model.bubble, let offset = layout.bubbleOffset {
                bubble(activity)
                    .offset(x: offset, y: metrics.attached ? 3 : 0)
                    .transition(.offset(x: -40).combined(with: .scale(scale: 0.4)).combined(with: .opacity))
            }
            content(leftOnly: layout.leftOnly)
                .frame(width: size.width, height: size.height)
                .background(shape.fill(.black))
                .clipShape(shape)
                .overlay(shape.stroke(.white.opacity(metrics.attached ? 0 : 0.1), lineWidth: 0.5))
                .shadow(color: .black.opacity(model.expanded ? 0.45 : 0), radius: 16, y: 8)
                .contentShape(shape)
                .onTapGesture { if !model.expanded { model.expand() } }
                .offset(x: layout.offset)
        }
        .padding(.top, metrics.topInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(IslandModel.motion, value: layout)
        .animation(IslandModel.motion, value: model.expanded)
        .animation(IslandModel.motion, value: model.alert)
        .animation(IslandModel.motion, value: model.page)
        .animation(IslandModel.motion, value: model.bubble)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private func content(leftOnly: Bool) -> some View {
        if model.expanded {
            ExpandedView(model: model, space: space).transition(.blurReplace)
        } else if let alert = model.alert {
            AlertRow(alert: alert, gap: model.metrics.notchWidth, leftOnly: leftOnly).transition(.blurReplace)
        } else {
            CompactView(model: model, space: space, leftOnly: leftOnly).transition(.blurReplace)
        }
    }

    private func bubble(_ activity: IslandModel.Activity) -> some View {
        Group {
            if activity == .timer {
                TimerRing(timer: model.timer, lineWidth: 2.5).padding(4)
            } else if let event = model.calendar.imminent {
                EventCountdown(event: event, short: true)
                    .font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(event.color)
            }
        }
            .frame(width: model.bubbleSize, height: model.bubbleSize)
            .background(Circle().fill(.black))
            .overlay(Circle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            .contentShape(Circle())
            .onTapGesture { model.expand(activity.page) }
            .accessibilityLabel(activity == .timer ? "Timer" : "Next event")
    }
}

/// Leading and trailing content with the notch kept clear between them.
struct SplitRow<Leading: View, Trailing: View>: View {
    let gap: CGFloat
    var leftOnly = false
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        if leftOnly {
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 0)
                trailing.layoutPriority(1)
            }
            .padding(.trailing, gap)
        } else if gap > 0 {
            HStack(spacing: 0) {
                leading.frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: gap)
                trailing.frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 0)
                trailing.layoutPriority(1)
            }
        }
    }
}

struct CompactView: View {
    @ObservedObject var model: IslandModel
    let space: Namespace.ID
    let leftOnly: Bool

    var body: some View {
        let activity = model.activities.first
        SplitRow(gap: model.metrics.notchWidth, leftOnly: leftOnly) {
            if activity == .music {
                Artwork(music: model.music, radius: 5)
                    .matchedGeometryEffect(id: "artwork", in: space)
                    .frame(width: 18, height: 18)
            } else if activity == .timer {
                Image(systemName: "timer").font(.system(size: 13, weight: .semibold)).foregroundStyle(.orange)
            } else if activity == .event, let event = model.calendar.imminent {
                Image(systemName: "calendar").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(event.color)
            }
        } trailing: {
            HStack(spacing: 7) {
                if activity == .music {
                    Waveform(playing: model.music.isPlaying, color: model.music.tint).frame(width: 18, height: 14)
                } else if activity == .timer {
                    Countdown(timer: model.timer)
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                } else if activity == .event, let event = model.calendar.imminent {
                    EventCountdown(event: event)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(event.color)
                }
                if model.privacy.camera { dot(.green, "Camera in use") }
                if model.privacy.microphone { dot(.orange, "Microphone in use") }
            }
            .fixedSize()
        }
        .padding(.horizontal, model.metrics.attached ? 10 : 9)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Dynamic Island")
        .accessibilityAction { model.expand() }
    }

    private func dot(_ color: Color, _ label: String) -> some View {
        Circle().fill(color).frame(width: 6, height: 6).accessibilityLabel(label)
    }
}

struct AlertRow: View {
    let alert: IslandAlert
    let gap: CGFloat
    let leftOnly: Bool

    var body: some View {
        SplitRow(gap: gap, leftOnly: leftOnly) {
            HStack(spacing: 6) {
                Image(systemName: symbol).foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 16, alignment: .leading)
                if !title.isEmpty { Text(title).lineLimit(1).truncationMode(.tail) }
            }
        } trailing: {
            if case .level(_, let value) = alert {
                LevelBar(value: value).frame(minWidth: 50, maxWidth: gap > 0 ? 76 : 128)
            } else if case .event(let event) = alert {
                EventCountdown(event: event).foregroundStyle(tint).monospacedDigit().fixedSize()
            } else if let percent {
                HStack(spacing: 5) {
                    Text("\(percent)%").foregroundStyle(tint).monospacedDigit()
                    BatteryGlyph(percent: percent, tint: tint)
                }
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 12)
    }

    private var symbol: String {
        switch alert {
        case .charging: "bolt.fill"
        case .unplugged: "powerplug.fill"
        case .lowBattery: "exclamationmark.triangle.fill"
        case .audioDevice(_, let symbol): symbol
        case .unlocked: "lock.open.fill"
        case .event: "calendar"
        case .level(let kind, let value): kind.symbol(value)
        }
    }

    private var title: String {
        switch alert {
        case .charging: "Charging"
        case .unplugged: "On Battery"
        case .lowBattery: "Low Battery"
        case .audioDevice(let name, _): name
        case .unlocked: "Unlocked"
        case .event(let event): event.title
        case .level: ""
        }
    }

    private var percent: Int? {
        switch alert {
        case .charging(let p), .unplugged(let p), .lowBattery(let p): p
        default: nil
        }
    }

    private var tint: Color {
        switch alert {
        case .charging: .green
        case .lowBattery: .red
        case .event(let event): event.color
        default: .white
        }
    }
}

struct BatteryGlyph: View {
    let percent: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 1) {
            RoundedRectangle(cornerRadius: 3.5)
                .stroke(.white.opacity(0.4), lineWidth: 1)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(tint)
                        .frame(width: max(2, 18 * CGFloat(percent) / 100)).padding(2)
                }
                .frame(width: 22, height: 11)
            Capsule().fill(.white.opacity(0.4)).frame(width: 1.5, height: 4)
        }
        .accessibilityHidden(true)
    }
}
