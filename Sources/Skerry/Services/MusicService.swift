import AppKit
import CoreImage
import SwiftUI

enum Player: String, CaseIterable {
    case spotify = "com.spotify.client"
    case appleMusic = "com.apple.Music"

    var name: String { self == .spotify ? "Spotify" : "Music" }
    var notification: Notification.Name {
        .init(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }
    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty }
    var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) }
    func open() { if let appURL { NSWorkspace.shared.openApplication(at: appURL, configuration: .init()) } }
}

struct Track: Equatable {
    var player: Player
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    /// Identifies the song, so artwork is only fetched once per track.
    var key: String { "\(player.rawValue)|\(title)|\(artist)|\(album)" }
}

/// Follows Spotify and Apple Music. Playback changes arrive as broadcast
/// notifications; artwork, position and controls go through AppleScript, which
/// is what triggers the one-time "Skerry wants to control…" prompt.
@MainActor
final class MusicService: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage?
    @Published private(set) var tint = Color.white
    @Published private(set) var needsPermission = false
    /// Paused music leaves the compact pill after a while, like on iPhone.
    @Published private(set) var isActive = false

    /// 0…1 while the user drags the scrubber. Kept here because `@State` is a macro
    /// in the macOS 27 SDK and its plugin only ships with full Xcode.
    @Published var scrubbing: Double?

    private var anchorPosition: TimeInterval = 0
    private var anchorDate = Date()
    private var artworkKey: String?
    private var idleTask: Task<Void, Never>?

    init() {
        for player in Player.allCases {
            DistributedNotificationCenter.default().addObserver(
                forName: player.notification, object: nil, queue: .main
            ) { [weak self] note in
                let info = note.userInfo ?? [:]
                MainActor.assumeIsolated { self?.handle(info, from: player) }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let id = app?.bundleIdentifier
            MainActor.assumeIsolated {
                if let self, let id, id == self.track?.player.rawValue { self.clear() }
            }
        }
        refresh()
    }

    // MARK: Playback position

    func position(at date: Date) -> TimeInterval {
        let elapsed = isPlaying ? date.timeIntervalSince(anchorDate) : 0
        return min(max(0, anchorPosition + elapsed), track?.duration ?? 0)
    }

    private func anchor(_ position: TimeInterval) {
        anchorPosition = position
        anchorDate = Date()
    }

    // MARK: Controls

    func playPause() {
        guard let track else { return }
        anchor(position(at: Date()))
        setPlaying(!isPlaying)
        send("playpause", to: track.player)
    }

    func next() { if let track { send("next track", to: track.player) } }
    func previous() { if let track { send("previous track", to: track.player) } }

    func seek(to seconds: TimeInterval) {
        guard let track else { return }
        objectWillChange.send()
        anchor(seconds)
        send("set player position to \(Int(seconds))", to: track.player)
    }

    private func send(_ command: String, to player: Player) {
        #if DEBUG
        if SelfTest.isRunning { return }     // never touch the real player
        #endif
        guard player.isRunning else { return }
        Task { note(await AppleScript.run("tell application id \"\(player.rawValue)\" to \(command)")) }
    }

    // MARK: Updates

    private func handle(_ info: [AnyHashable: Any], from player: Player) {
        #if DEBUG
        if SelfTest.isRunning, info["SelfTest"] as? Int32 != getpid() { return }
        #endif
        let state = info["Player State"] as? String
        // A paused player must not take over from the one that is playing.
        if state != "Playing", let track, track.player != player { return }
        guard state != "Stopped", let title = info["Name"] as? String else { return clear() }

        let milliseconds = (info["Duration"] ?? info["Total Time"]) as? NSNumber
        let new = Track(player: player, title: title,
                        artist: info["Artist"] as? String ?? "", album: info["Album"] as? String ?? "",
                        duration: (milliseconds?.doubleValue ?? 0) / 1000)
        if let position = info["Playback Position"] as? NSNumber {
            anchor(position.doubleValue)
        } else {
            anchor(new.key == track?.key ? self.position(at: Date()) : 0)
        }
        apply(new, playing: state == "Playing")
        // Apple Music does not say where in the song it is, so ask.
        if info["Playback Position"] == nil || artworkKey != new.key { refresh() }
    }

    private func apply(_ new: Track, playing: Bool) {
        if new.key != track?.key, artworkKey != new.key {
            artwork = nil
            tint = .white
        }
        if track != new { track = new }
        setPlaying(playing)
    }

    private func setPlaying(_ playing: Bool) {
        isPlaying = playing
        idleTask?.cancel()
        if playing {
            isActive = true
        } else {
            idleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(90))
                if !Task.isCancelled { self?.isActive = false }
            }
        }
    }

    private func clear() {
        idleTask?.cancel()
        track = nil
        artwork = nil
        artworkKey = nil
        tint = .white
        isPlaying = false
        isActive = false
    }

    /// Reads the full state from whichever player is running.
    func refresh() {
        #if DEBUG
        if SelfTest.isRunning { return }
        #endif
        Task {
            let candidates = [track?.player].compactMap { $0 } + Player.allCases.filter { $0 != track?.player }
            for player in candidates where player.isRunning {
                if await load(from: player) { return }
            }
        }
    }

    private func load(from player: Player) async -> Bool {
        let result = await AppleScript.run("""
        set d to character id 31
        tell application id "\(player.rawValue)"
            if player state is stopped then return ""
            set t to current track
            return (player state as text) & d & (name of t) & d & (artist of t) & d & (album of t) & d & (duration of t) & d & (player position) & d & \(player == .spotify ? "(artwork url of t)" : "\"\"")
        end tell
        """)
        note(result)
        guard case .success(let output) = result else { return false }
        let fields = output.components(separatedBy: "\u{1F}")
        guard fields.count == 7 else { return false }
        let playing = fields[0] == "playing"
        if !playing, isPlaying, track?.player != player { return false }

        // AppleScript formats decimals using the user's locale.
        func number(_ text: String) -> Double { Double(text.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let duration = player == .spotify ? number(fields[4]) / 1000 : number(fields[4])
        let new = Track(player: player, title: fields[1], artist: fields[2], album: fields[3], duration: duration)
        anchor(number(fields[5]))
        let wasActive = isActive
        apply(new, playing: playing)
        // Opening the app with a paused song shouldn't light up the pill.
        if !playing { isActive = wasActive }
        await loadArtwork(for: new, url: URL(string: fields[6]))
        return true
    }

    private func loadArtwork(for track: Track, url: URL?) async {
        guard artworkKey != track.key else { return }
        var data: Data?
        if track.player == .spotify {
            if let url, url.scheme == "https" { data = try? await URLSession.shared.data(from: url).0 }
        } else if case .success(let text) = await AppleScript.run(
            "tell application id \"com.apple.Music\" to return data of artwork 1 of current track") {
            data = AppleScript.decodeData(text)
        }
        guard let data, let image = NSImage(data: data), self.track?.key == track.key else { return }
        artworkKey = track.key
        artwork = image
        tint = image.accentColor
    }

    #if DEBUG
    func setSampleArtwork() {
        let image = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemOrange, .systemPurple])?.draw(in: rect, angle: 50)
            return true
        }
        artworkKey = track?.key
        artwork = image
        tint = image.accentColor
    }
    #endif

    private func note(_ result: Result<String, AppleScript.Failure>) {
        switch result {
        case .success: needsPermission = false
        case .failure(let failure): if failure.isPermissionDenied { needsPermission = true }
        }
    }
}

/// Runs scripts out of process, so a permission prompt never freezes the island.
enum AppleScript {
    struct Failure: Error {
        let message: String
        var isPermissionDenied: Bool { message.contains("-1743") }
    }

    private static let queue = DispatchQueue(label: "skerry.applescript", qos: .userInitiated)

    static func run(_ source: String) async -> Result<String, Failure> {
        await withCheckedContinuation { continuation in
            queue.async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", source]
                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                do { try process.run() } catch {
                    return continuation.resume(returning: .failure(Failure(message: error.localizedDescription)))
                }
                let output = out.fileHandleForReading.readDataToEndOfFile()
                let errors = err.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    let text = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .newlines)
                    continuation.resume(returning: .success(text))
                } else {
                    continuation.resume(returning: .failure(Failure(message: String(decoding: errors, as: UTF8.self))))
                }
            }
        }
    }

    /// osascript prints raw data as `«data JPEGFFD8…»`: a four-letter type, then hex.
    static func decodeData(_ text: String) -> Data? {
        guard text.hasPrefix("«data "), text.hasSuffix("»") else { return nil }
        let hex = Array(text.dropFirst(10).dropLast().utf8)
        var data = Data(capacity: hex.count / 2)
        func value(_ c: UInt8) -> UInt8? { Character(UnicodeScalar(c)).hexDigitValue.map(UInt8.init) }
        for i in stride(from: 0, to: hex.count - 1, by: 2) {
            guard let high = value(hex[i]), let low = value(hex[i + 1]) else { return nil }
            data.append(high << 4 | low)
        }
        return data
    }
}

private extension NSImage {
    /// Average colour, lifted so it stays legible on black.
    var accentColor: Color {
        guard let tiff = tiffRepresentation, let image = CIImage(data: tiff),
              let filter = CIFilter(name: "CIAreaAverage", parameters: [
                kCIInputImageKey: image, kCIInputExtentKey: CIVector(cgRect: image.extent)]),
              let output = filter.outputImage else { return .white }
        var pixel = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(
            output, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8, colorSpace: nil)
        let average = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        let saturation = average.saturationComponent
        return Color(hue: average.hueComponent,
                     saturation: saturation < 0.08 ? saturation : min(0.75, saturation * 1.4),
                     brightness: max(0.85, average.brightnessComponent))
    }
}
