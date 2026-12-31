import AppKit

@MainActor
final class TimerService: ObservableObject {
    enum Phase: Equatable {
        case idle
        case running(end: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    @Published private(set) var phase = Phase.idle
    @Published var minutes = UserDefaults.standard.object(forKey: "timerMinutes") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(minutes, forKey: "timerMinutes") }
    }
    private(set) var duration: TimeInterval = 0
    var onFinish: () -> Void = {}
    var isSilent = false

    private var ticker: Timer?
    private var ringing: Task<Void, Never>?

    var isActive: Bool { phase != .idle }

    func remaining(at date: Date) -> TimeInterval {
        switch phase {
        case .idle, .finished: 0
        case .running(let end): max(0, end.timeIntervalSince(date))
        case .paused(let remaining): remaining
        }
    }

    func start(_ seconds: TimeInterval) {
        stopRinging()
        duration = seconds
        run(for: seconds)
    }

    func togglePause() {
        switch phase {
        case .running:
            ticker?.invalidate()
            phase = .paused(remaining: remaining(at: Date()))
        case .paused(let remaining): run(for: remaining)
        default: break
        }
    }

    func cancel() {
        ticker?.invalidate()
        stopRinging()
        phase = .idle
    }

    private func run(for seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        phase = .running(end: end)
        ticker?.invalidate()
        // A fire date, not a countdown, so it is still right after the Mac sleeps.
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func finish() {
        phase = .finished
        onFinish()
        ringing = Task { [weak self] in
            for _ in 0..<20 {
                if self?.isSilent == false { NSSound(named: "Glass")?.play() }
                try? await Task.sleep(for: .seconds(1.5))
                if Task.isCancelled { return }
            }
        }
    }

    private func stopRinging() {
        ringing?.cancel()
        ringing = nil
    }
}

extension TimeInterval {
    /// 65 → "1:05", 3700 → "1:01:40"
    var clock: String {
        let total = Int(self)
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
