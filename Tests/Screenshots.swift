import AppKit
import SwiftUI

/// Makes the README's pictures in docs/, with made-up content.
@MainActor func takeScreenshots() {
    NSApplication.shared.setActivationPolicy(.accessory)
    let files = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "build/screenshot-files")
    try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(atPath: "docs", withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: files) }
    func art(_ colors: [NSColor], _ size: CGSize) -> NSImage {
        NSImage(size: size, flipped: false) { NSGradient(colors: colors)!.draw(in: $0, angle: 60); return true }
    }
    func item(_ name: String, _ data: Data) -> ShelfItem {
        let url = files.appending(path: name)
        try? data.write(to: url)
        return ShelfItem(id: UUID(), url: url, bookmark: Data())
    }
    func png(_ colors: [NSColor]) -> Data {
        NSBitmapImageRep(data: art(colors, .init(width: 300, height: 220)).tiffRepresentation!)!.representation(using: .png, properties: [:])!
    }
    let shelf = [item("Beach.png", png([.systemOrange, .systemPink])), item("Forest.png", png([.systemGreen, .systemTeal])),
                 item("Report.pdf", Data())]
    let cover = art([.systemPink, .systemIndigo], .init(width: 120, height: 120)), now = Date()

    typealias Shot = (Bool, (IslandModel) -> Void)
    let song: Shot = (true, { m in
        m.track = Track(id: "1", title: "Midnight Drive", artist: "The Paper Lanterns", duration: 214, position: 71, measuredAt: Date(), isPlaying: true)
        m.artwork = cover; m.accent = Color(red: 0.95, green: 0.45, blue: 0.65); m.showsMusic = true
    })
    let call = ActiveCall(name: "Sam Lee", appName: "FaceTime", bundleID: "x", since: now - 83)
    let meeting = DayEvent(id: "1", title: "Team catch-up", start: now + 230, end: now + 2000, allDay: false,
                           link: URL(string: "https://meet.google.com/abc-defg-hij"))
    func power(_ level: Int, _ plugged: Bool) -> PowerNotice { PowerNotice(state: PowerState(level: level, pluggedIn: plugged, charging: plugged)) }

    save("open", cell: CGSize(width: 480, height: 190), [
        song,
        (true, { m in
            m.page = .calendar; m.calendarAllowed = true
            m.events = [DayEvent(id: "1", title: "Team catch-up", start: now + 600, end: now + 4000, allDay: false, color: .orange, link: meeting.link),
                        DayEvent(id: "2", title: "Dentist", start: now + 90_000, end: now + 93_000, allDay: false, color: .blue),
                        DayEvent(id: "3", title: "Pay the rent", start: now + 90_000, end: now + 170_000, allDay: true, color: .green)]
        }),
        (true, { $0.page = .timer; $0.timer = Countdown(seconds: 1500, now: Date() - 420) }),
        (true, { $0.page = .shelf; $0.shelf = shelf }),
        (false, { $0.call = .ringing(IncomingCall(name: "Sam Lee", detail: "FaceTime Audio")) }),
        (false, { $0.headphones = Headphones(address: "1", name: "AirPods Pro", icon: "airpods.pro",
                                             batteries: [.init(id: "L", level: 95), .init(id: "R", level: 90), .init(id: "Case", level: 62)]) })])
    save("small", cell: CGSize(width: 480, height: 58), [
        (false, song.1), (false, { $0.timer = Countdown(seconds: 1500, now: Date() - 420) }),
        (false, { $0.meeting = meeting }), (false, { $0.call = .active(call) }),
        (false, { $0.power = power(64, true) }), (false, { $0.power = power(20, false) }),
        (false, { $0.level = LevelNotice(kind: .volume, value: 0.6) }), (false, { $0.siriActive = true })])

    func save(_ name: String, cell: CGSize, _ shots: [Shot]) {
        let gap: CGFloat = 14, notch = CGSize(width: 185, height: 32), rows = (shots.count + 1) / 2
        let screen = NSScreen.screens[0].frame
        let full = CGRect(x: screen.minX + 40, y: screen.minY + 80, width: cell.width * 2 + gap, height: CGFloat(rows) * (cell.height + gap) - gap)
        func window(_ frame: CGRect, _ view: some View, level: Int) -> NSWindow {
            let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.isReleasedWhenClosed = false; w.hasShadow = false
            w.level = .init(rawValue: NSWindow.Level.floating.rawValue + level)
            w.contentView = NSHostingView(rootView: view)
            w.setFrame(frame, display: true)
            w.orderFrontRegardless()
            return w
        }
        let desktop = LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.42), Color(red: 0.72, green: 0.42, blue: 0.75), Color(red: 0.25, green: 0.4, blue: 0.85)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
        var windows = [window(full, VStack(spacing: gap) { ForEach(0..<rows, id: \.self) { _ in HStack(spacing: gap) { ForEach(0..<2, id: \.self) { _ in
            UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14).fill(desktop).frame(width: cell.width, height: cell.height)
        } } } }, level: 0)]
        for (i, shot) in shots.enumerated() {
            let model = IslandModel(), ui = IslandUI(hasNotch: true, notch: notch)
            shot.1(model)
            ui.hovering = shot.0
            let view = IslandView(model: model, ui: ui).overlay(alignment: .top) {
                UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(.black).frame(width: notch.width, height: notch.height)
            }
            windows.append(window(CGRect(x: full.minX + CGFloat(i % 2) * (cell.width + gap), y: full.maxY - CGFloat(i / 2) * (cell.height + gap) - cell.height,
                                         width: cell.width, height: cell.height), view, level: 1))
        }
        RunLoop.main.run(until: Date() + 2)
        let image = capture(windows)
        windows.forEach { $0.close() }
        guard let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("capture failed") }
        try? data.write(to: URL(fileURLWithPath: "docs/\(name).png"))
        print("saved docs/\(name).png", image.width, image.height)
    }
}
