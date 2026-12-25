import AppKit

/// Siri only has a window on screen while it is listening or answering.
final class Siri {
    private let model: IslandModel
    private let queue = DispatchQueue(label: "siri", qos: .utility)
    private var timer: DispatchSourceTimer?

    init(model: IslandModel) {
        self.model = model
        model.callSiri = {
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Siri.app"), configuration: .init())
        }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 0.5, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in
            let active = Self.isOnScreen()
            DispatchQueue.main.async {
                guard let model = self?.model, model.siriActive != active else { return }
                model.siriActive = active
            }
        }
        t.resume()
        timer = t
    }

    private static func isOnScreen() -> Bool {
        let siri = Set(["com.apple.Siri", "com.apple.SiriNCService"].flatMap {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).map { Int($0.processIdentifier) }
        })
        guard !siri.isEmpty,
              let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[String: Any]] else { return false }
        return windows.contains { w in
            guard let pid = w[kCGWindowOwnerPID as String] as? Int, siri.contains(pid),
                  (w[kCGWindowAlpha as String] as? Double ?? 0) > 0,
                  let bounds = w[kCGWindowBounds as String] as? [String: Double] else { return false }
            return bounds["Width"] ?? 0 > 40 && bounds["Height"] ?? 0 > 40 // not a menu bar icon
        }
    }
}
