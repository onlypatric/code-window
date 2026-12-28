import Foundation

public struct CommitItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var parents: [String]
    public var title: String
    public var details: String
    public var author: String
    public var date: Date
    public var labels: [BranchLabel]
    /// Not on any server yet, so nobody else has it.
    public var isOnlyHere: Bool

    public var isMerge: Bool { parents.count > 1 }

    public init(
        id: String, parents: [String], title: String, details: String = "", author: String, date: Date,
        labels: [BranchLabel] = [], isOnlyHere: Bool = false
    ) {
        self.id = id
        self.parents = parents
        self.title = title
        self.details = details
        self.author = author
        self.date = date
        self.labels = labels
        self.isOnlyHere = isOnlyHere
    }
}

/// A branch name shown beside its newest commit.
public struct BranchLabel: Identifiable, Equatable, Hashable, Sendable {
    public enum Place: Sendable { case here, online, both }

    /// The plain name, without the server's.
    public var name: String
    public var place: Place
    public var isCurrent: Bool
    /// The server, for a branch that's only there.
    public var remote: String?

    public var id: String { "\(remote ?? "")/\(name)-\(place)" }

    public init(name: String, place: Place, isCurrent: Bool = false, remote: String? = nil) {
        self.name = name
        self.place = place
        self.isCurrent = isCurrent
        self.remote = remote
    }
}

public struct FileChange: Identifiable, Equatable, Sendable {
    public enum Kind: Sendable { case new, edited, deleted, conflicted }

    /// Relative to the repository.
    public var path: String
    public var kind: Kind
    public var added: Int
    public var removed: Int
    /// Already chosen for the next commit, in the terminal.
    public var isStaged: Bool

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }

    public init(path: String, kind: Kind, added: Int = 0, removed: Int = 0, isStaged: Bool = false) {
        self.path = path
        self.kind = kind
        self.added = added
        self.removed = removed
        self.isStaged = isStaged
    }
}

public struct Branch: Identifiable, Equatable, Sendable {
    public var name: String
    public var commit: String
    /// The matching branch on the server, such as `origin/main`.
    public var upstream: String?
    /// The server's name, for a branch that's only there.
    public var remote: String?

    public var id: String { (remote ?? "") + "/" + name }
    public var isRemote: Bool { remote != nil }
}

/// Everything the Git tab shows, read in one go.
public struct RepositoryState: Equatable, Sendable {
    /// Something that was started and isn't finished.
    public enum Operation: Equatable, Sendable { case merge, takeBack, copy, rebase }

    /// The branch you're on, or nil when looking at an old version.
    public var branch: String?
    /// The commit you're on, or nil before the first one.
    public var head: String?
    public var upstream: String?
    /// Commits here that the server doesn't have, and the other way round.
    public var ahead = 0
    public var behind = 0
    public var changes: [FileChange] = []
    public var branches: [Branch] = []
    public var commits: [CommitItem] = []
    /// There's more history than was read.
    public var hasMore = false
    public var operation: Operation?
    /// The branch being merged in, if that's what is going on.
    public var incomingName: String?
    public var remotes: [Remote] = []
    /// Changes set aside on the current branch.
    public var hasSetAside = false

    public var conflicts: [FileChange] { changes.filter { $0.kind == .conflicted } }
    public init() {}
}

public struct Remote: Equatable, Sendable {
    public var name: String
    public var address: String

    public init(name: String, address: String) {
        self.name = name
        self.address = address
    }

    /// What people call the server: GitHub, or the name in its address.
    public var displayName: String {
        var host = address
        if let url = URL(string: address), let name = url.host() {
            host = name
        } else if let colon = address.firstIndex(of: ":"), !address.hasPrefix("/") {
            // user@server:path
            host = String(address[..<colon]).components(separatedBy: "@").last ?? address
        } else {
            return URL(filePath: address).deletingPathExtension().lastPathComponent
        }
        switch host.lowercased() {
        case "github.com", "ssh.github.com": return "GitHub"
        case "gitlab.com": return "GitLab"
        case "bitbucket.org": return "Bitbucket"
        default: return host
        }
    }
}

/// Where things stand, from most to least pressing.
public enum Situation: Equatable, Sendable {
    case conflicts(Int)
    /// All conflicts are decided; only the last step is missing.
    case readyToFinish(RepositoryState.Operation)
    case rebasing
    case oldVersion
    case noCommits
    case setAside
    case bothHaveCommits(ahead: Int, behind: Int)
    case serverHasCommits(Int)
    case commitsToPush(Int)
    case newBranchToPush
    case onlyOnThisMac
    case uncommittedChanges(Int)
    case upToDate

    public init(_ state: RepositoryState) {
        if !state.conflicts.isEmpty {
            self = .conflicts(state.conflicts.count)
        } else if state.operation == .rebase {
            self = .rebasing
        } else if let operation = state.operation {
            self = .readyToFinish(operation)
        } else if state.head == nil {
            self = .noCommits
        } else if state.branch == nil {
            self = .oldVersion
        } else if state.hasSetAside {
            self = .setAside
        } else if state.ahead > 0, state.behind > 0 {
            self = .bothHaveCommits(ahead: state.ahead, behind: state.behind)
        } else if state.behind > 0 {
            self = .serverHasCommits(state.behind)
        } else if state.upstream != nil, state.ahead > 0 {
            self = .commitsToPush(state.ahead)
        } else if state.remotes.isEmpty {
            self = .onlyOnThisMac
        } else if state.upstream == nil {
            self = .newBranchToPush
        } else if !state.changes.isEmpty {
            self = .uncommittedChanges(state.changes.count)
        } else {
            self = .upToDate
        }
    }
}
