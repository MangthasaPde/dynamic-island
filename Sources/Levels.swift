import AppKit
import AudioToolbox
import CoreAudio
import SwiftUI

struct LevelNotice: Equatable {
    enum Kind { case volume, brightness }
    var kind: Kind
    var value: Double
    var muted = false

    var icon: String {
        switch kind {
        case .brightness: return value < 0.35 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if muted || value <= 0.001 { return "speaker.slash.fill" }
            return value < 0.34 ? "speaker.wave.1.fill" : value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        }
    }
}

/// Shows volume changes, but not the jump when sound moves to another device.
struct VolumeTracker {
    private var last: LevelNotice?
    private var quietUntil = Date.distantPast

    mutating func deviceChanged(now: Date) {
        last = nil
        quietUntil = now + 2
    }

    mutating func update(_ value: Double, muted: Bool, now: Date) -> LevelNotice? {
        let notice = LevelNotice(kind: .volume, value: value, muted: muted), old = last
        last = notice
        guard let old, now >= quietUntil, old.muted != muted || abs(old.value - value) > 0.001 else { return nil }
        return notice
    }
}

/// Shows quick brightness changes, like a key press, and ignores the slow
/// ones macOS makes by itself when the room gets lighter or darker.
struct BrightnessTracker {
    private var recent: [(at: Date, value: Double)] = []
    private var showingUntil = Date.distantPast

    mutating func update(_ value: Double, now: Date) -> LevelNotice? {
        if let last = recent.last, now.timeIntervalSince(last.at) > 1 { recent = [] } // the Mac was asleep
        let previous = recent.last
        recent.removeAll { now.timeIntervalSince($0.at) > 0.5 }
        defer { recent.append((now, value)) }
        guard let last = previous else { return nil }
        let quick = recent.contains { abs($0.value - value) >= 0.045 }
        let nudged = now < showingUntil && abs(last.value - value) > 0.002
        guard abs(last.value - value) > 0.0005, quick || nudged else { return nil }
        showingUntil = now + Levels.duration
        return LevelNotice(kind: .brightness, value: value)
    }
}

final class Levels {
    static let duration = 1.6
    private let model: IslandModel
    private var volume = VolumeTracker()
    private var brightness = BrightnessTracker()
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var hide: DispatchWorkItem?
    private var timer: Timer?
    private lazy var volumeChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readVolume() }
    private lazy var deviceChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.followDevice() }

    var enabled = true { didSet { if !enabled { clear() } } }

    init(model: IslandModel) {
        self.model = model
        var address = Self.output
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceChanged)
        followDevice()
        // macOS has no public way to hear about brightness. One look takes 0.05 ms.
        timer = .scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, self.enabled, let value = Self.screenBrightness() else { return }
            if let notice = self.brightness.update(value, now: Date()) { self.show(notice) }
        }
        timer?.tolerance = 0.05
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    deinit {
        timer?.invalidate()
        listen(false)
        var address = Self.output
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, deviceChanged)
    }

    // MARK: Volume

    private static let output = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private static let level = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                          mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static let mute = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                         mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)

    private static func read<T: BitwiseCopyable>(_ id: AudioObjectID, _ property: AudioObjectPropertyAddress, _ start: T) -> T? {
        var address = property, value = start, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(id, &address), AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    private func listen(_ on: Bool) {
        guard device != kAudioObjectUnknown else { return }
        for property in [Self.level, Self.mute] {
            var address = property
            if on { AudioObjectAddPropertyListenerBlock(device, &address, .main, volumeChanged) }
            else { AudioObjectRemovePropertyListenerBlock(device, &address, .main, volumeChanged) }
        }
    }

    private func followDevice() {
        listen(false)
        device = Self.read(AudioObjectID(kAudioObjectSystemObject), Self.output, AudioObjectID(kAudioObjectUnknown)) ?? AudioObjectID(kAudioObjectUnknown)
        listen(true)
        volume.deviceChanged(now: Date())
        readVolume()
    }

    private func readVolume() {
        guard let value = Self.read(device, Self.level, Float32(0)) else { return } // most HDMI screens have none
        let muted = Self.read(device, Self.mute, UInt32(0)) ?? 0 != 0
        if let notice = volume.update(Double(value), muted: muted, now: Date()), enabled { show(notice) }
    }

    // MARK: Brightness

    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private static let getBrightness: GetBrightness? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW),
              let symbol = dlsym(library, "DisplayServicesGetBrightness") else { return nil }
        return unsafeBitCast(symbol, to: GetBrightness.self)
    }()

    /// The built-in screen's brightness, or nil when the lid is closed.
    static func screenBrightness() -> Double? {
        guard let getBrightness else { return nil }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8), count: UInt32 = 0, value: Float = 0
        guard CGGetOnlineDisplayList(8, &ids, &count) == .success,
              let screen = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
              getBrightness(screen, &value) == 0 else { return nil }
        return Double(value)
    }

    // MARK: Showing

    func show(_ notice: LevelNotice) {
        model.level = notice
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.clear() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.duration, execute: work)
    }

    private func clear() {
        hide?.cancel()
        if model.level != nil { model.level = nil }
    }

    func preview(_ kind: LevelNotice.Kind) {
        for step in 0..<4 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 * Double(step)) { [weak self] in
                self?.show(LevelNotice(kind: kind, value: 0.5 + 0.0625 * Double(step)))
            }
        }
    }
}

struct LevelRow: View {
    let notice: LevelNotice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack {
            Image(systemName: notice.icon).font(.system(size: 14, weight: .semibold)).frame(width: 24, alignment: .leading)
            Spacer()
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Rectangle().fill(notice.kind == .brightness ? Color(red: 1, green: 0.84, blue: 0.3) : .white)
                    .frame(width: 70 * min(max(notice.value, 0), 1))
                    .opacity(notice.muted ? 0.35 : 1)
            }
            .frame(width: 70, height: 6).clipShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: notice)
        }
        .padding(.horizontal, 14)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(notice.kind == .volume ? "Volume" : "Brightness")
        .accessibilityValue(notice.muted ? "Muted" : "\(Int((notice.value * 100).rounded()))%")
    }
}
