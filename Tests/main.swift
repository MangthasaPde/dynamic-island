import AppKit
import SwiftUI

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failures += 1 } }

if CommandLine.arguments.contains("icon") { MainActor.assumeIsolated { makeIcon() }; exit(0) }
if CommandLine.arguments.contains("screenshots") { MainActor.assumeIsolated { takeScreenshots() }; exit(0) }
if CommandLine.arguments.contains("pictures") { MainActor.assumeIsolated { takeAllPictures() }; exit(0) }

// Calls
let t0 = Date(timeIntervalSince1970: 1_000_000)
func proc(_ id: String, _ i: Bool, _ o: Bool) -> AudioProcess { .init(bundleID: id, input: i, output: o) }
func isActive(_ s: CallState) -> ActiveCall? { if case .active(let c) = s { return c }; return nil }
do {
    var t = CallTracker()
    let wa = [proc("net.whatsapp.WhatsApp", true, true)]
    check(t.update(now: t0, processes: wa, ringing: nil) == .none, "call needs a moment before it shows")
    check(isActive(t.update(now: t0 + 2, processes: wa, ringing: nil))?.appName == "WhatsApp", "WhatsApp call shows")
    check(isActive(t.update(now: t0 + 4, processes: [], ringing: nil)) != nil, "short audio gap keeps the call")
    check(t.update(now: t0 + 6, processes: [], ringing: nil) == .none, "call ends")
}
do {
    var t = CallTracker()
    for i in 0..<6 {
        check(t.update(now: t0 + Double(i), processes: [proc("net.whatsapp.WhatsApp", true, false), proc("com.spotify.client.helper", false, true)], ringing: nil) == .none, "voice note over music is not a call \(i)")
    }
}
do {
    var t = CallTracker()
    let ring = IncomingCall(name: "Sam", detail: "FaceTime Audio"), av = [proc("com.apple.avconferenced", true, true)]
    check(t.update(now: t0, processes: [], ringing: ring) == .ringing(ring), "ringing shows")
    _ = t.update(now: t0 + 3, processes: av, ringing: nil)
    check(isActive(t.update(now: t0 + 5, processes: av, ringing: nil))?.name == "Sam", "answered call keeps the caller's name")
}
do {
    var t = CallTracker()
    let d = [proc("com.hnc.Discord.helper.Renderer", true, true)]
    _ = t.update(now: t0, processes: d, ringing: nil)
    check(isActive(t.update(now: t0 + 2, processes: d, ringing: nil))?.appName == "Discord", "helper process maps to its app")
}

// Banner matching
var pressed = ""
func text(_ s: String) -> UINode { UINode(isText: true, text: s) }
func button(_ s: String) -> UINode { UINode(actions: [(s, { pressed = s })]) }
let banner = UINode(children: [text("FaceTime"), text("Sam Lee"), text("FaceTime Video"), button("Decline"), button("Accept")])
let mail = UINode(children: [text("Mail"), text("Newsletter"), button("Reply")])
let match = CallMatcher.ring(in: UINode(children: [mail, banner]))
check(match?.call == IncomingCall(name: "Sam Lee", detail: "FaceTime Video"), "caller read from the right banner")
match?.accept(); check(pressed == "Accept", "accept presses Accept")
match?.decline(); check(pressed == "Decline", "decline presses Decline")
check(CallMatcher.ring(in: mail) == nil, "ordinary notification ignored")
check(CallMatcher.ring(in: UINode(children: [text("Lunch"), button("Accept"), button("Maybe"), button("Decline")])) == nil, "calendar invitation ignored")

// Spotify
let parsed = MusicApp.spotify.parse("playing\nspotify:track:1\nSong\nBand\n200000\n12,5\nhttps://i.scdn.co/a\n", now: t0)
check(parsed?.0.duration == 200 && parsed?.0.position == 12.5 && parsed?.1 == "https://i.scdn.co/a", "Spotify reply parsed")
check(parsed?.0.position(at: t0 + 10) == 22.5 && parsed?.0.position(at: t0 + 999) == 200, "position advances and stops at the end")
check(MusicApp.spotify.parse("stopped\n", now: t0) == nil, "stopped Spotify ignored")

// Apple Music
do {
    let am = MusicApp.appleMusic
    let read = am.parse("playing\n\nSong\nBand\n200,5\n12.5\nAlbum\n", now: t0)?.0
    let told = am.track(from: ["Player State": "Playing", "Name": "Song", "Artist": "Band", "Album": "Album", "Total Time": 200_500], now: t0)
    check(read?.duration == 200.5 && read?.position == 12.5 && read?.isPlaying == true, "Apple Music reply parsed")
    check(told?.id == read?.id && told?.duration == 200.5, "both Apple Music channels agree on the song")
    check(am.parse("paused\n\n\n\n0\n33\n", now: t0).map { $0.0.title.isEmpty && $0.0.position == 33 && !$0.0.isPlaying } == true, "position read when the song cannot be")
    check(am.parse("stopped\n\n\n\n0\n0\n", now: t0) == nil && am.track(from: ["Player State": "Stopped"], now: t0) == nil, "stopped Apple Music ignored")
    check(MusicApp.spotify.track(from: ["Player State": "Paused", "Track ID": "spotify:track:1", "Name": "Song", "Duration": 200_000, "Playback Position": 5.5], now: t0)
        .map { $0.id == "spotify:track:1" && $0.duration == 200 && $0.position == 5.5 && !$0.isPlaying } == true, "Spotify announcement parsed")
    check(MusicApp.imageData("«data tdtaFFd8FF00»\n") == Data([0xFF, 0xD8, 0xFF, 0]) && MusicApp.imageData("\n") == nil && MusicApp.imageData("«data tdtaXY»") == nil, "artwork decoded")
    for app in MusicApp.allCases where app.url != nil { // compiles without running or controlling anything
        for body in [app.stateScript, "playpause\nnext track\nset player position to 5"] + (app == am ? [MusicApp.artworkScript, "back track"] : ["previous track"]) {
            var error: NSDictionary?
            let ok = NSAppleScript(source: "tell application id \"\(app.bundleID)\"\n\(body)\nend tell")!.compileAndReturnError(&error)
            check(ok, "\(app.name) script is valid \(error ?? [:])")
        }
    }
    var c = PlayerChoice()
    c.update(.appleMusic, .none); check(c.current == nil, "nothing to follow")
    c.update(.spotify, .playing); c.update(.appleMusic, .paused); check(c.current == .spotify, "a paused app does not take over")
    c.update(.appleMusic, .playing); check(c.current == .appleMusic, "the last to start wins")
    c.update(.spotify, .playing); check(c.current == .appleMusic, "a new song in the other app does not steal it")
    c.update(.appleMusic, .paused); check(c.current == .spotify, "pausing one shows the other still playing")
    c.update(.spotify, .paused); check(c.current == .spotify, "pausing keeps the last one")
    c.update(.spotify, .none); check(c.current == .appleMusic, "quitting falls back to the other")
    c.update(.appleMusic, .none); check(c.current == nil, "and then to nothing")
}

// Calendar
let day = Calendar.current.startOfDay(for: t0), noon = day + 12 * 3600
func event(_ id: String, _ from: Double, _ to: Double, _ all: Bool = false) -> DayEvent {
    DayEvent(id: id, title: id, start: day + from * 3600, end: day + to * 3600, allDay: all)
}
let list = DayEvent.upcoming([event("tomorrow", 33, 34), event("holiday", 0, 24, true), event("later", 15, 16), event("now", 11, 13), event("past", 8, 9)], now: noon)
check(list.map(\.id) == ["now", "later", "holiday", "tomorrow"], "events in order, finished ones dropped")
check(list[0].when(now: noon) == "Now" && list[2].when(now: noon) == "All day" && list[3].when(now: noon).hasPrefix("Tomorrow"), "event times described")
check(IslandView.smallCalendarText(event("tomorrow", 33, 34), now: noon) == IslandView.smallCalendarText(nil, now: noon), "small island shows the date when today is clear")
do {
    let m = IslandModel(), ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32))
    m.showsMusic = true
    check(ui.mode(m) == .music, "music page")
    m.page = .calendar; check(ui.mode(m) == .calendar, "calendar page")
    m.siriActive = true; check(ui.mode(m) == .siri, "Siri takes over")
    m.call = .ringing(IncomingCall(name: "Sam", detail: "")); check(ui.mode(m) == .ringing, "a ringing call beats Siri")
}
// Timer
do {
    var c = Countdown(seconds: 300, now: t0)
    check(c.text(at: t0) == "5:00" && c.text(at: t0 + 1) == "4:59" && c.text(at: t0 + 299.5) == "0:01", "countdown text")
    c.togglePause(at: t0 + 100); check(c.remaining(at: t0 + 900) == 200, "a paused timer holds")
    c.togglePause(at: t0 + 900); check(c.remaining(at: t0 + 1000) == 100, "a resumed timer carries on")
    check(c.remaining(at: t0 + 5000) == 0, "never below zero")
}
do {
    let m = IslandModel(), ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32))
    var chimes = 0
    let keeper = TimerKeeper(model: m) { chimes += 1 }
    func wait(_ s: Double) { RunLoop.main.run(until: Date() + s) }
    m.page = .timer; check(ui.mode(m) == .idle, "no timer, nothing to show")
    m.startTimer(0.4); check(ui.mode(m) == .timer, "a running timer shows")
    m.page = .calendar; check(ui.mode(m) == .timer, "and stays on other pages")
    ui.hovering = true; check(ui.mode(m) == .calendarOpen, "hover still opens the picked page")
    m.pauseTimer(); wait(0.7); check(m.timer?.done == false && chimes == 0, "a paused timer does not finish")
    m.pauseTimer(); wait(0.7); check(ui.mode(m) == .timerDone && chimes == 1, "finishes and chimes")
    wait(2); check(chimes == 2, "keeps chiming")
    m.call = .ringing(IncomingCall(name: "Sam", detail: "")); check(ui.mode(m) == .ringing, "a ringing call beats a finished timer")
    m.call = .none; m.stopTimer(); wait(2.3); check(m.timer == nil && chimes == 2, "stop silences it")
    m.startTimer(0.3); m.stopTimer(); wait(0.6); check(m.timer == nil && chimes == 2, "a cancelled timer never rings")
    m.startTimer(0.2); m.startTimer(5); wait(0.5); check(m.timer?.done == false, "a new timer replaces the old one")
    withExtendedLifetime(keeper) {}
}
// Meetings
func link(_ s: String?...) -> String? { MeetingLink.find(in: s)?.absoluteString }
check(link(nil, "Room 4", "Dial in: https://zoom.us/u/abc\nJoin: https://us02web.zoom.us/j/123?pwd=x1\nHelp") == "https://us02web.zoom.us/j/123?pwd=x1", "Zoom join link picked over the phone page")
check(link("Join with Google Meet: https://meet.google.com/abc-defg-hij\nMore: https://support.google.com/a") == "https://meet.google.com/abc-defg-hij", "Google Meet link")
check(link("Click <https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%7d> here")?.hasPrefix("https://teams.microsoft.com/l/meetup-join/") == true, "Teams link")
check(link("https://zoom.us.evil.com/j/1", "https://notzoom.us/j/1", "http://zoom.us/j/1", "https://zoom.us@evil.com/j/1", "https://example.com") == nil, "lookalike and insecure links ignored")
do {
    let call = URL(string: "https://zoom.us/j/1")
    var a = event("a", 13, 14), b = event("b", 13, 14); b.link = call
    let one = day + 13 * 3600
    func pick(_ now: Date, _ hidden: Set<String> = []) -> String? { DayEvent.meeting(in: [a, b, event("holiday", 0, 24, true)], now: now, dismissed: hidden)?.id }
    check(pick(one - 301) == nil && pick(one - 300) == "b", "countdown starts 5 minutes before, meetings with a link first")
    check(pick(one - 60, ["b"]) == "a" && pick(one - 60, ["a", "b"]) == nil, "hidden meetings stay hidden")
    check(pick(one + 299) == "b" && pick(one + 301) == nil && pick(one + 1, ["b"]) == nil, "goes away after the start")
    check([300, 241, 61, 60, 5, 0, -9].map { a.countdown(at: one - $0) } == ["5 min", "5 min", "2 min", "1:00", "0:05", "Now", "Now"], "meeting countdown text")
    a.link = nil
    let m = IslandModel(), ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32))
    m.meeting = b; m.timer = Countdown(seconds: 60, now: Date())
    check(ui.mode(m) == .meeting, "a meeting shows ahead of a timer")
    ui.hovering = true; check(ui.mode(m) == .meetingOpen, "hover shows Join")
    m.call = .active(ActiveCall(name: "", appName: "", bundleID: "", since: Date())); check(ui.mode(m) == .callOpen, "a call beats a meeting")
}
// Battery
do {
    func at(_ level: Int, _ plugged: Bool, _ charging: Bool = false) -> PowerState { .init(level: level, pluggedIn: plugged, charging: charging) }
    var t = PowerTracker()
    check(t.update(at(50, true, true)) == nil, "nothing shows at launch")
    check(t.update(at(50, false)) == nil && t.update(at(21, false)) == nil, "unplugging and normal use stay quiet")
    check(t.update(at(20, false))?.text == "Low battery" && t.update(at(19, false)) == nil, "warns once at 20%")
    check(t.update(at(8, false)) != nil && t.update(at(5, false)) != nil, "warns again at 10% and 5%, even after a jump")
    check(t.update(at(5, true, true))?.text == "Charging" && t.update(at(6, true, true)) == nil, "plugging in shows once")
    check(PowerNotice(state: at(80, true)).text == "Plugged in" && PowerNotice(state: at(100, true)).text == "Charged", "held and full batteries described")
    let m = IslandModel(), ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32))
    let power = Power(model: m)
    check(m.power == nil && ui.mode(m) == .idle, "real battery read without a notice")
    power.preview(low: false); check(ui.mode(m) == .power, "charging shows")
    ui.hovering = true; check(ui.mode(m) == .musicOpen, "an open panel is left alone")
    ui.hovering = false; m.siriActive = true; check(ui.mode(m) == .siri, "Siri comes first")
    m.siriActive = false
    RunLoop.main.run(until: Date() + 4.3); check(ui.mode(m) == .idle, "charging goes away by itself")
}
// Headphones
do {
    let json = Data("""
    {"SPBluetoothDataType":[{"device_connected":[{"Speaker":{"device_address":"00:00:00:00:00:01","device_minorType":"Speaker"}},
    {"Renamed":{"device_address":"AA:BB:CC:DD:EE:FF","device_minorType":"Headphones","device_vendorID":"0x004C","device_productID":"0x2024",
    "device_batteryLevelLeft":"85%","device_batteryLevelRight":"80 %","device_batteryLevelCase":"15%"}}],
    "device_not_connected":[{"Old":{"device_address":"00:00:00:00:00:02","device_batteryLevelMain":"50%"}}]}]}
    """.utf8)
    let pods = Headphones(address: Headphones.normal("aa-bb-cc-dd-ee-ff"), name: "Renamed"), rich = pods.detailed(from: json)
    check(rich.icon == "airpods.pro" && rich.batteries.map(\.level) == [85, 80, 15], "AirPods recognised, with batteries")
    check(Headphones(address: "00:00:00:00:00:01", name: "Box").detailed(from: json).icon == "hifispeaker.fill", "speaker recognised")
    check(Headphones(address: "00:00:00:00:00:02", name: "Old").detailed(from: json).batteries.isEmpty && pods.detailed(from: Data()) == pods, "missing details are fine")
    check(Headphones.icon(name: "WH-1000XM5", type: "Headset") == "headphones" && Headphones.icon(name: "Airdopes 141", type: "Headset") == "earbuds", "other brands get a fitting icon")
    let icons = ["airpods", "airpods.gen3", "airpods.gen4", "airpods.pro", "airpods.max", "earbuds", "headphones", "hifispeaker.fill"]
    check(icons.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "every icon exists")
    var t = ConnectionTracker()
    let box = Headphones(address: "1", name: "Box")
    check(t.update([box], now: t0) == nil, "already connected at launch stays quiet")
    check(t.update([box, pods], now: t0 + 10)?.name == "Renamed" && t.update([box, pods], now: t0 + 11) == nil, "a new connection shows once")
    check(t.update([box], now: t0 + 20) == nil && t.update([box, pods], now: t0 + 22) == nil, "a brief dropout stays quiet")
    _ = t.update([box], now: t0 + 30); check(t.update([box, pods], now: t0 + 60) != nil, "a real reconnection shows")
    let live = HeadphoneWatcher.connected()
    print("     Bluetooth sound now:", live.map { HeadphoneWatcher.details(of: $0) }.map { "\($0.name) \($0.icon) \($0.batteries.map(\.level))" })
    let m = IslandModel(), ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32)), watcher = HeadphoneWatcher(model: m)
    RunLoop.main.run(until: Date() + 0.3); check(m.headphones == nil, "nothing shows at launch")
    watcher.preview(); check(ui.mode(m) == .headphones, "headphones show")
    m.dismissHeadphones(); check(ui.mode(m) == .idle, "a click hides them")
}
// Shelf
let fm = FileManager.default
let desk = URL(fileURLWithPath: fm.currentDirectoryPath).appending(path: "build/shelf-test")
try? fm.removeItem(at: desk)
try! fm.createDirectory(at: desk, withIntermediateDirectories: true)
func file(_ name: String, in folder: URL = desk) -> URL {
    let url = folder.appending(path: name)
    try! Data("hello \(name)".utf8).write(to: url)
    return url
}
do {
    let suite = "local.dynamicisland.tests", defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    let copies = desk.appending(path: "copies"), a = file("a.txt"), b = file("b.txt"), c = file("c.txt")
    let m = IslandModel(), shelf = Shelf(model: m, defaults: defaults, folder: copies)
    func names(_ m: IslandModel) -> [String] { m.shelf.map(\.url.lastPathComponent) }
    m.dropFiles([a, b, a]); m.dropFiles([b, c])
    check(names(m) == ["a.txt", "b.txt", "c.txt"], "files added once each")
    try! fm.moveItem(at: a, to: desk.appending(path: "renamed.txt")); try! fm.removeItem(at: b)
    m.refreshShelf(); check(names(m) == ["renamed.txt", "c.txt"], "follows a renamed file, lets go of a deleted one")
    let temp = file("shot-\(UUID().uuidString).txt", in: fm.temporaryDirectory)
    m.dropFiles([temp]); try! fm.removeItem(at: temp); m.refreshShelf()
    check(m.shelf.count == 3 && (try? String(contentsOf: m.shelf[2].url, encoding: .utf8))?.hasPrefix("hello shot") == true, "a temporary file is kept safe")
    let again = IslandModel(), second = Shelf(model: again, defaults: defaults, folder: copies)
    check(names(again) == names(m), "remembered after a restart")
    m.removeFiles([m.shelf[0].id]); check(names(m).first == "c.txt" && fm.fileExists(atPath: desk.appending(path: "renamed.txt").path), "removing never deletes the file")
    shelf.drag.finished([m.shelf[0].id], false); check(m.shelf.count == 2, "a cancelled drag keeps the file")
    shelf.drag.finished([m.shelf[0].id], true); check(m.shelf.count == 1, "a finished drag takes it off the shelf")
    m.removeFiles(Set(m.shelf.map(\.id)))
    let third = Shelf(model: IslandModel(), defaults: defaults, folder: copies)
    check((try? fm.contentsOfDirectory(atPath: copies.path)) == [] && fm.fileExists(atPath: c.path), "unused copies cleared, your files untouched")
    withExtendedLifetime((second, third)) {}

    let board = NSPasteboard(name: .init("island-test"))
    board.clearContents(); board.writeObjects([c as NSURL, URL(string: "https://example.com")! as NSURL])
    check(DropView.files(on: board).map(\.lastPathComponent) == ["c.txt"], "only files are read from a drop"); board.releaseGlobally()

    var d = IncomingDrag(count: 5)
    check(!d.update(buttonDown: true, count: 5) { true } && d.update(buttonDown: true, count: 6) { true }, "file drag noticed")
    check(!d.update(buttonDown: false, count: 6) { true } && !d.update(buttonDown: true, count: 6) { true } && !d.update(buttonDown: true, count: 7) { false }, "other drags ignored")

    let ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32))
    m.filesIncoming = true; check(ui.mode(m) == .idle, "far away files change nothing")
    ui.hovering = true; check(ui.mode(m) == .shelfOpen, "opens for files on any page")
    m.filesIncoming = false; m.page = .shelf; ui.hovering = false; check(ui.mode(m) == .idle, "an empty shelf stays small")
    m.dropFiles([c]); check(ui.mode(m) == .shelf, "a shelf with files shows")

    // Real clicks and the start of a drag, sent to the island's own view.
    var opened: [String] = []
    m.dragFiles = { items, _, _ in opened = items.map(\.url.lastPathComponent) }
    m.dropFiles([desk.appending(path: "renamed.txt")]); ui.hovering = true
    let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 230), styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView = IslandHostingView(rootView: IslandView(model: m, ui: ui))
    NSApplication.shared.setActivationPolicy(.accessory)
    w.orderFrontRegardless() // hidden windows ignore clicks
    RunLoop.main.run(until: Date() + 0.6)
    func handles(_ v: NSView) -> [DragHandleView] { (v as? DragHandleView).map { [$0] } ?? v.subviews.flatMap(handles) }
    func send(_ type: NSEvent.EventType, _ p: NSPoint) {
        w.sendEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    let found = handles(w.contentView!)
    check(found.map(\.items.count).sorted() == [1, 1, 2], "each file and All can be dragged")
    if let all = found.first(where: { $0.items.count == 2 }), let one = found.first(where: { $0.items.first?.url.lastPathComponent == "c.txt" && $0.items.count == 1 }) {
        for (handle, names) in [(one, ["c.txt"]), (all, ["c.txt", "renamed.txt"])] {
            let mid = handle.convert(NSPoint(x: handle.bounds.midX, y: handle.bounds.midY), to: nil)
            send(.leftMouseDown, mid); send(.leftMouseDragged, NSPoint(x: mid.x + 9, y: mid.y)); send(.leftMouseUp, mid)
            check(opened == names, "dragging takes \(names.count) file(s)")
        }
        let corner = one.convert(NSPoint(x: one.bounds.maxX - 8, y: one.bounds.maxY - 8), to: nil)
        send(.leftMouseDown, corner); send(.leftMouseUp, corner)
        check(names(m) == ["renamed.txt"], "the corner button removes a file")
    }
    w.close()
    defaults.removePersistentDomain(forName: suite)
}
// Volume and brightness
do {
    var v = VolumeTracker()
    check(v.update(0.5, muted: false, now: t0) == nil, "volume quiet at launch")
    check(v.update(0.5, muted: false, now: t0 + 1) == nil && v.update(0.5625, muted: false, now: t0 + 2)?.value == 0.5625, "volume change shows")
    check(v.update(0.5625, muted: true, now: t0 + 3)?.icon == "speaker.slash.fill", "mute shows")
    v.deviceChanged(now: t0 + 4)
    check(v.update(0.2, muted: false, now: t0 + 4) == nil && v.update(0.3, muted: false, now: t0 + 5) == nil, "changing speakers stays quiet")
    check(v.update(0.4, muted: false, now: t0 + 7) != nil, "then volume shows again")

    var b = BrightnessTracker(), shown = 0
    for i in 0..<100 where b.update(0.3 + Double(i) * 0.004, now: t0 + Double(i) * 0.2) != nil { shown += 1 }
    check(shown == 0, "slow automatic brightness ignored")
    b = BrightnessTracker()
    check(b.update(0.5, now: t0) == nil && b.update(0.5625, now: t0 + 0.2) != nil, "a brightness key shows")
    check(b.update(0.5625, now: t0 + 0.4) == nil && b.update(0.578, now: t0 + 1.2) != nil, "small steps show while the bar is up")
    b = BrightnessTracker()
    let eased = [0.5, 0.515, 0.535, 0.55, 0.5625].enumerated().compactMap { b.update($1, now: t0 + Double($0) * 0.1) }
    check(eased.last?.value == 0.5625, "a gliding key press shows")
    check(b.update(0.9, now: t0 + 60) == nil, "waking up stays quiet")
    let icons = [0, 0.2, 0.5, 0.9].flatMap { [LevelNotice(kind: .volume, value: $0).icon, LevelNotice(kind: .brightness, value: $0).icon] }
    check(icons.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "every level icon exists")

    let m = IslandModel(), ui = IslandUI(hasNotch: true, notch: CGSize(width: 185, height: 32)), levels = Levels(model: m)
    print("     brightness now:", Levels.screenBrightness() ?? "none")
    RunLoop.main.run(until: Date() + 0.7); check(m.level == nil, "real levels read without a notice")
    levels.show(LevelNotice(kind: .volume, value: 0.5)); check(ui.mode(m) == .level, "level shows")
    ui.hovering = true; check(ui.mode(m) == .musicOpen, "an open panel is left alone"); ui.hovering = false
    RunLoop.main.run(until: Date() + 1.9); check(ui.mode(m) == .idle, "level goes away by itself")
}
check(clock(65) == "1:05" && clock(3725) == "1:02:05", "clock format")

try? fm.removeItem(at: desk)
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
