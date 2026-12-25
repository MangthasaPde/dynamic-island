import Foundation

struct AudioProcess {
    var bundleID: String
    var input: Bool
    var output: Bool
}

/// Decides when a call starts and ends. A call app that uses the microphone
/// and the speaker together is in a call; recording a voice note is not.
struct CallTracker {
    static let apps: [(prefix: String, name: String, open: String)] = [
        ("com.apple.avconferenced", "FaceTime / iPhone", "com.apple.FaceTime"),
        ("com.apple.FaceTime", "FaceTime", "com.apple.FaceTime"),
        ("com.apple.mobilephone", "Phone", "com.apple.mobilephone"),
        ("net.whatsapp.WhatsApp", "WhatsApp", "net.whatsapp.WhatsApp"),
        ("us.zoom.xos", "Zoom", "us.zoom.xos"),
        ("com.hnc.Discord", "Discord", "com.hnc.Discord"),
        ("com.microsoft.teams2", "Teams", "com.microsoft.teams2"),
        ("com.tinyspeck.slackmacgap", "Slack", "com.tinyspeck.slackmacgap"),
        ("ru.keepcoder.Telegram", "Telegram", "ru.keepcoder.Telegram"),
        ("com.google.Chrome", "Chrome", "com.google.Chrome"),
        ("com.brave.Browser", "Brave", "com.brave.Browser"),
    ]
    static let startDelay = 2.0, endDelay = 3.0, ringMemory = 45.0

    private var active: ActiveCall?
    private var candidate: (prefix: String, since: Date)?
    private var lastInput = Date.distantPast
    private var lastRing: (call: IncomingCall, at: Date)?

    mutating func update(now: Date, processes: [AudioProcess], ringing: IncomingCall?) -> CallState {
        if let ringing { lastRing = (ringing, now) }

        if let call = active {
            if processes.contains(where: { $0.input && Self.app(for: $0.bundleID)?.open == call.bundleID }) {
                lastInput = now
            } else if now.timeIntervalSince(lastInput) >= Self.endDelay {
                active = nil
            }
        }
        if active == nil {
            let found = Self.apps.first { app in
                let mine = processes.filter { Self.app(for: $0.bundleID)?.prefix == app.prefix }
                return mine.contains(where: \.input) && mine.contains(where: \.output)
            }
            if let found {
                if candidate?.prefix != found.prefix { candidate = (found.prefix, now) }
                if let since = candidate?.since, now.timeIntervalSince(since) >= Self.startDelay {
                    let ring = lastRing.flatMap { now.timeIntervalSince($0.at) < Self.ringMemory ? $0.call : nil }
                    active = ActiveCall(name: ring?.name ?? "\(found.name) call", appName: found.name,
                                        bundleID: found.open, since: since)
                    lastInput = now
                    candidate = nil
                    lastRing = nil
                }
            } else {
                candidate = nil
            }
        }
        if let ringing { return .ringing(ringing) }
        return active.map(CallState.active) ?? .none
    }

    static func app(for id: String) -> (prefix: String, name: String, open: String)? {
        apps.first { id == $0.prefix || id.hasPrefix($0.prefix + ".") }
    }
}

/// A plain copy of part of the accessibility tree, so matching can be tested.
struct UINode {
    var isText = false
    var text = ""
    var actions: [(label: String, perform: () -> Void)] = []
    var children: [UINode] = []

    var allActions: [(label: String, perform: () -> Void)] { actions + children.flatMap(\.allActions) }
    var allTexts: [String] { (isText && !text.isEmpty ? [text] : []) + children.flatMap(\.allTexts) }
}

struct RingMatch {
    var call: IncomingCall
    var accept: () -> Void
    var decline: () -> Void
}

enum CallMatcher {
    static let acceptWords = ["accept", "answer", "accept call", "answer call"]
    static let declineWords = ["decline", "reject", "decline call", "reject call"]
    static let endWords = ["end", "end call", "hang up", "leave call"]

    static func action(_ words: [String], in node: UINode) -> (() -> Void)? {
        node.allActions.first { words.contains($0.label.lowercased()) }?.perform
    }

    /// Finds the smallest element that has both an accept and a decline button.
    static func ring(in node: UINode) -> RingMatch? {
        for child in node.children { if let m = ring(in: child) { return m } }
        guard let accept = action(acceptWords, in: node), let decline = action(declineWords, in: node),
              action(["maybe"], in: node) == nil else { return nil } // calendar invitation
        let buttons = Set(node.allActions.map { $0.label.lowercased() })
        var texts = node.allTexts.filter { !buttons.contains($0.lowercased()) }
        let appNames = ["facetime", "phone", "whatsapp", "zoom", "discord", "now"]
        let named = texts.filter { !appNames.contains($0.lowercased()) }
        if !named.isEmpty { texts = named }
        return RingMatch(call: IncomingCall(name: texts.first ?? "Incoming call",
                                            detail: texts.dropFirst().first ?? "Incoming call"),
                         accept: accept, decline: decline)
    }
}
