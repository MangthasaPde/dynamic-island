import AppKit
import SwiftUI

/// Follows Spotify through the notifications it broadcasts, and uses
/// AppleScript for artwork, the starting state and the playback buttons.
final class Spotify {
    static let bundleID = "com.spotify.client"
    private let model: IslandModel
    private let queue = DispatchQueue(label: "spotify")
    private var hideTimer: Timer?
    private var artworkURL = ""
    private(set) var permissionDenied = false

    init(model: IslandModel) {
        self.model = model
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main
        ) { [weak self] in self?.received($0.userInfo ?? [:]) }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let quit = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if quit?.bundleIdentifier == Self.bundleID { self?.clear() }
        }
        model.playPause = { [weak self] in self?.togglePlay() }
        model.next = { [weak self] in self?.command("next track") }
        model.previous = { [weak self] in self?.command("previous track") }
        model.seek = { [weak self] in self?.seek(to: $0) }
        model.openSpotify = {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            }
        }
        refresh()
    }

    private var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty
    }

    private func received(_ info: [AnyHashable: Any]) {
        func number(_ key: String) -> Double { (info[key] as? NSNumber)?.doubleValue ?? 0 }
        guard let state = info["Player State"] as? String, state != "Stopped" else { return clear() }
        apply(Track(id: info["Track ID"] as? String ?? "",
                    title: info["Name"] as? String ?? "Spotify",
                    artist: info["Artist"] as? String ?? "",
                    duration: number("Duration") / 1000,
                    position: number("Playback Position"),
                    measuredAt: Date(), isPlaying: state == "Playing"))
        refresh()
    }

    private func apply(_ track: Track) {
        if track.id != model.track?.id {
            model.artwork = nil
            artworkURL = ""
        }
        model.track = track
        hideTimer?.invalidate()
        if track.isPlaying {
            model.showsMusic = true
        } else {
            hideTimer = .scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
                self?.model.showsMusic = false
            }
        }
    }

    private func clear() {
        hideTimer?.invalidate()
        model.track = nil
        model.artwork = nil
        model.showsMusic = false
        artworkURL = ""
    }

    func refresh() {
        guard isRunning else { return }
        run("""
        set t to current track
        return (player state as text) & linefeed & (id of t) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (duration of t) & linefeed & (player position) & linefeed & (artwork url of t)
        """) { [weak self] output in
            guard let self, let (track, art) = Self.parse(output, now: Date()) else { return }
            self.apply(track)
            self.loadArtwork(art, for: track.id)
        }
    }

    static func parse(_ output: String, now: Date) -> (Track, String)? {
        let f = output.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        guard f.count >= 6, f[0] == "playing" || f[0] == "paused" else { return nil }
        func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        let track = Track(id: f[1], title: f[2], artist: f[3], duration: number(f[4]) / 1000,
                          position: number(f[5]), measuredAt: now, isPlaying: f[0] == "playing")
        return (track, f.count > 6 ? f[6] : "")
    }

    private func loadArtwork(_ address: String, for id: String) {
        guard address != artworkURL, let url = URL(string: address), url.scheme == "https" else { return }
        artworkURL = address
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let image = data.flatMap(NSImage.init(data:))
            let accent = image.flatMap(Self.accent)
            DispatchQueue.main.async {
                guard let self, self.artworkURL == address, self.model.track?.id == id else { return }
                guard let image else { self.artworkURL = ""; return }
                self.model.artwork = image
                self.model.accent = accent ?? .green
            }
        }.resume()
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

    private func togglePlay() {
        guard isRunning else { return model.openSpotify() }
        if var t = model.track {
            t.position = t.position(at: Date())
            t.measuredAt = Date()
            t.isPlaying.toggle()
            apply(t)
        }
        command("playpause")
    }

    private func seek(to seconds: Double) {
        guard var t = model.track else { return }
        t.position = seconds
        t.measuredAt = Date()
        apply(t)
        command("set player position to \(Int(seconds))")
    }

    private func command(_ line: String) {
        guard isRunning else { return }
        run(line) { _ in }
    }

    private func run(_ body: String, done: @escaping (String) -> Void) {
        let script = "tell application id \"\(Self.bundleID)\"\n\(body)\nend tell"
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
            DispatchQueue.main.async {
                self?.permissionDenied = error.contains("-1743")
                if p.terminationStatus == 0 { done(text) }
            }
        }
    }
}
