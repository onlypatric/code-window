import Foundation

/// What the Git screens show. These are plain values, so the screens can be
/// designed and previewed without a repository.
struct CommitItem: Identifiable, Equatable {
    let id: String
    var parents: [String]
    var title: String
    var details = ""
    var author: String
    var date: Date
    var labels: [BranchLabel] = []
    var files: [FileChange] = []
    /// Not on GitHub yet, so nobody else has it.
    var isOnlyHere = false

    var isMerge: Bool { parents.count > 1 }
}

/// A branch name shown beside its newest commit.
struct BranchLabel: Identifiable, Equatable, Hashable {
    enum Place { case here, online, both }

    var name: String
    var place: Place
    var isCurrent = false

    var id: String { "\(name)-\(place)" }
}

struct FileChange: Identifiable, Equatable {
    enum Kind { case new, edited, deleted, renamed, conflicted }

    var path: String
    var kind: Kind
    var added = 0
    var removed = 0
    var chunks: [DiffChunk] = []

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
}

struct DiffChunk: Identifiable, Equatable {
    struct Line: Identifiable, Equatable {
        enum Kind { case same, added, removed }
        let id: Int
        var kind: Kind
        var number: Int
        var text: String
    }

    let id: Int
    var lines: [Line]
}

/// Where things stand, in words, and the one thing worth doing next.
struct GitSituation: Equatable {
    enum Mood { case calm, ready, attention }

    var mood: Mood
    var title: LocalizedStringResource
    var explanation: LocalizedStringResource
    var action: LocalizedStringResource?
    var actionSymbol = "arrow.up"
}
