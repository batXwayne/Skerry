import AppKit
import SwiftUI

struct MusicPage: View {
    @ObservedObject var music: MusicService
    let space: Namespace.ID

    var body: some View {
        if let track = music.track { player(track) } else { empty }
    }

    private func player(_ track: Track) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button { track.player.open() } label: {
                    Artwork(music: music, radius: 11)
                        .matchedGeometryEffect(id: "artwork", in: space)
                        .frame(width: 54, height: 54)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Open \(track.player.name)")
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 14, weight: .semibold))
                    Text(track.artist.isEmpty ? track.album : track.artist)
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Waveform(playing: music.isPlaying, color: music.tint).frame(width: 26, height: 22)
            }
            if music.needsPermission {
                permission(track.player)
            } else {
                Scrubber(music: music, duration: track.duration)
                HStack(spacing: 34) {
                    control("backward.fill", 18, "Previous", music.previous)
                    control(music.isPlaying ? "pause.fill" : "play.fill", 26, music.isPlaying ? "Pause" : "Play", music.playPause)
                    control("forward.fill", 18, "Next", music.next)
                }
            }
        }
    }

    private func control(_ symbol: String, _ size: CGFloat, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 40, height: 34)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private func permission(_ player: Player) -> some View {
        HStack {
            Text("Allow Skerry to control \(player.name) for artwork and playback buttons.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            PillButton(title: "Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        }
        .padding(.top, 8)
    }

    private var empty: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Nothing Playing").font(.system(size: 14, weight: .semibold))
                Text("Start a song to see it here.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(Player.allCases.filter { $0.appURL != nil }, id: \.self) { player in
                PillButton(title: player.name) { player.open() }
            }
        }
        .padding(.top, 12)
    }
}

struct PillButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).fixedSize()
                .padding(.horizontal, 12).frame(height: 28)
                .background(Capsule().fill(.white.opacity(0.16)))
        }
        .buttonStyle(PressStyle())
    }
}

struct Artwork: View {
    @ObservedObject var music: MusicService
    let radius: CGFloat

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let image = music.artwork {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    LinearGradient(colors: [Color(white: 0.34), Color(white: 0.2)], startPoint: .top, endPoint: .bottom)
                        .overlay(Image(systemName: "music.note")
                            .font(.system(size: geometry.size.width * 0.45, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.7)))
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
}

struct Scrubber: View {
    @ObservedObject var music: MusicService
    let duration: TimeInterval
    private var dragged: Double? { music.scrubbing }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let position = dragged.map { $0 * duration } ?? music.position(at: timeline.date)
            HStack(spacing: 10) {
                Text(position.clock).frame(width: 40, alignment: .leading)
                bar(duration > 0 ? position / duration : 0)
                Text("-" + (duration - position).clock).frame(width: 40, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .frame(height: 16)
    }

    private func bar(_ fraction: Double) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            Capsule().fill(.white.opacity(0.22))
                .overlay(alignment: .leading) {
                    Rectangle().fill(.white.opacity(0.9)).frame(width: width * fraction)
                }
                .clipShape(Capsule())
                .frame(height: dragged == nil ? 6 : 9)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { music.scrubbing = min(1, max(0, $0.location.x / width)) }
                    .onEnded { _ in
                        if let dragged { music.seek(to: dragged * duration) }
                        music.scrubbing = nil
                    })
                .animation(.spring(response: 0.3), value: dragged == nil)
        }
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Int(fraction * 100)) percent")
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 10 : -10
            music.seek(to: min(duration, max(0, music.position(at: Date()) + step)))
        }
    }
}

/// The bouncing bars. Core Animation runs them in the window server, so a song
/// playing all day costs the app almost no CPU.
struct Waveform: NSViewRepresentable {
    let playing: Bool
    let color: Color

    func makeNSView(context: Context) -> WaveformView { WaveformView() }
    func updateNSView(_ view: WaveformView, context: Context) {
        view.color = NSColor(color).cgColor
        view.playing = playing
    }
}

final class WaveformView: NSView {
    private let bars = (0..<5).map { _ in CALayer() }
    private static let peaks: [CGFloat] = [0.55, 0.85, 1, 0.75, 0.5]

    var color: CGColor = .white { didSet { bars.forEach { $0.backgroundColor = color } } }
    var playing = false { didSet { if playing != oldValue { restart() } } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        bars.forEach { layer?.addSublayer($0) }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        restart()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restart()
    }

    // Clicks belong to the island underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func restart() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let slot = bounds.width / CGFloat(bars.count)
        let width = slot * 0.6
        for (index, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            bar.cornerRadius = width / 2
            bar.position = CGPoint(x: slot * (CGFloat(index) + 0.5), y: bounds.midY)
            bar.bounds = CGRect(x: 0, y: 0, width: width, height: width)
            guard playing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { continue }
            let peak = bounds.height * Self.peaks[index]
            let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
            animation.values = [0.35, 1, 0.5, 0.8, 0.25, 0.9, 0.35].map { max(width, peak * $0) }
            animation.duration = 1.1 + Double(index) * 0.17
            animation.timeOffset = Double(index) * 0.31
            animation.repeatCount = .infinity
            animation.calculationMode = .cubic
            bar.add(animation, forKey: "bounce")
        }
        CATransaction.commit()
    }
}
