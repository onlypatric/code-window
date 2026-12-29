import Foundation

/// The files a window had open and how they were arranged, to bring back the
/// next time its folder is opened.
public struct SavedSession: Codable, Equatable, Sendable {
    public struct File: Codable, Equatable, Sendable {
        public var path: String
        /// Where the cursor was, counted from 0.
        public var line: Int
        public var column: Int

        public init(path: String, line: Int = 0, column: Int = 0) {
            self.path = path
            self.line = line
            self.column = column
        }
    }

    public indirect enum Part: Codable, Equatable, Sendable {
        case pane(files: [File], selected: Int?, isActive: Bool)
        case split(isHorizontal: Bool, parts: [Part], fractions: [Double])

        /// Without files that are gone, and without the panes left empty.
        public func keeping(_ exists: (String) -> Bool) -> Part? {
            switch self {
            case .pane(let files, let selected, let isActive):
                let kept = files.filter { exists($0.path) }
                guard !kept.isEmpty else { return nil }
                let path = selected.flatMap { files.indices.contains($0) ? files[$0].path : nil }
                return .pane(files: kept, selected: kept.firstIndex { $0.path == path } ?? 0, isActive: isActive)
            case .split(let isHorizontal, let parts, let fractions):
                let kept = zip(parts, fractions).compactMap { part, share in part.keeping(exists).map { ($0, share) } }
                if kept.count <= 1 { return kept.first?.0 }
                let total = kept.reduce(0) { $0 + $1.1 }
                return .split(isHorizontal: isHorizontal, parts: kept.map(\.0), fractions: kept.map { $0.1 / total })
            }
        }
    }

    public var layout: Part

    public init(layout: Part) {
        self.layout = layout
    }

    private static func key(_ folder: URL) -> String { "session:" + folder.plainPath }

    public static func load(for folder: URL, from defaults: UserDefaults = .standard) -> SavedSession? {
        defaults.data(forKey: key(folder)).flatMap { try? JSONDecoder().decode(SavedSession.self, from: $0) }
    }

    /// Nil forgets the folder's session.
    public static func save(_ session: SavedSession?, for folder: URL, to defaults: UserDefaults = .standard) {
        defaults.set(session.flatMap { try? JSONEncoder().encode($0) }, forKey: key(folder))
    }
}
