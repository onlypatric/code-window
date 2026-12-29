import AppKit
import Observation
import Workspace

/// One part of a split window, with its own tabs.
@Observable
final class Pane: Identifiable {
    let id: UUID
    var tabs: [Tab] = []
    var selectedID: Tab.ID?

    init(id: UUID = UUID()) {
        self.id = id
    }

    var selected: Tab? { tabs.first { $0.id == selectedID } }
}

/// A tab or a file on its way to another place.
struct PaneDrag: Equatable {
    enum Item: Equatable {
        case tab(Tab.ID)
        case file(URL)
    }

    enum Place: Equatable {
        /// Into a new pane beside this one.
        case edge(PaneEdge)
        /// Into this pane.
        case center
        /// Into this pane's tab bar, before the tab at this index.
        case tab(Int)
    }

    struct Target: Equatable {
        var paneID: Pane.ID
        var place: Place
        /// Where the tab would go, from the left of its pane.
        var insertionX: CGFloat = 0
    }

    var item: Item
    var target: Target?
}

/// The views behind each pane and tab, asked where they are while dragging.
/// Screen coordinates work across the sidebar and the content, which SwiftUI
/// lays out apart from each other.
final class PaneAnchors {
    let panes = NSMapTable<NSUUID, NSView>.strongToWeakObjects()
    let tabBars = NSMapTable<NSUUID, NSView>.strongToWeakObjects()
    let tabs = NSMapTable<NSUUID, NSView>.strongToWeakObjects()

    /// A view's frame in its window, or nil when it isn't in one.
    static func frame(of view: NSView?) -> NSRect? {
        guard let view, view.window != nil else { return nil }
        return view.convert(view.bounds, to: nil)
    }

    func pane(at point: NSPoint, in window: NSWindow) -> UUID? {
        for case let id as NSUUID in panes.keyEnumerator().allObjects {
            let view = panes.object(forKey: id)
            if view?.window === window, Self.frame(of: view)?.contains(point) == true { return id as UUID }
        }
        return nil
    }
}

extension WindowModel {
    /// Follows a drag with the pointer, showing where it would land.
    func dragMoved(_ item: PaneDrag.Item) {
        NSCursor.closedHand.set()
        let new = PaneDrag(item: item, target: dropTarget(for: item))
        if drag != new { drag = new }
    }

    func dragEnded() {
        defer {
            drag = nil
            NSCursor.arrow.set()
        }
        guard let drag, let target = drag.target, let pane = panes[target.paneID] else { return }
        switch drag.item {
        case .tab(let id): move(id, to: target.place, of: pane)
        case .file(let url): open(url, at: target.place, of: pane)
        }
    }

    // MARK: Files and folders dragged from the explorer or Finder

    /// Shows where they would land.
    func filesDragged(_ urls: [URL], over window: NSWindow?) {
        guard let first = urls.first else { return }
        var target = dropTarget(for: .file(first), window: window)
        // A folder opens as a project, wherever in the pane it's let go.
        if urls.contains(where: \.isFolder) { target?.place = .center }
        let new = PaneDrag(item: .file(first), target: target)
        if drag != new { drag = new }
    }

    func filesDragEnded() {
        drag = nil
    }

    /// Folders open as projects, and files in the pane they're dropped on.
    func filesDropped(_ urls: [URL], over window: NSWindow?) {
        filesDragged(urls, over: window)
        let target = drag?.target
        drag = nil
        // As in Terminal, what's dropped on a shell is typed as its path.
        if let target, target.place == .center, let session = panes[target.paneID]?.selected?.terminal {
            session.type(urls.map { ShellCommand.quote($0.plainPath) }.joined(separator: " ") + " ")
            return activate(.terminal(session))
        }
        for url in urls where url.isFolder { openProject?(url) }
        let files = urls.filter { !$0.isFolder }
        guard let target, let pane = panes[target.paneID], let first = files.first else { return }
        open(first, at: target.place, of: pane)
        // The others join it.
        for url in files.dropFirst() { open(url) }
    }

    private func dropTarget(for item: PaneDrag.Item, window: NSWindow? = nil) -> PaneDrag.Target? {
        // A drag from the system has no event of its own to ask.
        guard let window = window ?? NSApp.currentEvent?.window else { return nil }
        let point = window.mouseLocationOutsideOfEventStream
        guard let id = anchors.pane(at: point, in: window), let pane = panes[id],
              let frame = PaneAnchors.frame(of: anchors.panes.object(forKey: id as NSUUID))
        else { return nil }

        // Over the tab bar, it goes between two tabs.
        if let bar = PaneAnchors.frame(of: anchors.tabBars.object(forKey: id as NSUUID)), bar.contains(point) {
            var index = pane.tabs.count, x: CGFloat = 0
            for (position, tab) in pane.tabs.enumerated() {
                guard let slot = PaneAnchors.frame(of: anchors.tabs.object(forKey: tab.id as NSUUID)) else { continue }
                if point.x < slot.midX {
                    index = position
                    x = slot.minX - frame.minX - 1
                    break
                }
                x = slot.maxX - frame.minX + 1
            }
            return .init(paneID: id, place: .tab(index), insertionX: x)
        }

        // Near a side it splits there; in the middle it moves into the pane.
        let x = (point.x - frame.minX) / max(1, frame.width)
        let y = (frame.maxY - point.y) / max(1, frame.height)
        let distances: [(PaneEdge, CGFloat)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        if let (edge, distance) = distances.min(by: { $0.1 < $1.1 }), distance < 0.28, canSplit(pane, at: edge) {
            // Nothing to split off from an empty pane, or with its only tab.
            // Pressing on a file in the explorer already opened it somewhere.
            let dragged = switch item {
            case .tab(let id): id
            case .file(let url): pane.tabs.first { $0.document?.url == url }?.id
            }
            if !pane.tabs.isEmpty, pane.tabs.map(\.id) != [dragged].compactMap({ $0 }) { return .init(paneID: id, place: .edge(edge)) }
        }
        return .init(paneID: id, place: .center)
    }
}
