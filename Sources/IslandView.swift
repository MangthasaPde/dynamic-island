import SwiftUI

enum IslandMode: Equatable {
    case idle, music, musicOpen, calendar, calendarOpen, timer, timerOpen, timerDone, meeting, meetingOpen, level, power, headphones, shelf, shelfOpen, siri, ringing, call, callOpen
}

/// Per-screen state: each display has its own shape and hover.
final class IslandUI: ObservableObject {
    @Published var hovering = false
    let hasNotch: Bool
    let notch: CGSize

    init(hasNotch: Bool, notch: CGSize) {
        self.hasNotch = hasNotch
        self.notch = notch
    }

    func mode(_ m: IslandModel) -> IslandMode {
        if case .ringing = m.call { return .ringing }
        if m.filesIncoming, hovering { return .shelfOpen }
        if m.timer?.done == true { return .timerDone }
        if m.siriActive { return .siri }
        if m.level != nil, !hovering { return .level }
        if m.power != nil, !hovering { return .power } // brief, and never covers an open panel
        switch m.call {
        case .ringing: return .ringing
        case .active: return hovering ? .callOpen : .call
        case .none:
            if m.headphones != nil { return .headphones }
            if m.meeting != nil { return hovering ? .meetingOpen : .meeting }
            if hovering {
                switch m.page {
                case .music: return .musicOpen
                case .calendar: return .calendarOpen
                case .timer: return .timerOpen
                case .shelf: return .shelfOpen
                }
            }
            if m.timer != nil { return .timer } // stays in view whichever page is picked
            if m.page == .calendar { return .calendar }
            if m.page == .shelf, !m.shelf.isEmpty { return .shelf }
            return m.showsMusic ? .music : .idle
        }
    }

    /// Beside a notch, the small music island only grows to the left.
    func offset(_ mode: IslandMode) -> CGFloat { hasNotch && mode == .music ? -22 : 0 }

    func size(_ mode: IslandMode) -> CGSize {
        switch mode {
        case .idle: return hasNotch ? notch : CGSize(width: notch.width, height: 0)
        case .music: return CGSize(width: hasNotch ? notch.width + 44 : 44, height: notch.height)
        case .call, .calendar, .timer, .meeting, .shelf, .siri: return CGSize(width: notch.width + 128, height: notch.height)
        case .power, .level: return CGSize(width: notch.width + 196, height: notch.height)
        case .musicOpen, .calendarOpen, .timerOpen, .shelfOpen: return CGSize(width: 410, height: notch.height + 134)
        case .ringing, .callOpen, .timerDone, .meetingOpen, .headphones: return CGSize(width: 410, height: notch.height + 76)
        }
    }
}

/// Black shape that flares into the top edge of the screen like the notch.
struct NotchShape: Shape {
    var top: CGFloat
    var bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(top, bottom) }
        set { top = newValue.first; bottom = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        let b = min(bottom, r.height / 2), t = min(top, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX - t, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + t), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - b))
        p.addQuadCurve(to: CGPoint(x: r.minX + b, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - b, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - b), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + t))
        p.addQuadCurve(to: CGPoint(x: r.maxX + t, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct IslandView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var ui: IslandUI
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mode = ui.mode(model)
        let size = ui.size(mode)
        let open = size.height > ui.notch.height
        let shape = NotchShape(top: open ? 10 : 5, bottom: open ? 28 : 11)
        // One black shape grows and shrinks. Once open it melts away to show
        // the glass beneath, and it turns solid again before shrinking.
        ZStack {
            GlassSurface(radius: 28, notchHeight: ui.notch.height)
                .shadow(color: .black.opacity(open ? 0.3 : 0), radius: 12, y: 5)
            shape.fill(.black)
                .animation(open ? .easeInOut(duration: 0.28).delay(0.1) : .easeOut(duration: 0.08)) {
                    $0.opacity(open ? 0 : 1) // only the fade, so the shape keeps the spring
                }
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            Color.clear.overlay(alignment: .top) { ZStack(alignment: .top) {
                content(mode)
                    .frame(width: size.width, height: size.height)
                    .id(mode)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)),
                                            removal: .opacity.animation(.easeOut(duration: 0.08))))
                if mode == .musicOpen || mode == .calendarOpen || mode == .timerOpen || mode == .shelfOpen {
                    TabStrip(model: model).frame(width: size.width, height: ui.notch.height)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)),
                                                removal: .opacity.animation(.easeOut(duration: 0.08))))
                }
            } }.clipShape(NotchShape(top: 0, bottom: open ? 28 : 11))
        }
        .offset(x: ui.offset(mode))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.86), value: mode)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    @ViewBuilder private func content(_ mode: IslandMode) -> some View {
        switch mode {
        case .idle: Color.clear
        case .music:
            Artwork(image: model.artwork, size: 22, radius: 5)
                .padding(.leading, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .musicOpen:
            Group {
                if let track = model.track { MusicPanel(model: model, track: track) } else { empty }
            }.padding(.top, ui.notch.height)
        case .calendar:
            let next = model.events.first { !$0.allDay }
            HStack {
                Image(systemName: "calendar").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.42, blue: 0.38))
                Spacer()
                Text(Self.smallCalendarText(next, now: Date())).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }.padding(.horizontal, 12)
        case .calendarOpen:
            CalendarPanel(model: model).padding(.top, ui.notch.height)
        case .timer:
            if let timer = model.timer {
                HStack {
                    if timer.pausedWith != nil {
                        Image(systemName: "pause.fill").font(.system(size: 12))
                    } else {
                        TimerRing(timer: timer, size: 15, line: 2.5)
                    }
                    Spacer()
                    TimerText(timer: timer).font(.system(size: 12, weight: .semibold))
                }.foregroundStyle(Color.timer).padding(.horizontal, 14)
            }
        case .timerOpen:
            TimerPanel(model: model).padding(.top, ui.notch.height)
        case .timerDone:
            if let timer = model.timer {
                CallRow(name: "Time's up", icon: "timer", color: .timer) {
                    Text("\(Int(timer.total / 60)) min timer")
                } buttons: {
                    RoundButton(label: "Start again", icon: "arrow.clockwise", color: .white.opacity(0.18)) { model.startTimer(timer.total) }
                    RoundButton(label: "Stop", icon: "checkmark", color: .timer.opacity(0.85), action: model.stopTimer)
                }.padding(.top, ui.notch.height)
            }
        case .meeting:
            if let event = model.meeting {
                HStack {
                    Image(systemName: event.link == nil ? "calendar" : "video.fill").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    MeetingCountdown(event: event).font(.system(size: 12, weight: .semibold))
                }.foregroundStyle(Color.meeting).padding(.horizontal, 12)
            }
        case .meetingOpen:
            if let event = model.meeting {
                CallRow(name: event.title, icon: event.link == nil ? "calendar" : "video.fill", color: .meeting) {
                    HStack(spacing: 4) {
                        MeetingCountdown(event: event, sentence: true)
                        if let link = event.link, let service = MeetingLink.service(link) { Text("· \(service)") }
                    }
                } buttons: {
                    RoundButton(label: "Hide this meeting", icon: "xmark", color: .white.opacity(0.18), size: 32) { model.dismissMeeting(event) }
                    if event.link != nil { JoinButton(event: event, action: model.joinMeeting) }
                }.padding(.top, ui.notch.height)
            }
        case .shelf:
            HStack {
                Image(systemName: "tray.full.fill").font(.system(size: 13))
                Spacer()
                Text("\(model.shelf.count) file\(model.shelf.count == 1 ? "" : "s")").font(.system(size: 12, weight: .semibold))
            }.foregroundStyle(Color.shelf).padding(.horizontal, 12)
        case .shelfOpen:
            ShelfPanel(model: model).padding(.top, ui.notch.height)
        case .headphones:
            if let headphones = model.headphones {
                HeadphonesRow(headphones: headphones).padding(.top, ui.notch.height)
                    .onTapGesture(perform: model.dismissHeadphones)
            }
        case .level:
            if let level = model.level { LevelRow(notice: level) }
        case .power:
            if let notice = model.power { PowerRow(notice: notice).id(notice.low) }
        case .siri:
            HStack {
                SiriOrb(size: 18, spinning: true)
                Spacer()
                Text("Siri").font(.system(size: 12, weight: .semibold))
            }.padding(.horizontal, 16)
        case .ringing:
            if case .ringing(let call) = model.call {
                CallRow(name: call.name, icon: "phone.arrow.down.left.fill") {
                    Text(call.detail)
                } buttons: {
                    RoundButton(label: "Decline", icon: "phone.down.fill", color: .red, action: model.declineCall)
                    RoundButton(label: "Accept", icon: "phone.fill", color: .green, action: model.acceptCall)
                }.padding(.top, ui.notch.height)
            }
        case .call:
            if case .active(let call) = model.call {
                HStack {
                    Image(systemName: "phone.fill").font(.system(size: 13))
                    Spacer()
                    CallTimer(since: call.since).font(.system(size: 12, weight: .semibold))
                }.foregroundStyle(.green).padding(.horizontal, 14)
            }
        case .callOpen:
            if case .active(let call) = model.call {
                CallRow(name: call.name, icon: "phone.fill") {
                    HStack(spacing: 4) { Text(call.appName); Text("·"); CallTimer(since: call.since) }
                } buttons: {
                    RoundButton(label: "Open \(call.appName)", icon: "arrow.up.forward", color: .white.opacity(0.18),
                                action: model.openCallApp)
                    if model.canEndCall {
                        RoundButton(label: "End call", icon: "phone.down.fill", color: .red, action: model.endCall)
                    }
                }.padding(.top, ui.notch.height)
            }
        }
    }

    /// Today's next event time, or the date when nothing is left today.
    static func smallCalendarText(_ event: DayEvent?, now: Date) -> String {
        guard let event, Calendar.current.isDate(max(event.start, now), inSameDayAs: now) else {
            return now.formatted(.dateTime.weekday(.abbreviated)) + " " + now.formatted(.dateTime.day())
        }
        return event.start <= now ? "Now" : event.start.formatted(date: .omitted, time: .shortened)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Text("Nothing playing").font(.system(size: 14, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(MusicApp.allCases.filter { $0.url != nil }, id: \.self) { app in
                    Button { model.openMusic(app) } label: {
                        Text("Open \(app.name)").font(.system(size: 13, weight: .medium))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(.white.opacity(0.16), in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(PressStyle())
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat
    var body: some View {
        ZStack {
            Color.white.opacity(0.14)
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.45))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Music bars. Only for the open island: anything moving on glass makes
/// macOS redraw the blur constantly, which costs a lot of power.
struct Bars: View {
    let playing: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        BarsLayer(playing: playing, moving: playing && !reduceMotion, color: NSColor(color))
            .frame(width: 20, height: 16).accessibilityHidden(true)
    }
}

private struct BarsLayer: NSViewRepresentable {
    let playing: Bool
    let moving: Bool
    let color: NSColor
    func makeNSView(context: Context) -> BarsNSView { BarsNSView(frame: .init(x: 0, y: 0, width: 20, height: 16)) }
    func updateNSView(_ view: BarsNSView, context: Context) { view.update(playing: playing, moving: moving, color: color) }
}

private final class BarsNSView: NSView {
    private let bars = (0..<4).map { _ in CALayer() }
    private var moving = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (i, bar) in bars.enumerated() {
            bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: 3)
            bar.position = CGPoint(x: 3.75 + 4.5 * CGFloat(i), y: 8)
            bar.cornerRadius = 1.25
            layer?.addSublayer(bar)
        }
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { restart() }
    }

    func update(playing: Bool, moving: Bool, color: NSColor) {
        for (bar, height) in zip(bars, [8, 14, 10, 5] as [CGFloat]) {
            bar.backgroundColor = color.cgColor
            bar.bounds.size.height = playing ? height : 3
        }
        guard moving != self.moving else { return }
        self.moving = moving
        restart()
    }

    private func restart() {
        for (i, bar) in bars.enumerated() {
            bar.removeAllAnimations()
            guard moving else { continue }
            let a = CAKeyframeAnimation(keyPath: "bounds.size.height")
            let heights: [[CGFloat]] = [[5, 13, 7, 15, 5], [12, 5, 15, 8, 12], [7, 15, 5, 11, 7], [14, 7, 12, 4, 14]]
            a.values = heights[i]
            a.duration = 1.0 + Double(i) * 0.17
            a.calculationMode = .cubic
            a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            bar.add(a, forKey: "bounce")
        }
    }
}

struct CallTimer: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { Text(clock($0.date.timeIntervalSince(since))).monospacedDigit() }
    }
}

struct MusicPanel: View {
    let model: IslandModel
    let track: Track
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Artwork(image: model.artwork, size: 52, radius: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.82)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Bars(playing: track.isPlaying, color: model.accent)
            }
            .contentShape(Rectangle())
            .onTapGesture { model.openMusic(model.musicApp) }
            .help("Open \(model.musicApp.name)")
            Scrubber(track: track, color: model.accent, seek: model.seek)
            HStack(spacing: 30) {
                control("Previous", "backward.fill", 16, model.previous)
                control(track.isPlaying ? "Pause" : "Play", track.isPlaying ? "pause.fill" : "play.fill", 22, model.playPause)
                control("Next", "forward.fill", 16, model.next)
            }
        }
        .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 10)
        .frame(maxHeight: .infinity)
    }

    private func control(_ label: String, _ icon: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size)).frame(width: 36, height: 28).contentShape(Rectangle())
        }.buttonStyle(PressStyle()).accessibilityLabel(label).help(label)
    }
}

struct Scrubber: View {
    let track: Track
    let color: Color
    let seek: (Double) -> Void
    @State private var dragging: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = max(track.duration, 1)
            let position = dragging ?? track.position(at: context.date)
            HStack(spacing: 8) {
                Text(clock(position)).frame(width: 36, alignment: .leading)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(color).frame(width: geo.size.width * min(position / duration, 1))
                    }
                    .frame(height: 5).frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { dragging = min(max($0.location.x / geo.size.width, 0), 1) * duration }
                        .onEnded { _ in
                            if let dragging { seek(dragging) }
                            dragging = nil
                        })
                }.frame(height: 16)
                Text("-" + clock(duration - position)).frame(width: 40, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .medium)).monospacedDigit()
            .foregroundStyle(.white.opacity(0.82))
        }
    }
}

struct CallRow<Detail: View, Buttons: View>: View {
    let name: String
    let icon: String
    var color = Color.green
    @ViewBuilder let detail: Detail
    @ViewBuilder let buttons: Buttons
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 17)).foregroundStyle(color)
                .frame(width: 44, height: 44).background(color.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                detail.font(.system(size: 12)).foregroundStyle(.white.opacity(0.82)).lineLimit(1)
            }
            Spacer(minLength: 8)
            buttons
        }
        .padding(.horizontal, 20).padding(.bottom, 6)
        .frame(maxHeight: .infinity)
    }
}

struct RoundButton: View {
    let label: String
    let icon: String
    let color: Color
    var size: CGFloat = 42
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.38, weight: .semibold))
                .frame(width: size, height: size).background(color, in: Circle()).contentShape(Circle())
        }.buttonStyle(PressStyle()).accessibilityLabel(label).help(label)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
