import Foundation
import GitClient

/// A real repository in a temporary folder, with a real "server" beside it.
final class TestRepository {
    let folder: URL
    let server: URL
    let repository: Repository
    let environment: [String: String]

    init(cloneOf other: TestRepository? = nil) async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "GitTests-\(UUID().uuidString)")
        folder = base.appending(path: "work")
        server = other?.server ?? base.appending(path: "server.git")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The person's own settings mustn't matter, or be changed.
        environment = ProcessInfo.processInfo.environment.merging([
            "GIT_CONFIG_GLOBAL": base.appending(path: "config").path, "GIT_CONFIG_NOSYSTEM": "1", "HOME": base.path,
        ]) { $1 }
        let git = Git(folder: folder, environment: environment)
        if other != nil {
            try await git.run("clone", "-q", server.path, ".")
        } else {
            try await git.run("init", "-q", "-b", "main")
        }
        guard let found = try await Repository.find(at: folder, environment: environment) else { throw CocoaError(.fileNoSuchFile) }
        repository = found
        try await found.setPerson(name: "Ada", email: "ada@example.com")
    }

    deinit { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    func write(_ path: String, _ text: String) throws {
        let url = folder.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func read(_ path: String) -> String? { try? String(contentsOf: folder.appending(path: path), encoding: .utf8) }
    func delete(_ path: String) throws { try FileManager.default.removeItem(at: folder.appending(path: path)) }

    /// Commits everything, the way the app does.
    func commitAll(_ message: String) async throws {
        try await repository.commit(.init(files: try await repository.state().changes), message: message)
    }

    func createServer() async throws {
        try FileManager.default.createDirectory(at: server, withIntermediateDirectories: true)
        try await Git(folder: server, environment: environment).run("init", "-q", "--bare", "-b", "main")
        try await repository.connect(to: server.path)
    }

    func branch(_ name: String, remote: String? = nil) async throws -> Branch {
        guard let branch = try await repository.state().branches.first(where: { $0.name == name && $0.remote == remote })
        else { throw CocoaError(.fileNoSuchFile) }
        return branch
    }

    /// Everything that undo has to put back.
    func fingerprint() async throws -> String {
        let git = repository.git
        let status = try await git.run("status", "--porcelain=v2", "--branch", "--untracked-files=all").text
        let refs = try await git.run("for-each-ref", "refs/heads").text
        var files = ""
        let enumerator = FileManager.default.enumerator(atPath: folder.path)
        while let path = enumerator?.nextObject() as? String {
            if path == ".git" { enumerator?.skipDescendants(); continue }
            if let text = read(path) { files += path + "=" + text + "\n" }
        }
        return status + refs + files.split(separator: "\n").sorted().joined(separator: "\n")
    }
}
