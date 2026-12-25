import AppKit
import Combine
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = IslandModel()
    private var spotify: Spotify!
    private var calls: Calls!
    private var siri: Siri!
    private var calendar: CalendarFeed!
    private var timer: TimerKeeper!
    private var power: Power!
    private var levels: Levels!
    private var headphones: HeadphoneWatcher!
    private var shelf: Shelf!
    private let dragPasteboard = NSPasteboard(name: .drag)
    private lazy var incoming = IncomingDrag(count: dragPasteboard.changeCount)
    private var windows: [IslandWindow] = []
    private var monitors: [Any] = []
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var callWatcher: AnyCancellable?
    private var pageWatcher: AnyCancellable?
    private var minutesWatcher: AnyCancellable?

    private var builtInOnly: Bool {
        get { UserDefaults.standard.bool(forKey: "builtInOnly") }
        set { UserDefaults.standard.set(newValue, forKey: "builtInOnly") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let me = NSRunningApplication.current
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains(where: { $0 != me }) { return NSApp.terminate(nil) }

        spotify = Spotify(model: model)
        calls = Calls(model: model)
        siri = Siri(model: model)
        calendar = CalendarFeed(model: model)
        model.page = UserDefaults.standard.string(forKey: "page").flatMap(IslandPage.init) ?? .music
        pageWatcher = model.$page.dropFirst().sink { UserDefaults.standard.set($0.rawValue, forKey: "page") }
        timer = TimerKeeper(model: model)
        power = Power(model: model)
        levels = Levels(model: model)
        levels.enabled = !UserDefaults.standard.bool(forKey: "hideLevels")
        shelf = Shelf(model: model)
        _ = incoming
        model.dragFinished = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.trackPointer() }
        }
        headphones = HeadphoneWatcher(model: model)
        let minutes = UserDefaults.standard.integer(forKey: "timerMinutes")
        if TimerKeeper.minutesRange.contains(minutes) { model.timerMinutes = minutes }
        minutesWatcher = model.$timerMinutes.dropFirst().sink { UserDefaults.standard.set($0, forKey: "timerMinutes") }
        menu.delegate = self
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Dynamic Island")
        statusItem.menu = menu
        rebuildWindows()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuildWindows),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in self?.trackPointer() }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] in self?.trackPointer(); return $0 }) {
            monitors.append(m)
        }
        // The island can grow under a pointer that is not moving.
        callWatcher = model.$call.map { _ in }.merge(with: model.$timer.map { _ in }, model.$meeting.map { _ in }, model.$headphones.map { _ in })
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.trackPointer() }

        if !UserDefaults.standard.bool(forKey: "askedAccessibility") {
            UserDefaults.standard.set(true, forKey: "askedAccessibility")
            if !Calls.hasAccessibility { Calls.askForAccessibility() }
        }
    }

    private func trackPointer() {
        let point = NSEvent.mouseLocation, down = NSEvent.pressedMouseButtons & 1 != 0
        let files = incoming.update(buttonDown: down, count: dragPasteboard.changeCount) { [self] in
            !model.draggingOut && dragPasteboard.types?.contains(.fileURL) == true
        }
        if model.filesIncoming != files { model.filesIncoming = files }
        windows.forEach { $0.pointerMoved(point, buttonDown: down) }
    }

    @objc private func rebuildWindows() {
        windows.forEach { $0.close() }
        let notched = NSScreen.screens.filter { $0.safeAreaInsets.top > 0 }
        let screens = builtInOnly && !notched.isEmpty ? notched : NSScreen.screens
        windows = screens.map { IslandWindow(screen: $0, model: model, menu: menu) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector, on: Bool = false, to menu: NSMenu = menu) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        if !Calls.hasAccessibility { add("Allow Incoming Calls…", #selector(allowCalls)) }
        if spotify.permissionDenied { add("Allow Spotify Control…", #selector(allowSpotify)) }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        let previews = NSMenu()
        add("Call", #selector(previewCall), to: previews)
        add("Meeting", #selector(previewMeeting), to: previews)
        add("Charging", #selector(previewCharging), to: previews)
        add("Volume", #selector(previewVolume), to: previews)
        add("Brightness", #selector(previewBrightness), to: previews)
        add("Low Battery", #selector(previewLowBattery), to: previews)
        add("Headphones", #selector(previewHeadphones), to: previews)
        let item = NSMenuItem(title: "Preview", action: nil, keyEquivalent: "")
        item.submenu = previews
        menu.addItem(item)
        add("Show Volume and Brightness", #selector(toggleLevels), on: levels.enabled)
        add("Only on the Notch Display", #selector(toggleBuiltIn), on: builtInOnly)
        add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("Quit Dynamic Island", #selector(quit))
    }

    @objc private func allowCalls() { Calls.askForAccessibility() }
    @objc private func allowSpotify() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }
    @objc private func toggleBuiltIn() { builtInOnly.toggle(); rebuildWindows() }
    @objc private func previewMeeting() { calendar.previewMeeting() }
    @objc private func previewCharging() { power.preview(low: false) }
    @objc private func previewLowBattery() { power.preview(low: true) }
    @objc private func previewHeadphones() { headphones.preview() }
    @objc private func previewVolume() { levels.preview(.volume) }
    @objc private func previewBrightness() { levels.preview(.brightness) }
    @objc private func toggleLevels() {
        levels.enabled.toggle()
        UserDefaults.standard.set(!levels.enabled, forKey: "hideLevels")
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { NSApp.presentError(error) }
    }

    /// Plays a pretend call; real call checks pause until it is over.
    @objc private func previewCall() {
        let accept = model.acceptCall, decline = model.declineCall, end = model.endCall
        let finish = { [weak self] in
            guard let self, self.calls.paused else { return }
            self.model.call = .none
            self.model.canEndCall = false
            self.model.acceptCall = accept
            self.model.declineCall = decline
            self.model.endCall = end
            self.calls.paused = false
        }
        guard !calls.paused else { return }
        calls.paused = true
        model.acceptCall = { [weak self] in
            self?.model.canEndCall = true
            self?.model.call = .active(ActiveCall(name: "Preview Caller", appName: "FaceTime",
                                                  bundleID: "com.apple.FaceTime", since: Date()))
        }
        model.declineCall = finish
        model.endCall = finish
        model.call = .ringing(IncomingCall(name: "Preview Caller", detail: "FaceTime Audio"))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: finish)
    }
}
