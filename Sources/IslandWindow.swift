import AppKit
import SwiftUI

final class IslandPanel: NSPanel {
    var contextMenu: NSMenu?
    override var canBecomeKey: Bool { false }
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .rightMouseDown, let contextMenu, let contentView {
            NSMenu.popUpContextMenu(contextMenu, with: event, for: contentView)
        } else {
            super.sendEvent(event)
        }
    }
}

final class IslandHostingView: NSHostingView<IslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One island on one screen. The window has a fixed size and lets clicks
/// through everywhere except on the visible island.
final class IslandWindow {
    private let panel: IslandPanel
    private let ui: IslandUI
    private let model: IslandModel
    private var pendingOpen: DispatchWorkItem?

    init(screen: NSScreen, model: IslandModel, menu: NSMenu) {
        self.model = model
        var notch = CGSize(width: 130, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
        var hasNotch = false
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            hasNotch = true
            notch = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        }
        ui = IslandUI(hasNotch: hasNotch, notch: notch)

        let size = CGSize(width: 480, height: 230)
        panel = IslandPanel(contentRect: .init(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.contextMenu = menu
        let host = IslandHostingView(rootView: IslandView(model: model, ui: ui))
        host.safeAreaRegions = []
        host.sizingOptions = []
        let drop = DropView(frame: .init(origin: .zero, size: size))
        drop.dropped = { [weak model] in
            model?.dropFiles($0)
            model?.page = .shelf
        }
        drop.ended = { [weak model] in model?.dragFinished() }
        host.frame = drop.bounds
        host.autoresizingMask = [.width, .height]
        drop.addSubview(host)
        panel.contentView = drop
        panel.setFrame(CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    func close() {
        pendingOpen?.cancel()
        panel.close()
    }

    private var islandRect: CGRect {
        let mode = ui.mode(model), s = ui.size(mode), f = panel.frame
        // Extends past the screen edge, where the pointer stops when pushed up.
        return CGRect(x: f.midX + ui.offset(mode) - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height > 0 ? s.height + 2 : 0)
    }

    func pointerMoved(_ point: CGPoint, buttonDown: Bool) {
        // Files only need to come near, since the small island is hard to hit.
        let inside = (model.filesIncoming ? islandRect.insetBy(dx: -60, dy: -40) : islandRect).contains(point)
        if buttonDown && ui.hovering && !model.filesIncoming { return } // keep open while scrubbing
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if !inside {
            pendingOpen?.cancel()
            pendingOpen = nil
            if ui.hovering { ui.hovering = false }
        } else if !ui.hovering && pendingOpen == nil {
            let work = DispatchWorkItem { [weak self] in
                self?.ui.hovering = true
                self?.pendingOpen = nil
            }
            pendingOpen = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
        }
    }
}
