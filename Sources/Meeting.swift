import Foundation
import SwiftUI

/// Finds the link that joins a video call in an event's text. Anyone can send
/// an invitation, so only secure links to known meeting services count.
enum MeetingLink {
    static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            let links = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url)
            if let link = links.first(where: { service($0) != nil }) { return link }
        }
        return nil
    }

    /// The service's name, or nil when the link does not join a meeting.
    static func service(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", url.user == nil, let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased()
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func starts(_ prefixes: String...) -> Bool { prefixes.contains { path.hasPrefix($0) } }
        // Invitations also link to phone numbers, help and settings pages.
        if on("zoom.us") || on("zoom.com") { return starts("/j/", "/my/", "/w/", "/s/", "/test") ? "Zoom" : nil }
        if host == "meet.google.com" {
            return path.range(of: "^/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/.+)", options: .regularExpression) != nil ? "Google Meet" : nil
        }
        if host == "teams.microsoft.com" || host == "teams.live.com" { return starts("/l/meetup-join/", "/meet/") ? "Teams" : nil }
        if on("webex.com") { return path.contains("/j.php") || starts("/meet/", "/join/") ? "Webex" : nil }
        if host == "facetime.apple.com" { return starts("/join") ? "FaceTime" : nil }
        if host == "call.whatsapp.com" { return "WhatsApp" }
        return nil
    }
}

extension DayEvent {
    /// The event to count down to: from 5 minutes before it starts until it
    /// starts, or until 5 minutes after when there is a call to join.
    static func meeting(in events: [DayEvent], now: Date, dismissed: Set<String>) -> DayEvent? {
        events.filter {
            let wait = $0.start.timeIntervalSince(now)
            return !$0.allDay && !dismissed.contains($0.id) && $0.end > now && wait <= 300 && wait > ($0.link == nil ? 0 : -300)
        }.min { ($0.start, $0.link == nil ? 1 : 0) < ($1.start, $1.link == nil ? 1 : 0) }
    }

    func countdown(at now: Date) -> String {
        let left = (start.timeIntervalSince(now) - 0.05).rounded(.up)
        if left <= 0 { return "Now" }
        return left > 60 ? "\(Int((left / 60).rounded(.up))) min" : clock(left)
    }
}

extension Color { static let meeting = Color(red: 0.4, green: 0.74, blue: 1) }

struct MeetingCountdown: View {
    let event: DayEvent
    var sentence = false
    var body: some View {
        TimelineView(.periodic(from: event.start - 600, by: 1)) { context in
            let text = event.countdown(at: context.date)
            Text(!sentence ? text : text == "Now" ? "Started" : "In \(text)").monospacedDigit()
        }
    }
}

struct JoinButton: View {
    let event: DayEvent
    var small = false
    let action: (DayEvent) -> Void
    var body: some View {
        Button { action(event) } label: {
            Text("Join").font(.system(size: small ? 12 : 14, weight: .semibold)).foregroundStyle(.black)
                .frame(width: small ? 48 : 66, height: small ? 24 : 38)
                .background(Color.meeting, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(PressStyle()).accessibilityLabel("Join \(event.title)").help(event.link?.host ?? "Join")
    }
}
