import AppKit
import SwiftUI

/// Shows every state over a busy background for a moment and photographs it.
/// A program may capture its own windows without screen recording permission.
@MainActor func takePictures() {
    NSApplication.shared.setActivationPolicy(.accessory)
    let cell = CGSize(width: 480, height: 185), notch = CGSize(width: 185, height: 32)
    let origin = NSScreen.screens[0].frame.origin
    let full = CGRect(x: origin.x + 40, y: origin.y + 10, width: cell.width * 3, height: cell.height * 5)

    func window(_ frame: CGRect, _ view: some View, level: Int) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false; w.backgroundColor = .clear; w.isReleasedWhenClosed = false
        w.level = .init(rawValue: NSWindow.Level.floating.rawValue + level)
        w.contentView = NSHostingView(rootView: view)
        w.setFrame(frame, display: true)
        w.orderFrontRegardless()
        return w
    }

    let lines = String(repeating: "File  Edit  View  Window  Help  some page text  ", count: 3)
    let backdrop = HStack(spacing: 0) { ForEach(0..<3, id: \.self) { column in if column != 1 {
        VStack(alignment: .leading) { ForEach(0..<56, id: \.self) { _ in Text(lines).foregroundStyle(.black).lineLimit(1) } }
            .frame(width: cell.width, height: full.height).background(.white).clipped()
        } else { ZStack {
            LinearGradient(colors: [.orange, .pink, .blue, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
            ForEach(0..<14, id: \.self) { i in
                Circle().fill([Color.yellow, .purple, .mint][i % 3]).frame(width: 60)
                    .offset(x: CGFloat(i * 67 % 420) - 210, y: CGFloat(i * 41) - 270)
            }
        }.frame(width: cell.width, height: full.height).clipped()
    } } }
    var windows = [window(full, backdrop, level: 0)]

    let art = NSImage(size: .init(width: 64, height: 64), flipped: false) { r in
        NSGradient(starting: .systemPink, ending: .systemIndigo)?.draw(in: r, angle: 60); return true
    }
    let call = CallState.active(ActiveCall(name: "Sam Lee", appName: "WhatsApp", bundleID: "x", since: Date() - 83))
    let ring = CallState.ringing(IncomingCall(name: "Sam Lee", detail: "FaceTime Audio"))
    let states: [(Bool, CallState, String)] = [(true, .none, ""), (true, .none, "calendar"), (false, .none, "calendar"), (false, .none, "siri"),
                                               (false, ring, ""), (true, call, ""), (false, .none, ""), (true, .none, "ask"),
                                               (true, .none, "timer"), (true, .none, "running"), (false, .none, "running"), (false, .none, "done"),
                                               (true, .none, "meeting"), (false, .none, "meeting"), (true, .none, "plain")]
    for (i, state) in states.enumerated() {
        let model = IslandModel()
        model.track = Track(id: "1", title: "A Fairly Long Song Title That Needs Cutting Off", artist: "The Artist",
                            duration: 214, position: 71, measuredAt: Date(), isPlaying: true)
        model.artwork = art; model.accent = .orange; model.showsMusic = true
        model.call = state.1; model.canEndCall = true
        model.siriActive = state.2 == "siri"
        if state.2 == "calendar" || state.2 == "ask" { model.page = .calendar }
        if state.2 == "calendar" {
            let now = Date()
            model.calendarAllowed = true
            model.events = [DayEvent(id: "1", title: "Lunch with Sam", start: now - 600, end: now + 3000, allDay: false, color: .orange, link: URL(string: "https://zoom.us/j/1")),
                            DayEvent(id: "2", title: "Dentist", start: now + 90_000, end: now + 93_000, allDay: false, color: .blue),
                            DayEvent(id: "3", title: "Pay the rent", start: now + 90_000, end: now + 170_000, allDay: true, color: .green)]
        }
        if ["timer", "running", "done"].contains(state.2) { model.page = .timer }
        if state.2 == "running" { model.timer = Countdown(seconds: 5400, now: Date() - 1500) }
        if state.2 == "done" { model.timer = Countdown(seconds: 1500, now: Date() - 1500); model.timer?.done = true }
        if state.2 == "meeting" || state.2 == "plain" {
            model.meeting = DayEvent(id: "4", title: "Weekly catch-up with the whole design team", start: Date() + 200, end: Date() + 2000,
                                     allDay: false, link: state.2 == "plain" ? nil : URL(string: "https://meet.google.com/abc-defg-hij"))
        }
        let ui = IslandUI(hasNotch: true, notch: notch)
        ui.hovering = state.0
        let view = IslandView(model: model, ui: ui).overlay(alignment: .top) {
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(.black)
                .frame(width: notch.width, height: notch.height)
        }
        windows.append(window(CGRect(x: full.minX + CGFloat(i % 3) * cell.width, y: full.maxY - CGFloat(i / 3 + 1) * cell.height,
                                     width: cell.width, height: cell.height), view, level: 1))
    }
    RunLoop.main.run(until: Date() + 2)

    let image = capture(windows)
    windows.forEach { $0.close() }
    guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return print("capture failed") }
    try? png.write(to: URL(fileURLWithPath: "build/states.png"))
    print("saved build/states.png", image.width, image.height)
}

@MainActor func capture(_ windows: [NSWindow]) -> CGImage? {
    typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
    var ids = windows.reversed().map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
    return unsafeBitCast(symbol, to: Capture.self)(.null, CFArrayCreate(nil, &ids, ids.count, nil)!, 0)?.takeRetainedValue()
}

/// Starts from the small music island, makes two changes and saves the frames as one strip.
@MainActor func takeAnimation(_ name: String, every gap: Double, _ steps: [(String, (IslandModel, IslandUI) -> Void)]) {
    let size = CGSize(width: 480, height: 185), screen = NSScreen.screens[0].frame
    let model = IslandModel()
    model.track = Track(id: "1", title: "Song Title", artist: "The Artist", duration: 214, position: 71, measuredAt: Date(), isPlaying: true)
    model.accent = .orange; model.showsMusic = true
    let ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32))
    let view = IslandView(model: model, ui: ui).background(LinearGradient(colors: [.orange, .white, .blue], startPoint: .leading, endPoint: .trailing))
    let w = NSWindow(contentRect: CGRect(x: screen.minX + 40, y: screen.minY + 80, width: size.width, height: size.height),
                     styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.level = .floating
    w.contentView = NSHostingView(rootView: view)
    w.orderFrontRegardless()
    RunLoop.main.run(until: Date() + 1)
    var frames: [(String, CGImage)] = []
    for (label, change) in steps {
        change(model, ui)
        let start = Date()
        for step in 0..<8 {
            RunLoop.main.run(until: start + 0.03 + Double(step) * gap)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let i = capture([w]) { frames.append(("\(label) \(ms) ms", i)) }
        }
        RunLoop.main.run(until: Date() + 0.8)
        model.power = nil
        model.level = nil
        model.headphones = nil
        RunLoop.main.run(until: Date() + 0.5)
    }
    w.close()
    let sheet = ImageRenderer(content: VStack(spacing: 4) {
        ForEach(0..<4, id: \.self) { r in HStack(spacing: 4) { ForEach(0..<4, id: \.self) { c in
            let i = r * 4 + c
            if i < frames.count {
                Image(decorative: frames[i].1, scale: 1).resizable().frame(width: 360, height: 139)
                    .overlay(alignment: .bottomLeading) { Text(frames[i].0).foregroundStyle(.black).padding(4) }
            }
        } } }
    })
    if let i = sheet.cgImage { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "build/\(name).png")) }
}

/// Saves every picture, using made-up files for the shelf.
@MainActor func takeAllPictures() {
    let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "build/picture-files")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func sample(_ name: String) -> URL {
        let url = folder.appending(path: name)
        try? Data("hello \(name)".utf8).write(to: url)
        return url
    }
 
    takePictures()
    takeAnimation("animation", every: 0.06, [("open", { $1.hovering = true }), ("close", { $1.hovering = false })])
    let art = NSImage(size: .init(width: 300, height: 200), flipped: false) { NSGradient(starting: .systemTeal, ending: .systemPurple)!.draw(in: $0, angle: 45); return true }
    let picture = folder.appending(path: "Holiday photo.png")
    try? NSBitmapImageRep(data: art.tiffRepresentation!)?.representation(using: .png, properties: [:])?.write(to: picture)
    let items = [picture, sample("Notes.txt"), sample("A long file name for a report.pdf"), sample("Budget.csv"), sample("Song.mp3")]
        .map { ShelfItem(id: UUID(), url: $0, bookmark: Data()) }
    takeAnimation("levels", every: 0.12, [
        ("volume", { m, _ in
            m.level = LevelNotice(kind: .volume, value: 0.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { m.level = LevelNotice(kind: .volume, value: 0.75) }
        }),
        ("bright", { m, _ in
            m.level = LevelNotice(kind: .brightness, value: 0.3)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { m.level = LevelNotice(kind: .volume, value: 0.6, muted: true) }
        })])
    takeAnimation("nothing", every: 0.12, [("nothing", { m, ui in m.track = nil; m.showsMusic = false; ui.hovering = true }), ("away", { $1.hovering = false })])
    takeAnimation("shelf", every: 0.12, [("files", { m, ui in m.page = .shelf; m.shelf = items; ui.hovering = true }), ("away", { $1.hovering = false })])
    takeAnimation("drop", every: 0.12, [("incoming", { m, ui in m.filesIncoming = true; ui.hovering = true }),
                                        ("dropped", { m, _ in m.filesIncoming = false; m.page = .shelf; m.shelf = [items[0]] })])
    takeAnimation("headphones", every: 0.12, [
        ("AirPods", { m, _ in m.headphones = Headphones(address: "1", name: "Sam's AirPods Pro with a long name", icon: "airpods.pro",
                                                        batteries: [.init(id: "L", level: 100), .init(id: "R", level: 80), .init(id: "Case", level: 15)]) }),
        ("other", { m, _ in m.headphones = Headphones(address: "2", name: "WH-1000XM5", batteries: [.init(id: "", level: 70)]) })])
    takeAnimation("battery", every: 0.17, [
        ("charging", { m, _ in m.power = PowerNotice(state: PowerState(level: 64, pluggedIn: true, charging: true)) }),
        ("low", { m, _ in m.power = PowerNotice(state: PowerState(level: 20, pluggedIn: false, charging: false)) })])
}
