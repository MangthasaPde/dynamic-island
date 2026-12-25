import AppKit
import SwiftUI

struct Countdown: Equatable {
    var total: Double
    var endsAt: Date
    var pausedWith: Double?
    var done = false

    init(seconds: Double, now: Date) {
        total = seconds
        endsAt = now + seconds
    }

    func remaining(at now: Date) -> Double {
        done ? 0 : min(max(pausedWith ?? endsAt.timeIntervalSince(now), 0), total)
    }

    /// Rounds up, so a new 5 minute timer reads 5:00 and only a finished one reads 0:00.
    func text(at now: Date) -> String { clock((remaining(at: now) - 0.05).rounded(.up)) }

    mutating func togglePause(at now: Date) {
        if let left = pausedWith {
            endsAt = now + left
            pausedWith = nil
        } else {
            pausedWith = remaining(at: now)
        }
    }
}

/// Runs the island's one timer and chimes when it ends.
final class TimerKeeper {
    static let minutesRange = 1...600
    private let model: IslandModel
    private let chime: () -> Void
    private var finish: DispatchWorkItem?
    private var ringing: Timer?
    private var activity: NSObjectProtocol?

    init(model: IslandModel, chime: @escaping () -> Void = TimerKeeper.playSound) {
        self.model = model
        self.chime = chime
        model.startTimer = { [weak self] in self?.start(seconds: $0) }
        model.pauseTimer = { [weak self] in
            guard let self, self.model.timer?.done == false else { return }
            self.model.timer?.togglePause(at: Date())
            self.schedule()
        }
        model.stopTimer = { [weak self] in
            self?.model.timer = nil
            self?.schedule()
        }
    }

    private func start(seconds: Double) {
        model.timer = Countdown(seconds: seconds, now: Date())
        schedule()
    }

    private func schedule() {
        finish?.cancel()
        finish = nil
        ringing?.invalidate()
        ringing = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        guard let timer = model.timer, !timer.done, timer.pausedWith == nil else { return }
        // Stops macOS from delaying the alert. The Mac may still go to sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Timer")
        let work = DispatchWorkItem { [weak self] in self?.finished() }
        finish = work
        // Clock time, so time spent asleep counts too.
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + timer.remaining(at: Date()), execute: work)
    }

    private func finished() {
        guard let timer = model.timer, !timer.done else { return }
        if timer.remaining(at: Date()) > 0.05 { return schedule() } // the clock was changed
        model.timer?.done = true
        schedule()
        chime()
        var left = 14
        ringing = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            left -= 1
            // Only the first chime during a call.
            if left < 0 || self == nil { return t.invalidate() }
            if self?.model.call == CallState.none { self?.chime() }
        }
    }

    private static let sound = NSSound(named: "Glass")
    static func playSound() {
        sound?.stop()
        sound?.play()
    }
}

extension Color { static let timer = Color(red: 1, green: 0.68, blue: 0.2) }

struct TimerText: View {
    let timer: Countdown
    var body: some View {
        if timer.pausedWith != nil || timer.done {
            Text(timer.text(at: Date())).monospacedDigit()
        } else {
            TimelineView(.periodic(from: timer.endsAt - timer.total, by: 1)) { Text(timer.text(at: $0.date)).monospacedDigit() }
        }
    }
}

struct TimerRing: View {
    let timer: Countdown
    let size: CGFloat
    let line: CGFloat
    var body: some View {
        TimelineView(.periodic(from: timer.endsAt - timer.total, by: 1)) { context in
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: line)
                Circle().trim(from: 0, to: timer.remaining(at: context.date) / max(timer.total, 1))
                    .stroke(Color.timer, style: .init(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct TimerPanel: View {
    @ObservedObject var model: IslandModel
    var body: some View {
        Group {
            if let timer = model.timer { running(timer) } else { setup }
        }
        .padding(.horizontal, 22).padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func running(_ timer: Countdown) -> some View {
        HStack(spacing: 12) {
            TimerRing(timer: timer, size: 52, line: 5)
            VStack(alignment: .leading, spacing: 0) {
                TimerText(timer: timer).font(.system(size: 34, weight: .semibold))
                Text(timer.pausedWith != nil ? "Paused" : "Ends at \(timer.endsAt.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.82))
            }.lineLimit(1).padding(.leading, 4)
            Spacer(minLength: 8)
            RoundButton(label: "Cancel timer", icon: "xmark", color: .white.opacity(0.18), action: model.stopTimer)
            RoundButton(label: timer.pausedWith != nil ? "Resume" : "Pause", icon: timer.pausedWith != nil ? "play.fill" : "pause.fill",
                        color: .timer.opacity(0.85), action: model.pauseTimer)
        }
    }

    private var setup: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                step("One minute less", "minus", -1)
                Text("\(model.timerMinutes) min").font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).frame(width: 124)
                step("One minute more", "plus", 1)
                Spacer(minLength: 8)
                Button { model.startTimer(Double(model.timerMinutes) * 60) } label: {
                    Text("Start").font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .frame(width: 84, height: 36).background(Color.timer, in: Capsule()).contentShape(Capsule())
                }.buttonStyle(PressStyle())
            }
            HStack(spacing: 6) {
                ForEach([5, 10, 25, 45, 60, 90], id: \.self) { minutes in
                    let selected = model.timerMinutes == minutes
                    Button { model.timerMinutes = minutes } label: {
                        Text("\(minutes)").font(.system(size: 13, weight: .medium)).monospacedDigit()
                            .frame(maxWidth: .infinity).frame(height: 28)
                            .background(.white.opacity(selected ? 0.3 : 0.12), in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(PressStyle()).accessibilityLabel("\(minutes) minutes")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func step(_ label: String, _ icon: String, _ by: Int) -> some View {
        Button {
            let range = TimerKeeper.minutesRange
            model.timerMinutes = min(max(model.timerMinutes + by, range.lowerBound), range.upperBound)
        } label: {
            Image(systemName: icon).font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 32).background(.white.opacity(0.18), in: Circle()).contentShape(Circle())
        }
        .buttonStyle(PressStyle()).buttonRepeatBehavior(.enabled).accessibilityLabel(label).help(label)
    }
}
