import Foundation

/// A file with places that two branches changed differently.
public struct ConflictedFile: Equatable, Sendable {
    public enum Choice: Sendable { case mine, theirs, both }

    public struct Place: Identifiable, Equatable, Sendable {
        public let id: Int
        public var mine: String
        public var theirs: String
        public var choice: Choice?

        public init(id: Int, mine: String, theirs: String, choice: Choice? = nil) {
            self.id = id
            self.mine = mine
            self.theirs = theirs
            self.choice = choice
        }
    }

    enum Part: Equatable, Sendable {
        case text(String)
        case place(Int)
    }

    public let path: String
    public var places: [Place]
    var parts: [Part]
    /// One side deleted the file, or it isn't text: the choice is between
    /// whole files. `mine` and `theirs` then describe them.
    public var isWholeFile = false

    public var isDecided: Bool { places.allSatisfy { $0.choice != nil } }

    public init(path: String, places: [Place]) {
        self.path = path
        self.places = places
        parts = places.map { .place($0.id) }
    }

    /// Finds the markers Git writes into a file. Nil if there are none.
    init?(path: String, text: String) {
        self.path = path
        places = []
        parts = []
        enum Side { case none, mine, base, theirs }
        var side = Side.none, plain = "", mine = "", theirs = ""

        // Line by line on scalars: Swift treats "\r\n" as one character.
        var lines: [String] = [], current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            current.append(scalar)
            if scalar == "\n" { lines.append(String(current)); current = .init() }
        }
        if !current.isEmpty { lines.append(String(current)) }

        for line in lines {
            if side == .none, line.hasPrefix("<<<<<<< ") {
                parts.append(.text(plain))
                (plain, mine, theirs, side) = ("", "", "", .mine)
            } else if side == .mine, line.hasPrefix("||||||| ") {
                side = .base
            } else if side == .mine || side == .base, line.trimmingCharacters(in: .newlines) == "=======" {
                side = .theirs
            } else if side == .theirs, line.hasPrefix(">>>>>>> ") {
                parts.append(.place(places.count))
                places.append(Place(id: places.count, mine: mine, theirs: theirs))
                side = .none
            } else {
                switch side {
                case .none: plain += line
                case .mine: mine += line
                case .base: break
                case .theirs: theirs += line
                }
            }
        }
        guard side == .none, !places.isEmpty else { return nil }
        parts.append(.text(plain))
    }

    /// The file with the chosen versions.
    var result: String {
        parts.map { part in
            switch part {
            case .text(let text): return text
            case .place(let index):
                let place = places[index]
                switch place.choice {
                case .mine: return place.mine
                case .theirs: return place.theirs
                case .both: return place.mine + place.theirs
                case nil: return ""
                }
            }
        }.joined()
    }
}

extension Repository {
    public func conflict(in file: FileChange) async throws -> ConflictedFile {
        let url = root.appending(path: file.path)
        if let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8),
           let conflict = ConflictedFile(path: file.path, text: text) { return conflict }

        // Stages 2 and 3 are the two versions. A missing one was deleted.
        let stages = try await git.run("ls-files", "-u", "-z", "--", file.path).data.split(separator: 0)
            .map { String(decoding: $0, as: UTF8.self).split(separator: "\t")[0].split(separator: " ")[2] }
        var conflict = ConflictedFile(path: file.path, places: [
            .init(id: 0, mine: stages.contains("2") ? "" : "deleted", theirs: stages.contains("3") ? "" : "deleted"),
        ])
        conflict.isWholeFile = true
        return conflict
    }

    /// Writes the chosen versions and marks the file as decided.
    public func resolve(_ conflict: ConflictedFile) async throws {
        guard conflict.isDecided else { return }
        let url = root.appending(path: conflict.path)
        guard conflict.isWholeFile, let place = conflict.places.first else {
            // In place, so the file's permissions stay as they were.
            try Data(conflict.result.utf8).write(to: url)
            try await git.run("add", "--", conflict.path)
            return
        }
        let takesTheirs = place.choice == .theirs
        if (takesTheirs ? place.theirs : place.mine) == "deleted" {
            try await git.run("rm", "-q", "--force", "--", conflict.path)
        } else {
            try await git.run("checkout", "-q", takesTheirs ? "--theirs" : "--ours", "--", conflict.path)
            try await git.run("add", "--", conflict.path)
        }
    }

    /// Accepts a file as it is now, after editing it by hand.
    public func markResolved(_ path: String) async throws { try await git.run("add", "-A", "--", path) }

    /// Whether a file still has Git's markers in it.
    public func hasMarkers(_ path: String) -> Bool {
        guard let text = try? String(contentsOf: root.appending(path: path), encoding: .utf8) else { return false }
        return ConflictedFile(path: path, text: text) != nil
    }
}
