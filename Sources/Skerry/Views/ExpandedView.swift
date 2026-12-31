import SwiftUI

struct ExpandedView: View {
    @ObservedObject var model: IslandModel
    let space: Namespace.ID

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                switch model.page {
                case .music: MusicPage(music: model.music, space: space)
                case .calendar: CalendarPage(calendar: model.calendar, collapse: model.collapse)
                case .timer: TimerPage(timer: model.timer, collapse: model.collapse)
                }
            }
            .transition(.blurReplace)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 20)
    }

    private var header: some View {
        SplitRow(gap: model.metrics.notchWidth) {
            HStack(spacing: 4) {
                tab(.music, "music.note", "Music")
                tab(.calendar, "calendar", "Calendar")
                tab(.timer, "timer", "Timer")
            }
        } trailing: {
            HStack(spacing: 8) {
                if case .level(let kind, let value) = model.alert {
                    Image(systemName: kind.symbol(value)).font(.system(size: 11)).frame(width: 16)
                    LevelBar(value: value).frame(width: 46)
                } else if let power = model.power.state {
                    HStack(spacing: 5) {
                        Text("\(power.percent)%").monospacedDigit()
                        BatteryGlyph(percent: power.percent,
                                     tint: power.pluggedIn ? .green : (power.percent <= 20 ? .red : .white))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Battery \(power.percent) percent")
                }
                Button { model.showMenu() } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 11)).frame(width: 22, height: 22)
                }
                .buttonStyle(PressStyle())
                .foregroundStyle(.secondary)
                .accessibilityLabel("Settings")
            }
        }
        .frame(height: model.headerHeight)
        .background(Color.black.opacity(0.001).onTapGesture { model.collapse() })
    }

    private func tab(_ page: IslandPage, _ symbol: String, _ label: String) -> some View {
        Button { model.page = page } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 20)
                .background(Capsule().fill(.white.opacity(model.page == page ? 0.18 : 0)))
        }
        .buttonStyle(PressStyle())
        .foregroundStyle(model.page == page ? .white : .secondary)
        .accessibilityLabel(label)
        .accessibilityAddTraits(model.page == page ? .isSelected : [])
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
