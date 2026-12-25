import AppKit
import SwiftUI

/// A music app the island can follow. Both broadcast their changes, and use
/// AppleScript for artwork, the starting state and the playback buttons.
enum MusicApp: String, CaseIterable {
    case spotify, appleMusic

    var name: String { self == .spotify ? "Spotify" : "Apple Music" }
    var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
    var color: Color { self == .spotify ? .green : Color(red: 1, green: 0.4, blue: 0.5) }
    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }

    fileprivate var notification: Notification.Name {
        .init(self == .spotify ? "com.spotify.client.PlaybackStateChanged" : "com.apple.Music.playerInfo")
    }
    /// Apple Music's "back track" restarts a song first, like its own button.
    fileprivate var previous: String { self == .spotify ? "previous track" : "back track" }

    /// Replies with state, id, title, artist, length, position, and artwork address or album.
    var stateScript: String {
        switch self {
        case .spotify: return """
            set t to current track
            return (player state as text) & linefeed & (id of t) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (duration of t) & linefeed & (player position) & linefeed & (artwork url of t)
            """
        // Songs streamed from outside the library cannot always be read, but the position can.
        case .appleMusic: return """
            set s to player state as text
            set p to player position
            if p is missing value then set p to 0
            try
                set t to current track
                return s & linefeed & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (duration of t) & linefeed & p & linefeed & (album of t)
            end try
            return s & linefeed & linefeed & linefeed & linefeed & "0" & linefeed & p & linefeed
            """
        }
    }
    static let artworkScript = """
        if (count of artworks of current track) is 0 then return ""
        return raw data of artwork 1 of current track
        """

    /// Apple Music names songs differently in its two channels, so the words identify them.
    private static func id(_ title: String, _ artist: String, _ album: String) -> String { [title, artist, album].joined(separator: "\n") }

    func track(from info: [AnyHashable: Any], now: Date) -> Track? {
        func number(_ key: String) -> Double { (info[key] as? NSNumber)?.doubleValue ?? 0 }
        func text(_ key: String) -> String { info[key] as? String ?? "" }
        guard let state = info["Player State"] as? String, state != "Stopped" else { return nil }
        let title = info["Name"] as? String ?? name, spotify = self == .spotify
        return Track(id: spotify ? text("Track ID") : Self.id(title, text("Artist"), text("Album")),
                     title: title, artist: text("Artist"),
                     duration: number(spotify ? "Duration" : "Total Time") / 1000,
                     position: number("Playback Position"), measuredAt: now, isPlaying: state != "Paused")
    }

    /// The track, with an empty title when only state and position are known, and Spotify's artwork address.
    func parse(_ output: String, now: Date) -> (Track, String)? {
        let f = output.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        guard f.count >= 6, ["playing", "paused", "fast forwarding", "rewinding"].contains(f[0]) else { return nil }
        func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let last = f.count > 6 ? f[6] : "", spotify = self == .spotify
        let track = Track(id: spotify ? f[1] : Self.id(f[2], f[3], last), title: f[2], artist: f[3],
                          duration: number(f[4]) / (spotify ? 1000 : 1),
                          position: number(f[5]), measuredAt: now, isPlaying: f[0] != "paused")
        return (track, spotify ? last : "")
    }

    /// AppleScript prints a picture as «data XXXX0123ABCD...».
    static func imageData(_ output: String) -> Data? {
        guard let start = output.range(of: "«data "), let end = output.range(of: "»", range: start.upperBound..<output.endIndex) else { return nil }
        let hex = Array(output[start.upperBound..<end.lowerBound].utf8.dropFirst(4))
        guard !hex.isEmpty, hex.count % 2 == 0 else { return nil }
        func digit(_ c: UInt8) -> UInt8? {
            switch c {
            case 48...57: return c - 48
            case 65...70: return c - 55
            case 97...102: return c - 87
            default: return nil
            }
        }
        var data = Data(capacity: hex.count / 2)
        for i in stride(from: 0, to: hex.count, by: 2) {
            guard let a = digit(hex[i]), let b = digit(hex[i + 1]) else { return nil }
            data.append(a << 4 | b)
        }
        return data
    }
}

/// Decides which app the island follows: the one that started playing last.
struct PlayerChoice {
    enum State { case none, paused, playing }
    private(set) var current: MusicApp?
    private var states: [MusicApp: State] = [:]

    mutating func update(_ app: MusicApp, _ state: State) {
        let before = states[app] ?? .none
        states[app] = state
        if state == .playing, before != .playing || current == nil { current = app }
        guard let now = current, states[now] != .playing else { return }
        // The current app went quiet: move to one that is playing, or at least has a song.
        if let playing = MusicApp.allCases.first(where: { states[$0] == .playing }) { current = playing }
        else if states[now] == State.none { current = MusicApp.allCases.first { states[$0] == .paused } }
    }

    init() {}
}

/// Follows one music app.
final class Player {
    let app: MusicApp
    private(set) var track: Track?
    private(set) var artwork: NSImage?
    private(set) var accent: Color
    private(set) var permissionDenied = false
    var changed: () -> Void = {}
    private let queue: DispatchQueue
    private var artworkFor = ""

    init(_ app: MusicApp) {
        self.app = app
        accent = app.color
        queue = DispatchQueue(label: app.rawValue)
        DistributedNotificationCenter.default().addObserver(forName: app.notification, object: nil, queue: .main) { [weak self] in
            guard let self else { return }
            let info = $0.userInfo ?? [:]
            guard var new = app.track(from: info, now: Date()) else { return self.clear() }
            // Apple Music leaves the position out, so keep counting until the refresh.
            if info["Playback Position"] == nil, let old = self.track, old.id == new.id { new.position = old.position(at: Date()) }
            self.apply(new)
            self.refresh()
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let quit = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if quit?.bundleIdentifier == app.bundleID { self?.clear() }
        }
    }

    private var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty }

    func open() {
        if let url = app.url { NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
    }

    private func apply(_ new: Track) {
        if new.id != track?.id {
            artwork = nil
            artworkFor = ""
        }
        track = new
        changed()
    }

    private func clear() {
        track = nil
        artwork = nil
        artworkFor = ""
        changed()
    }

    func refresh() {
        guard isRunning else { return }
        run(app.stateScript) { [weak self] output in
            guard let self, let (read, art) = self.app.parse(output, now: Date()) else { return }
            var new = read
            if new.title.isEmpty {
                guard var known = self.track else { return }
                known.position = new.position
                known.measuredAt = new.measuredAt
                known.isPlaying = new.isPlaying
                new = known
            }
            self.apply(new)
            if self.app == .spotify { self.loadArtwork(art, for: new.id) } else { self.readArtwork(for: new.id, retry: true) }
        }
    }

    private func loadArtwork(_ address: String, for id: String) {
        guard address != artworkFor, let url = URL(string: address), url.scheme == "https" else { return }
        artworkFor = address
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let image = data.flatMap(NSImage.init(data:)), accent = image.flatMap(Self.accent)
            DispatchQueue.main.async {
                guard let self, self.artworkFor == address, self.track?.id == id else { return }
                self.show(image, accent)
            }
        }.resume()
    }

    /// Apple Music hands over the picture itself, sometimes a moment after the song starts.
    private func readArtwork(for id: String, retry: Bool) {
        guard artworkFor != id else { return }
        artworkFor = id
        run(MusicApp.artworkScript, convert: { MusicApp.imageData($0).flatMap(NSImage.init(data:)) }) { [weak self] image in
            guard let self, self.artworkFor == id else { return }
            self.show(image, image.flatMap(Self.accent))
            guard image == nil else { return }
            self.artworkFor = id // do not ask again on every change
            guard retry else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.track?.id == id, self.artwork == nil else { return }
                self.artworkFor = ""
                self.readArtwork(for: id, retry: false)
            }
        }
    }

    private func show(_ image: NSImage?, _ accent: Color?) {
        guard let image else { artworkFor = ""; return }
        artwork = image
        self.accent = accent ?? app.color
        changed()
    }

    /// The cover's average colour, lifted so it stays readable on black.
    static func accent(of image: NSImage) -> Color? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let c = NSColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255,
                        blue: CGFloat(pixel[2]) / 255, alpha: 1)
        return Color(hue: c.hueComponent,
                     saturation: c.saturationComponent < 0.08 ? 0 : min(max(c.saturationComponent, 0.45), 0.75),
                     brightness: 0.95)
    }

    func togglePlay() {
        guard isRunning else { return open() }
        if var t = track {
            t.position = t.position(at: Date())
            t.measuredAt = Date()
            t.isPlaying.toggle()
            apply(t)
        }
        command("playpause")
    }

    func seek(to seconds: Double) {
        guard var t = track else { return }
        t.position = seconds
        t.measuredAt = Date()
        apply(t)
        command("set player position to \(Int(seconds))")
    }

    func next() { command("next track") }
    func previous() { command(app.previous) }

    private func command(_ line: String) {
        guard isRunning else { return }
        run(line) { [weak self] _ in
            // Restarting a song is not announced, so look again.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.refresh() }
        }
    }

    private func run(_ body: String, done: @escaping (String) -> Void) { run(body, convert: { $0 }, done: done) }

    private func run<T>(_ body: String, convert: @escaping (String) -> T, done: @escaping (T) -> Void) {
        let script = "tell application id \"\(app.bundleID)\"\n\(body)\nend tell"
        queue.async { [weak self] in
            let p = Process(), out = Pipe(), err = Pipe()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script]
            p.standardOutput = out
            p.standardError = err
            guard (try? p.run()) != nil else { return }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let error = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            let result = convert(p.terminationStatus == 0 ? text : "")
            DispatchQueue.main.async {
                self?.permissionDenied = error.contains("-1743")
                if p.terminationStatus == 0 { done(result) }
            }
        }
    }
}

/// Puts whichever app is playing in the island.
final class Music {
    private let model: IslandModel
    private let players = MusicApp.allCases.map(Player.init)
    private var choice = PlayerChoice()
    private var hideTimer: Timer?

    init(model: IslandModel) {
        self.model = model
        let current = { [weak self] in self.flatMap { me in me.players.first { $0.app == me.model.musicApp } } }
        model.playPause = { current()?.togglePlay() }
        model.next = { current()?.next() }
        model.previous = { current()?.previous() }
        model.seek = { current()?.seek(to: $0) }
        model.openMusic = { [weak self] app in self?.players.first { $0.app == app }?.open() }
        for player in players {
            player.changed = { [weak self, weak player] in if let player { self?.update(from: player) } }
            player.refresh()
        }
    }

    /// Apps that macOS stopped the island from controlling.
    var denied: [MusicApp] { players.filter(\.permissionDenied).map(\.app) }

    private func update(from player: Player) {
        choice.update(player.app, player.track.map { $0.isPlaying ? .playing : .paused } ?? .none)
        guard let shown = players.first(where: { $0.app == choice.current }), let track = shown.track else {
            hideTimer?.invalidate()
            model.track = nil
            model.artwork = nil
            model.showsMusic = false
            return
        }
        if model.musicApp != shown.app { model.musicApp = shown.app }
        if model.track != track { model.track = track }
        if model.artwork !== shown.artwork { model.artwork = shown.artwork }
        if model.accent != shown.accent { model.accent = shown.accent }
        guard shown === player else { return }
        hideTimer?.invalidate()
        if track.isPlaying {
            model.showsMusic = true
        } else {
            hideTimer = .scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in self?.model.showsMusic = false }
        }
    }
}
