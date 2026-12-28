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
                return FileItem(url: url, isDirectory: values?.isDirectory ?? false)
            }
            .sorted { first, second in
                if first.isDirectory != second.isDirectory { return first.isDirectory }
                return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
    }
}
