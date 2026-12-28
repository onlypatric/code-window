import CoreServices
import Foundation

/// Folders whose contents changed, grouped over a short time.
public struct FolderChanges: Sendable, Equatable {
    /// Paths of the changed folders, without a slash at the end.
    public var folders: Set<String>
    /// Folders where the system lost track, so everything inside may differ.
    public var needRescan: Set<String>
    /// The files that changed, and whether they still exist.
    public var files: [String: FileState] = [:]

    public enum FileState: Sendable { case created, changed, deleted }

    /// Whether the contents of this folder may have changed.
    public func affects(_ folder: URL) -> Bool {
        folders.contains(folder.plainPath) || needRescan.contains { folder.isInside(URL(filePath: $0)) }
    }
}

public enum FolderWatcher {
    /// Folders that change a lot and aren't shown, such as during `npm install`.
    public static let ignoredNames: Set<String> = [".git", "node_modules", "__pycache__", ".venv", "venv"]

    /// Reports changes anywhere inside `root`, until the caller stops
    /// listening. `root` must be a resolved path.
    public static func changes(in root: URL, latency: TimeInterval = 0.2) -> AsyncStream<FolderChanges> {
        AsyncStream { continuation in
            let receiver = Receiver(root: root.plainPath, continuation: continuation)
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(receiver).toOpaque(),
                // The stream keeps the receiver alive for as long as it exists.
                retain: { info in
                    guard let info else { return nil }
                    return UnsafeRawPointer(Unmanaged<Receiver>.fromOpaque(info).retain().toOpaque())
                },
                release: { info in
                    guard let info else { return }
                    Unmanaged<Receiver>.fromOpaque(info).release()
                },
                copyDescription: nil)

            let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
                guard let info else { return }
                let paths = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                Unmanaged<Receiver>.fromOpaque(info).takeUnretainedValue().receive(
                    (0..<count).map { (String(cString: paths[$0]), flags[$0]) })
            }

            guard let stream = FSEventStreamCreate(
                nil, callback, &context, [root.plainPath] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
            else {
                continuation.finish()
                return
            }
            let queue = DispatchQueue(label: "FolderWatcher")
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)

            nonisolated(unsafe) let running = stream
            continuation.onTermination = { _ in
                queue.async {
                    FSEventStreamStop(running)
                    FSEventStreamInvalidate(running)
                    FSEventStreamRelease(running)
                }
            }
        }
    }

    private final class Receiver: Sendable {
        let root: String
        let continuation: AsyncStream<FolderChanges>.Continuation

        init(root: String, continuation: AsyncStream<FolderChanges>.Continuation) {
            self.root = root
            self.continuation = continuation
        }

        func receive(_ events: [(path: String, flags: FSEventStreamEventFlags)]) {
            var changes = FolderChanges(folders: [], needRescan: [])
            for event in events {
                let path = event.path.count > 1 && event.path.hasSuffix("/")
                    ? String(event.path.dropLast()) : event.path
                let isFolder = event.flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
                let names = path.dropFirst(root.count).split(separator: "/")
                // The folder that holds an ignored one did change, though.
                if names.dropLast().contains(where: { FolderWatcher.ignoredNames.contains(String($0)) }) { continue }
                let isIgnored = names.last.map { FolderWatcher.ignoredNames.contains(String($0)) } ?? false
                if event.flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                    changes.needRescan.insert(path)
                } else {
                    changes.folders.insert((path as NSString).deletingLastPathComponent)
                    if isFolder, !isIgnored { changes.folders.insert(path) }
                    if !isFolder {
                        let exists = FileManager.default.fileExists(atPath: path)
                        let isNew = event.flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated) != 0
                        changes.files[path] = !exists ? .deleted : isNew ? .created : .changed
                    }
                }
            }
            if !changes.folders.isEmpty || !changes.needRescan.isEmpty { continuation.yield(changes) }
        }
    }
}
