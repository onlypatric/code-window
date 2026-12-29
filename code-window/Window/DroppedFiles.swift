import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Workspace

/// The files and folders in a drag, from the explorer or from another app.
enum DroppedFiles {
    static func urls(on pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let found = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
        // Finder may send a reference to the file instead of its path.
        return found.compactMap { url in
            guard let path = (url as NSURL).filePathURL?.path(percentEncoded: false) else { return nil }
            let plain = URL(filePath: path, directoryHint: .notDirectory)
            let file = URL(filePath: plain.plainPath, directoryHint: .notDirectory)
            // The same file must have the same URL however it was reached.
            return file.deletingLastPathComponent().resolvedFolder
                .appending(path: file.lastPathComponent, directoryHint: .notDirectory)
        }
    }
}

extension URL {
    var isFolder: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: plainPath, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

/// Dropping onto a folder in the explorer.
struct FolderDrop: DropDelegate {
    let model: WindowModel
    let folder: URL

    func dropEntered(info: DropInfo) {
        model.dropFolder = folder
    }

    func dropExited(info: DropInfo) {
        if model.dropFolder == folder { model.dropFolder = nil }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if model.dropFolder != folder { model.dropFolder = folder }
        let comesFromInside = model.folder.map { root in DroppedFiles.urls().allSatisfy { $0.isInside(root) } } == true
        return DropProposal(operation: comesFromInside || NSEvent.modifierFlags.contains(.command) ? .move : .copy)
    }

    func performDrop(info: DropInfo) -> Bool {
        model.dropFolder = nil
        let urls = DroppedFiles.urls(), moving = NSEvent.modifierFlags.contains(.command)
        guard !urls.isEmpty else { return false }
        // Once the drag is over, so a question can be asked.
        Task { model.drop(urls, into: folder, movingOutsiders: moving) }
        return true
    }
}

/// Dropping onto the panes, or onto a sidebar without a folder.
struct ContentDrop: DropDelegate {
    let model: WindowModel

    func dropUpdated(info: DropInfo) -> DropProposal? {
        model.filesDragged(DroppedFiles.urls(), over: NSApp.window(at: NSEvent.mouseLocation))
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        model.filesDragEnded()
    }

    func performDrop(info: DropInfo) -> Bool {
        let urls = DroppedFiles.urls(), window = NSApp.window(at: NSEvent.mouseLocation)
        guard !urls.isEmpty else { return false }
        model.filesDropped(urls, over: window)
        return true
    }
}

private extension NSApplication {
    /// The frontmost of this app's windows under a point on the screen.
    func window(at point: NSPoint) -> NSWindow? {
        orderedWindows.first { $0.isVisible && $0.frame.contains(point) }
    }
}
