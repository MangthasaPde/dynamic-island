import AppKit
import ApplicationServices
import CoreAudio

/// Checks once a second for ringing and running calls, off the main thread.
final class Calls {
    private let model: IslandModel
    private let queue = DispatchQueue(label: "calls", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var tracker = CallTracker()
    private var accept: () -> Void = {}
    private var decline: () -> Void = {}
    private var end: () -> Void = {}
    var paused = false

    init(model: IslandModel) {
        self.model = model
        model.acceptCall = { [weak self] in self?.queue.async { self?.accept() } }
        model.declineCall = { [weak self] in self?.queue.async { self?.decline() } }
        model.endCall = { [weak self] in self?.queue.async { self?.end() } }
        model.openCallApp = { [weak model] in
            guard case .active(let call)? = model?.call,
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: call.bundleID) else { return }
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }
    static func askForAccessibility() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    private func tick() {
        var ring: RingMatch?
        var ending: (() -> Void)?
        if Self.hasAccessibility {
            for node in AccessibilityReader.callWindows() {
                if ring == nil { ring = CallMatcher.ring(in: node) }
                if ending == nil { ending = CallMatcher.action(CallMatcher.endWords, in: node) }
            }
        }
        accept = ring?.accept ?? {}
        decline = ring?.decline ?? {}
        end = ending ?? {}
        let state = tracker.update(now: Date(), processes: AudioReader.processes(), ringing: ring?.call)
        let canEnd = ending != nil
        DispatchQueue.main.async { [self] in
            guard !paused else { return }
            if model.call != state { model.call = state }
            if model.canEndCall != canEnd { model.canEndCall = canEnd }
        }
    }
}

enum AudioReader {
    static func processes() -> [AudioProcess] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).map {
            AudioProcess(bundleID: bundleID($0),
                         input: flag($0, kAudioProcessPropertyIsRunningInput),
                         output: flag($0, kAudioProcessPropertyIsRunningOutput))
        }
    }

    private static func flag(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    private static func bundleID(_ id: AudioObjectID) -> String {
        var address = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }
}

enum AccessibilityReader {
    static let callApps = ["com.apple.FaceTime", "com.apple.mobilephone", "net.whatsapp.WhatsApp"]

    /// Notification banners, plus small call windows. Large windows are
    /// skipped so chats and call history are never read.
    static func callWindows() -> [UINode] {
        var nodes = windows(of: "com.apple.notificationcenterui").map { read($0, depth: 0) }
        for id in callApps {
            nodes += windows(of: id).filter(isSmall).map { read($0, depth: 0) }
        }
        return nodes
    }

    private static func windows(of bundleID: String) -> [AXUIElement] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).flatMap { app -> [AXUIElement] in
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.5)
            return value(element, kAXWindowsAttribute) as? [AXUIElement] ?? []
        }
    }

    private static func isSmall(_ window: AXUIElement) -> Bool {
        guard let raw = value(window, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        var size = CGSize.zero
        AXValueGetValue(raw as! AXValue, .cgSize, &size)
        return size.width > 0 && size.width <= 520 && size.height <= 320
    }

    private static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var out: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &out) == .success ? out : nil
    }

    private static func string(_ e: AXUIElement, _ name: String) -> String {
        (value(e, name) as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func read(_ e: AXUIElement, depth: Int) -> UINode {
        var node = UINode()
        let role = string(e, kAXRoleAttribute)
        if role == kAXStaticTextRole {
            node.isText = true
            node.text = string(e, kAXValueAttribute)
        }
        if role == kAXButtonRole {
            for label in Set([string(e, kAXTitleAttribute), string(e, kAXDescriptionAttribute)]) where !label.isEmpty {
                node.actions.append((label, { AXUIElementPerformAction(e, kAXPressAction as CFString) }))
            }
        }
        // Banner buttons can also be custom actions, written as "Name:Accept\nTarget:...".
        var names: CFArray?
        if AXUIElementCopyActionNames(e, &names) == .success {
            for name in names as? [String] ?? [] where name.hasPrefix("Name:") {
                let label = name.dropFirst(5).prefix { $0 != "\n" }
                node.actions.append((String(label), { AXUIElementPerformAction(e, name as CFString) }))
            }
        }
        if depth < 14, let children = value(e, kAXChildrenAttribute) as? [AXUIElement] {
            node.children = children.prefix(40).map { read($0, depth: depth + 1) }
        }
        return node
    }
}
