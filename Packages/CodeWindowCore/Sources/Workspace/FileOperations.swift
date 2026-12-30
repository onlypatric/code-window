import Foundation

/// Changes the explorer makes to files. Nothing here overwrites or
/// permanently deletes anything.
public enum FileOperations {
    public enum Failure: LocalizedError, Equatable {
        case invalidName(String)
        case alreadyExists(String)
        case intoItself(String)

        public var errorDescription: String? {
            switch self {
            case .invalidName(let name):
                String(localized: "“\(name)” can’t be used as a name.")
            case .alreadyExists(let name):
                String(localized: "“\(name)” already exists in this folder.")
            case .intoItself(let name):
                String(localized: "“\(name)” can’t go inside itself.")
            }
        }
    }

    /// Creates an empty file with an unused name, such as `untitled 2`.
    public static func createFile(in folder: URL) throws -> URL {
        let url = unusedURL(in: folder, base: "untitled", fileExtension: "")
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Creates a folder with an unused name.
    public static func createFolder(in folder: URL) throws -> URL {
        let url = unusedURL(in: folder, base: "untitled folder", fileExtension: "")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// Renames a file or folder and returns where it is now.
    public static func rename(_ url: URL, to name: String) throws -> URL {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw Failure.invalidName(name)
        }
        guard name != url.lastPathComponent else { return url }

        let target = url.deletingLastPathComponent().appending(path: name, directoryHint: .notDirectory)
        // `readme` to `README` finds itself on a disk that ignores case.
        let onlyCaseChanges = name.lowercased() == url.lastPathComponent.lowercased()
        if exists(target), !onlyCaseChanges { throw Failure.alreadyExists(name) }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Whether moving something into a folder would change anything.
    public static func canMove(_ url: URL, into folder: URL) -> Bool {
        !folder.isInside(url) && url.deletingLastPathComponent().plainPath != folder.plainPath
    }

    /// Moves a file or folder into another folder and returns where it is now.
    public static func move(_ url: URL, into folder: URL) throws -> URL {
        let name = url.lastPathComponent
        guard !folder.isInside(url) else { throw Failure.intoItself(name) }
        let target = folder.appending(path: name, directoryHint: .notDirectory)
        guard url.deletingLastPathComponent().plainPath != folder.plainPath else { return target }
        guard !exists(target) else { throw Failure.alreadyExists(name) }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    /// Copies a file or folder into a folder, under a number if the name is taken.
    public static func copy(_ url: URL, into folder: URL) throws -> URL {
        guard !folder.isInside(url) else { throw Failure.intoItself(url.lastPathComponent) }
        var target = folder.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
        if exists(target) {
            target = unusedURL(in: folder, base: url.deletingPathExtension().lastPathComponent, fileExtension: url.pathExtension)
        }
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    /// Copies a file or folder next to itself, as `name copy.txt`.
    public static func duplicate(_ url: URL) throws -> URL {
        let fileExtension = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent + " copy"
        let target = unusedURL(in: url.deletingLastPathComponent(), base: base, fileExtension: fileExtension)
        try FileManager.default.copyItem(at: url, to: target)
        return target
    }

    /// The items without the ones inside another of them, which go with their
    /// folder anyway, in path order.
    public static func outermost(_ urls: some Sequence<URL>) -> [URL] {
        let byPath = Dictionary(urls.map { ($0.plainPath, $0) }, uniquingKeysWith: { first, _ in first })
        return byPath.keys.sorted().compactMap { path in
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if byPath[parent] != nil { return nil }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return byPath[path]
        }
    }

    public static func moveToTrash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    /// Lets everyone who can read a script also run it.
    public static func makeExecutable(_ url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.plainPath)
        let mode = (attributes[.posixPermissions] as? Int) ?? 0o644
        try FileManager.default.setAttributes(
            [.posixPermissions: mode | (mode & 0o444) >> 2], ofItemAtPath: url.plainPath)
    }

    private static func unusedURL(in folder: URL, base: String, fileExtension: String) -> URL {
        let suffix = fileExtension.isEmpty ? "" : "." + fileExtension
        var number = 1
        while true {
            let name = (number == 1 ? base : "\(base) \(number)") + suffix
            let url = folder.appending(path: name, directoryHint: .notDirectory)
            if !exists(url) { return url }
            number += 1
        }
    }

    /// Also true for a link that points nowhere, which `fileExists` misses.
    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.plainPath)) != nil
    }
}
