import IOKit.ps
import SwiftUI

struct PowerState: Equatable {
    var level: Int
    var pluggedIn: Bool
    var charging: Bool

    /// The built-in battery, or nil on a Mac without one.
    static func read() -> PowerState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return PowerState(level: min(now * 100 / full, 100), pluggedIn: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                              charging: d[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }
}

struct PowerNotice: Equatable {
    var state: PowerState
    var low: Bool { !state.pluggedIn }
    var text: String {
        if low { return "Low battery" }
        if state.level >= 100 { return "Charged" }
        // macOS sometimes holds the battery, at 80% for example.
        return state.charging ? "Charging" : "Plugged in"
    }
}

/// Decides when a battery change is worth showing.
struct PowerTracker {
    private var last: PowerState?

    mutating func update(_ state: PowerState) -> PowerNotice? {
        defer { last = state }
        guard let last else { return nil }
        if state.pluggedIn { return last.pluggedIn ? nil : PowerNotice(state: state) }
        let crossed = [20, 10, 5].contains { last.level > $0 && state.level <= $0 }
        return crossed ? PowerNotice(state: state) : nil
    }
}

/// Watches the battery. macOS says when something changes, so nothing is polled.
final class Power {
    private let model: IslandModel
    private var tracker = PowerTracker()
    private var hide: DispatchWorkItem?
    private var source: CFRunLoopSource?
    private var previewing = false

    init(model: IslandModel) {
        self.model = model
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<Power>.fromOpaque(context).takeUnretainedValue().changed()
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes) }
        changed()
    }

    deinit { if let source { CFRunLoopSourceInvalidate(source) } }

    private func changed() {
        guard let state = PowerState.read() else { return }
        if let notice = tracker.update(state) {
            previewing = false
            show(notice)
        } else if !previewing, let shown = model.power {
            if shown.low == state.pluggedIn { return clear() } // unplugged again, or plugged in after a warning
            // Charging starts a moment after the cable goes in.
            if shown.state != state { show(PowerNotice(state: state)) }
        }
    }

    private func show(_ notice: PowerNotice) {
        model.power = notice
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.clear() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (notice.low ? 7 : 4), execute: work)
    }

    private func clear() {
        hide?.cancel()
        previewing = false
        model.power = nil
    }

    func preview(low: Bool) {
        previewing = true
        let level = low ? 20 : PowerState.read()?.level ?? 64
        show(PowerNotice(state: PowerState(level: level, pluggedIn: !low, charging: !low)))
    }
}

struct PowerRow: View {
    let notice: PowerNotice
    var body: some View {
        let color: Color = notice.low ? Color(red: 1, green: 0.35, blue: 0.3) : .green
        HStack(spacing: 6) {
            Text(notice.text)
            Spacer()
            Text("\(notice.state.level)%").monospacedDigit().foregroundStyle(color)
            BatteryIcon(level: notice.state.level, bolt: !notice.low, color: color)
        }
        .font(.system(size: 12, weight: .semibold)).lineLimit(1).padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
    }
}

/// Fills up to the battery level as it appears, then the bolt pops in.
struct BatteryIcon: View {
    let level: Int
    let bolt: Bool
    let color: Color
    @State private var filled = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color.opacity(0.28))
                Rectangle().fill(color).frame(width: 25 * (filled ? max(CGFloat(level), 8) / 100 : 0))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.8).delay(0.25), value: filled)
            }
            .frame(width: 25, height: 13)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay {
                if bolt {
                    Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold))
                        .scaleEffect(filled ? 1 : 0.01)
                        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.5).delay(0.75), value: filled)
                }
            }
            Capsule().fill(color.opacity(0.6)).frame(width: 1.5, height: 5)
        }
        .onAppear { filled = true }
        .accessibilityHidden(true)
    }
}
