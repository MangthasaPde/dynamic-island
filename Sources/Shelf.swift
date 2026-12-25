import AppKit
import QuickLookThumbnailing
import SwiftUI

struct ShelfItem: Equatable, Identifiable {
    let id: UUID
    var url: URL
    let bookmark: Data
}

/// Remembers files without moving or copying them. Bookmarks follow a file
/// when it is renamed or moved.
final class Shelf {
    private let model: IslandModel
    private let defaults: UserDefaults
    private let folder: URL
    let drag = ShelfDrag()

    init(model: IslandModel, defaults: UserDefaults = .standard,
         folder: URL = .applicationSupportDirectory.appending(path: "Dynamic Island/Shelf")) {
        self.model = model
        self.defaults = defaults
        self.folder = folder
        model.shelf = (defaults.array(forKey: "shelf") as? [Data] ?? []).compactMap { data in
            Self.resolve(data).map { ShelfItem(id: UUID(), url: $0, bookmark: data) }
        }
        clearOldCopies()
        model.dropFiles = { [weak self] in self?.add($0) }
        model.removeFiles = { [weak self] in self?.remove($0) }
        model.refreshShelf = { [weak self] in self?.refresh() }
        model.dragFiles = { [weak self] items, view, event in self?.startDrag(items, from: view, event: event) }
        drag.finished = { [weak self] ids, dropped in
            if dropped { self?.remove(ids) }
            self?.model.draggingOut = false
            self?.model.dragFinished()
        }
    }

    private func add(_ urls: [URL]) {
        var items = model.shelf
        for url in urls where url.isFileURL {
            let kept = keepIfTemporary(url)
            guard !items.contains(where: { $0.url.standardizedFileURL.path == kept.standardizedFileURL.path }),
                  let bookmark = try? kept.bookmarkData() else { continue }
            items.append(ShelfItem(id: UUID(), url: kept, bookmark: bookmark))
        }
        guard items != model.shelf else { return }
        model.shelf = items
        save()
    }

    private func remove(_ ids: Set<UUID>) {
        model.shelf.removeAll { ids.contains($0.id) }
        save()
    }

    /// Follows moved files and lets go of deleted ones.
    private func refresh() {
        let items = model.shelf.compactMap { item -> ShelfItem? in
            guard let url = Self.resolve(item.bookmark) else { return nil }
            var item = item
            item.url = url
            return item
        }
        guard items != model.shelf else { return }
        model.shelf = items
        save()
    }

    private func save() { defaults.set(model.shelf.map(\.bookmark), forKey: "shelf") }

    private static func resolve(_ bookmark: Data) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path), !url.pathComponents.contains(".Trash") else { return nil }
        return url
    }

    /// Some drags, such as a fresh screenshot, hand over a file that macOS
    /// soon deletes. Those are copied into the shelf's own folder.
    private func keepIfTemporary(_ url: URL) -> URL {
        let path = url.resolvingSymlinksInPath().path.replacingOccurrences(of: "/private", with: "", options: .anchored)
        guard path.hasPrefix("/var/folders/") || path.hasPrefix("/tmp/") else { return url }
        let home = folder.appending(path: UUID().uuidString), copy = home.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch { return url }
    }

    /// Only at launch: an app may still be reading a file just dragged to it.
    private func clearOldCopies() {
        let used = Set(model.shelf.map { $0.url.deletingLastPathComponent().lastPathComponent })
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where UUID(uuidString: old.lastPathComponent) != nil && !used.contains(old.lastPathComponent) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    private func startDrag(_ wanted: [ShelfItem], from view: NSView, event: NSEvent) {
        refresh()
        let ids = Set(wanted.map(\.id)), items = model.shelf.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        let point = view.convert(event.locationInWindow, from: nil)
        let dragged = items.enumerated().map { i, item in
            let d = NSDraggingItem(pasteboardWriter: item.url as NSURL), shift = CGFloat(min(i, 4) * 5)
            d.setDraggingFrame(CGRect(x: point.x - 24 + shift, y: point.y - 24 - shift, width: 48, height: 48),
                               contents: NSWorkspace.shared.icon(forFile: item.url.path))
            return d
        }
        drag.ids = Set(items.map(\.id))
        model.draggingOut = true
        view.beginDraggingSession(with: dragged, event: event, source: drag).animatesToStartingPositionsOnCancelOrFail = true
    }
}

final class ShelfDrag: NSObject, NSDraggingSource {
    var ids: Set<UUID> = []
    var finished: (Set<UUID>, Bool) -> Void = { _, _ in }
    /// The same choices Finder offers, without delete: the shelf never deletes your files.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        finished(ids, !operation.isEmpty)
    }
}

/// Notices files being dragged anywhere, so the island can open for them.
struct IncomingDrag {
    private var count: Int
    init(count: Int) { self.count = count }

    mutating func update(buttonDown: Bool, count now: Int, hasFiles: () -> Bool) -> Bool {
        guard buttonDown else { count = now; return false }
        return now != count && hasFiles()
    }
}

/// Holds the island and accepts files dropped on it.
final class DropView: NSView {
    var dropped: ([URL]) -> Void = { _ in }
    var ended: () -> Void = {}

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { nil }

    static func files(on pasteboard: NSPasteboard) -> [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    private func operation(_ info: NSDraggingInfo) -> NSDragOperation {
        if info.draggingSource is ShelfDrag { return [] } // already on the shelf
        // Never "move", which would make the other app remove its file.
        return [.copy, .generic, .link].first { info.draggingSourceOperationMask.contains($0) } ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { operation(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = Self.files(on: sender.draggingPasteboard)
        guard !files.isEmpty else { return false }
        dropped(files)
        return true
    }
    override func draggingEnded(_ sender: NSDraggingInfo) { ended() }
}

extension Color { static let shelf = Color(red: 0.72, green: 0.62, blue: 1) }

struct ShelfPanel: View {
    @ObservedObject var model: IslandModel
    var body: some View {
        Group {
            if model.shelf.isEmpty { dropHere } else { files }
        }
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: model.refreshShelf)
    }

    private var border: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(model.filesIncoming ? Color.shelf : .white.opacity(0.35), style: .init(lineWidth: 1.5, dash: [6, 5]))
            .background(Color.shelf.opacity(model.filesIncoming ? 0.2 : 0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var dropHere: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 22)).foregroundStyle(Color.shelf)
            Text(model.filesIncoming ? "Drop to keep here" : "Drag files here to keep them handy").font(.system(size: 13, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(border)
    }

    private var files: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.shelf) { item in
                        VStack(spacing: 5) {
                            Thumbnail(url: item.url)
                            Text(item.url.lastPathComponent).font(.system(size: 10, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(width: 74, height: 84)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                .frame(width: 16, height: 16).background(.black.opacity(0.65), in: Circle())
                        }
                        .overlay {
                            DragHandle(items: [item], model: model)
                                .help(item.url.lastPathComponent)
                                .accessibilityLabel(item.url.lastPathComponent)
                                .accessibilityAction(named: "Remove from shelf") { model.removeFiles([item.id]) }
                        }
                    }
                }.padding(.horizontal, 6).frame(maxHeight: .infinity)
            }
            .background { if model.filesIncoming { border } }
            VStack(spacing: 8) {
                if model.shelf.count > 1 {
                    VStack(spacing: 2) {
                        Image(systemName: "square.stack.3d.up.fill").font(.system(size: 17))
                        Text("All \(model.shelf.count)").font(.system(size: 11, weight: .semibold))
                    }
                    .frame(width: 58, height: 50).background(Color.shelf.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { DragHandle(items: model.shelf, model: model).help("Drag everything at once").accessibilityLabel("All files") }
                }
                Button { model.removeFiles(Set(model.shelf.map(\.id))) } label: {
                    Text("Clear").font(.system(size: 11, weight: .semibold))
                        .frame(width: 58, height: 26).background(.white.opacity(0.18), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(PressStyle()).help("Empty the shelf. Your files are not deleted.")
            }
        }
    }
}

struct Thumbnail: View {
    let url: URL
    @State private var image: NSImage?
    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: image == nil ? 0 : 5, style: .continuous))
            .frame(width: 54, height: 54)
            .task(id: url) {
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 54, height: 54), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
            }
    }
}

/// Sits over a file: drag to take it, double-click to open it, click the corner to remove it.
struct DragHandle: NSViewRepresentable {
    let items: [ShelfItem]
    let model: IslandModel
    func makeNSView(context: Context) -> DragHandleView { DragHandleView() }
    func updateNSView(_ view: DragHandleView, context: Context) {
        view.items = items
        view.model = model
    }
}

final class DragHandleView: NSView {
    var items: [ShelfItem] = []
    weak var model: IslandModel?
    private var start: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard let from = start, hypot(event.locationInWindow.x - from.x, event.locationInWindow.y - from.y) > 3 else { return }
        start = nil
        model?.dragFiles(items, self, event)
    }
    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        guard items.count == 1, let item = items.first else { return }
        let p = convert(event.locationInWindow, from: nil)
        if p.x > bounds.maxX - 20, p.y > bounds.maxY - 20 {
            model?.removeFiles([item.id])
        } else if event.clickCount == 2 {
            NSWorkspace.shared.open(item.url)
        }
    }
}
