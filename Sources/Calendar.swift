import AppKit
import EventKit
import SwiftUI

struct DayEvent: Equatable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var allDay: Bool
    var color: Color = .red
    var link: URL?

    /// What is on now or next, today and tomorrow, with timed events first each day.
    static func upcoming(_ events: [DayEvent], now: Date, calendar: Calendar = .current) -> [DayEvent] {
        events.filter { $0.end > now }.sorted {
            let a = calendar.startOfDay(for: max($0.start, now)), b = calendar.startOfDay(for: max($1.start, now))
            if a != b { return a < b }
            if $0.allDay != $1.allDay { return !$0.allDay }
            return $0.start < $1.start
        }
    }

    func when(now: Date, calendar: Calendar = .current) -> String {
        let tomorrow = calendar.startOfDay(for: start) > calendar.startOfDay(for: now)
        if allDay { return tomorrow ? "Tomorrow" : "All day" }
        if start <= now { return "Now" }
        let time = start.formatted(date: .omitted, time: .shortened)
        return tomorrow ? "Tomorrow \(time)" : time
    }
}

/// Reads events from the Calendar app, after asking for permission.
final class CalendarFeed {
    private let model: IslandModel
    private let store = EKEventStore()
    private var timer: Timer?
    private var meetingTimer: Timer?
    private var dismissed: Set<String> = []
    private var preview: DayEvent?

    init(model: IslandModel) {
        self.model = model
        model.allowCalendar = { [weak self] in self?.ask() }
        model.openCalendar = {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calendar.app"), configuration: .init())
        }
        model.dismissMeeting = { [weak self] in
            self?.dismissed.insert($0.id)
            self?.updateMeeting()
        }
        model.joinMeeting = { [weak model] in
            guard let link = $0.link, MeetingLink.service(link) != nil else { return }
            NSWorkspace.shared.open(link)
            model?.dismissMeeting($0)
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        timer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.refresh() }
        meetingTimer = .scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.updateMeeting() }
        meetingTimer?.tolerance = 1
        refresh()
    }

    /// A pretend meeting that starts in a little over a minute. Join opens Zoom's test page.
    func previewMeeting() {
        let start = Date() + 75
        preview = DayEvent(id: "preview\(start.timeIntervalSince1970)", title: "Preview Meeting", start: start, end: start + 45,
                           allDay: false, link: URL(string: "https://zoom.us/test"))
        updateMeeting()
    }

    private func updateMeeting() {
        let meeting = DayEvent.meeting(in: model.events + [preview].compactMap { $0 }, now: Date(), dismissed: dismissed)
        if model.meeting != meeting { model.meeting = meeting }
    }

    private func ask() {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            store.requestFullAccessToEvents { [weak self] _, _ in DispatchQueue.main.async { self?.refresh() } }
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
        }
    }

    private func refresh() {
        let allowed = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        if model.calendarAllowed != allowed { model.calendarAllowed = allowed }
        defer { updateMeeting() }
        guard allowed else {
            if !model.events.isEmpty { model.events = [] }
            return
        }
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        let end = Calendar.current.date(byAdding: .day, value: 2, to: today) ?? now
        let found = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
            .filter { event in
                event.status != .canceled
                    && !(event.attendees ?? []).contains { $0.isCurrentUser && $0.participantStatus == .declined }
            }
            .map { DayEvent(id: "\($0.eventIdentifier ?? "")\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Event",
                            start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay, color: Color(nsColor: $0.calendar.color),
                            link: MeetingLink.find(in: [$0.url?.absoluteString, $0.location, $0.notes])) }
        let events = DayEvent.upcoming(found, now: now)
        if model.events != events { model.events = events }
    }
}
