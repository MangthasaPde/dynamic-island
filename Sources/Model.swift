import AppKit
import SwiftUI

struct Track: Equatable {
    var id: String
    var title: String
    var artist: String
    var duration: Double
    var position: Double
    var measuredAt: Date
    var isPlaying: Bool

    func position(at date: Date) -> Double {
        let p = isPlaying ? position + date.timeIntervalSince(measuredAt) : position
        return min(max(p, 0), max(duration, 0))
    }
}

struct IncomingCall: Equatable {
    var name: String
    var detail: String
}

struct ActiveCall: Equatable {
    var name: String
    var appName: String
    var bundleID: String
    var since: Date
}

enum CallState: Equatable {
    case none
    case ringing(IncomingCall)
    case active(ActiveCall)
}

enum IslandPage: String { case music, calendar, timer, shelf }

final class IslandModel: ObservableObject {
    @Published var page = IslandPage.music
    @Published var events: [DayEvent] = []
    @Published var meeting: DayEvent?
    @Published var calendarAllowed = false
    @Published var timer: Countdown?
    @Published var timerMinutes = 25
    @Published var level: LevelNotice?
    @Published var power: PowerNotice?
    @Published var headphones: Headphones?
    @Published var shelf: [ShelfItem] = []
    @Published var filesIncoming = false
    var draggingOut = false
    @Published var siriActive = false
    @Published var track: Track?
    @Published var musicApp = MusicApp.spotify
    @Published var artwork: NSImage?
    @Published var accent: Color = .green
    @Published var showsMusic = false
    @Published var call: CallState = .none
    @Published var canEndCall = false

    var playPause: () -> Void = {}
    var next: () -> Void = {}
    var previous: () -> Void = {}
    var seek: (Double) -> Void = { _ in }
    var openMusic: (MusicApp) -> Void = { _ in }
    var callSiri: () -> Void = {}
    var allowCalendar: () -> Void = {}
    var openCalendar: () -> Void = {}
    var joinMeeting: (DayEvent) -> Void = { _ in }
    var dismissMeeting: (DayEvent) -> Void = { _ in }
    var dismissHeadphones: () -> Void = {}
    var dropFiles: ([URL]) -> Void = { _ in }
    var removeFiles: (Set<UUID>) -> Void = { _ in }
    var refreshShelf: () -> Void = {}
    var dragFiles: ([ShelfItem], NSView, NSEvent) -> Void = { _, _, _ in }
    var dragFinished: () -> Void = {}
    var startTimer: (Double) -> Void = { _ in }
    var pauseTimer: () -> Void = {}
    var stopTimer: () -> Void = {}
    var acceptCall: () -> Void = {}
    var declineCall: () -> Void = {}
    var endCall: () -> Void = {}
    var openCallApp: () -> Void = {}
}

func clock(_ seconds: Double) -> String {
    let s = max(0, Int(seconds))
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}
