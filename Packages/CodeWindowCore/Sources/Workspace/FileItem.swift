import Foundation

/// One entry in the file explorer: a file, folder or symbolic link.
public struct FileItem: Identifiable, Hashable, Sendable {
    public let url: URL
    /// Whether the entry is a real folder. A link to a folder isn't one, so
    /// the tree can never loop back into itself.
    public let isDirectory: Bool

    public var id: URL { url }
    public var name: String { url.lastPathComponent }

    public init(url: URL, isDirectory: Bool) {
        self.url = url
        self.isDirectory = isDirectory
    }
}

extension FileItem {
    /// Names the explorer leaves out unless asked to show everything.
    public static let namesHiddenByDefault: Set<String> = [
        ".git", ".DS_Store", "node_modules", "__pycache__",
    ]

    /// Lists one folder, without looking inside its subfolders. Folders come
    /// first, then names in the order Finder uses (`file2` before `file10`).
    public static func contents(
        of folder: URL,
        hiding hiddenNames: Set<String> = namesHiddenByDefault
    ) throws -> [FileItem] {
        try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { !hiddenNames.contains($0.lastPathComponent) }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey])
                // Built from the folder's own URL, so every path in the tree
                // starts the same way and can be compared.
                let isDirectory = values?.isDirectory ?? false
                return FileItem(
                    url: folder.appending(path: url.lastPathComponent, directoryHint: .notDirectory),
                    isDirectory: isDirectory)
            }
            .sorted { first, second in
                if first.isDirectory != second.isDirectory { return first.isDirectory }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
    }
}

extension URL {
    /// The path as plain text, without a slash at the end.
    public var plainPath: String {
        let path = path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// The real location, with every symbolic link followed. File events use
    /// these paths, so a workspace has to as well.
    public var resolvedFolder: URL {
        guard let resolved = realpath(plainPath, nil) else { return self }
        defer { free(resolved) }
        return URL(filePath: String(cString: resolved), directoryHint: .notDirectory)
    }

    /// Whether this is `folder` or somewhere inside it.
    public func isInside(_ folder: URL) -> Bool {
        let path = plainPath, folderPath = folder.plainPath
        return path == folderPath || path.hasPrefix(folderPath == "/" ? "/" : folderPath + "/")
    }
}
