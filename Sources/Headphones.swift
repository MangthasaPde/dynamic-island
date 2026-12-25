import AppKit
import CoreAudio
import SwiftUI

struct Headphones: Equatable {
    struct Battery: Equatable, Identifiable {
        var id: String // "L", "R", "Case", or "" for headphones with one battery
        var level: Int
    }
    var address: String
    var name: String
    var icon = "headphones"
    var batteries: [Battery] = []

    static func normal(_ address: String) -> String { address.uppercased().replacingOccurrences(of: "-", with: ":") }

    /// Adds the icon and battery levels from `system_profiler SPBluetoothDataType -json`.
    func detailed(from json: Data) -> Headphones {
        guard let root = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return self }
        for controller in controllers {
            for entry in controller["device_connected"] as? [[String: Any]] ?? [] {
                for (_, value) in entry {
                    guard let d = value as? [String: Any],
                          Self.normal(d["device_address"] as? String ?? "") == address else { continue }
                    var out = self
                    out.icon = Self.icon(name: name, type: d["device_minorType"] as? String ?? "",
                                         apple: (d["device_vendorID"] as? String ?? "").uppercased().hasPrefix("0X004C"),
                                         product: d["device_productID"] as? String ?? "")
                    out.batteries = [("L", "Left"), ("R", "Right"), ("Case", "Case"), ("", "Main")].compactMap { id, key in
                        guard let text = d["device_batteryLevel" + key] as? String,
                              let level = Int(text.filter(\.isNumber)), (0...100).contains(level) else { return nil }
                        return Battery(id: id, level: level)
                    }
                    return out
                }
            }
        }
        return self
    }

    static func icon(name: String, type: String = "", apple: Bool = false, product: String = "") -> String {
        if apple { // the owner can rename AirPods, so go by model first
            switch product.uppercased().replacingOccurrences(of: "0X", with: "") {
            case "2002", "200F": return "airpods"
            case "2013": return "airpods.gen3"
            case "2019", "201B": return "airpods.gen4"
            case "200E", "2014", "2024", "2027": return "airpods.pro"
            case "200A", "201F": return "airpods.max"
            default: break
            }
        }
        let n = name.lowercased()
        if n.contains("airpods") { return n.contains("max") ? "airpods.max" : n.contains("pro") ? "airpods.pro" : "airpods" }
        if type.lowercased().contains("speaker") { return "hifispeaker.fill" }
        if ["buds", "dopes", "pods", "earphone", "wf-"].contains(where: n.contains) { return "earbuds" }
        return "headphones"
    }
}

/// Picks out devices that have just connected.
struct ConnectionTracker {
    private var present: Set<String>?
    private var left: [String: Date] = [:]

    mutating func update(_ devices: [Headphones], now: Date) -> Headphones? {
        let addresses = Set(devices.map(\.address))
        defer { present = addresses }
        guard let present else { return nil } // already connected at launch
        for gone in present.subtracting(addresses) { left[gone] = now }
        // Headphones can drop out for a moment when they switch between music and calls.
        return devices.first { !present.contains($0.address) && now.timeIntervalSince(left[$0.address] ?? .distantPast) > 5 }
    }
}

/// Watches for Bluetooth headphones and speakers. macOS says when the list of
/// sound devices changes, so nothing is polled, and it needs no permission.
final class HeadphoneWatcher {
    private let model: IslandModel
    private let queue = DispatchQueue(label: "headphones", qos: .userInitiated)
    private var tracker = ConnectionTracker()
    private var listener: AudioObjectPropertyListenerBlock?
    private var hide: DispatchWorkItem?

    init(model: IslandModel) {
        self.model = model
        model.dismissHeadphones = { [weak self] in self?.clear() }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.check() }
        listener = block
        var address = Self.property(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        queue.async { [weak self] in self?.check() }
    }

    deinit {
        guard let listener else { return }
        var address = Self.property(kAudioHardwarePropertyDevices)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, listener)
    }

    private func check() {
        guard var found = tracker.update(Self.connected(), now: Date()) else { return }
        found.icon = Headphones.icon(name: found.name)
        let first = Self.details(of: found)
        DispatchQueue.main.async { [weak self] in self?.show(first) }
        // Battery levels arrive a little after the connection.
        for delay in [1.5, 4] { queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            let more = Self.details(of: found)
            DispatchQueue.main.async {
                guard let self, self.model.headphones?.address == more.address, !more.batteries.isEmpty,
                      self.model.headphones != more else { return }
                self.show(more)
            }
        } }
    }

    private func show(_ headphones: Headphones) {
        model.headphones = headphones
        hide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.clear() }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: work)
    }

    private func clear() {
        hide?.cancel()
        model.headphones = nil
    }

    func preview() {
        show(Headphones(address: "preview", name: "AirPods Pro", icon: "airpods.pro",
                        batteries: [.init(id: "L", level: 85), .init(id: "R", level: 80), .init(id: "Case", level: 15)]))
    }

    /// Bluetooth sound devices. Headphones with a microphone count once.
    static func connected() -> [Headphones] {
        var address = property(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        var seen: Set<String> = []
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).compactMap { id in
            var transport: UInt32 = 0, length = UInt32(MemoryLayout<UInt32>.size)
            var kind = property(kAudioDevicePropertyTransportType)
            guard AudioObjectGetPropertyData(id, &kind, 0, nil, &length, &transport) == noErr,
                  transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
                  let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            // The identifier looks like "AA-BB-CC-DD-EE-FF:output".
            let key = Headphones.normal(String(uid.prefix { $0 != ":" }))
            guard seen.insert(key).inserted else { return nil }
            return Headphones(address: key, name: string(id, kAudioObjectPropertyName) ?? "Headphones")
        }
    }

    static func details(of headphones: Headphones) -> Headphones {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPBluetoothDataType", "-json"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return headphones }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return headphones.detailed(from: data)
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = property(selector), value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}

struct HeadphonesRow: View {
    let headphones: Headphones
    @State private var arrived = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: headphones.icon).font(.system(size: 30))
                .frame(width: 46, height: 46)
                .scaleEffect(arrived || reduceMotion ? 1 : 0.5)
                .animation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.15), value: arrived)
            VStack(alignment: .leading, spacing: 2) {
                Text(headphones.name).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text("Connected").font(.system(size: 12)).foregroundStyle(.white.opacity(0.82))
            }
            Spacer(minLength: 8)
            ForEach(headphones.batteries) { BatteryRing(battery: $0) }
        }
        .padding(.horizontal, 20).padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onAppear { arrived = true }
    }
}

struct BatteryRing: View {
    let battery: Headphones.Battery
    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                Circle().stroke(.white.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: CGFloat(battery.level) / 100)
                    .stroke(battery.level <= 20 ? Color(red: 1, green: 0.35, blue: 0.3) : .green, style: .init(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(battery.level)").font(.system(size: battery.level == 100 ? 10 : 11, weight: .semibold)).monospacedDigit()
            }.frame(width: 32, height: 32)
            if !battery.id.isEmpty {
                Text(battery.id).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.82))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(["L": "Left", "R": "Right", "Case": "Case"][battery.id] ?? "Battery") \(battery.level)%")
    }
}
