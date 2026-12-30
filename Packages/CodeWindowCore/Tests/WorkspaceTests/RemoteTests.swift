import Foundation
import Testing
@testable import Workspace

/// A "server" that is another folder here: a stand-in for `ssh` runs the
/// command on this Mac.
private struct Server {
    let base: URL, remote: URL, ssh: URL, project: RemoteProject, sync: RemoteSync, mirror: URL

    init(_ files: [String: String]) throws {
        base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: "remote-\(UUID().uuidString)", directoryHint: .isDirectory)
        remote = base.appending(path: "server/my project", directoryHint: .isDirectory)
        for (path, text) in files {
            let url = remote.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        ssh = base.appending(path: "ssh")
        try Data("#!/bin/sh\nfor last; do :; done\nexec /bin/sh -c \"$last\"\n".utf8).write(to: ssh)
        try FileOperations.makeExecutable(ssh)
        project = try RemoteProject(host: "me@server", path: remote.plainPath)
        mirror = project.mirror(in: base.appending(path: "copies", directoryHint: .isDirectory))
        sync = RemoteSync(project: project, mirror: mirror, ssh: ssh)
    }

    func there(_ path: String) -> String? { try? String(contentsOf: remote.appending(path: path), encoding: .utf8) }
    func here(_ path: String) -> String? { try? String(contentsOf: mirror.appending(path: path), encoding: .utf8) }
    func write(_ text: String, there path: String) throws { try Data(text.utf8).write(to: remote.appending(path: path)) }
    func write(_ text: String, here path: String) throws {
        let url = mirror.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    func remove() { try? FileManager.default.removeItem(at: base) }
}

struct RemoteTests {
    @Test func copiesAndCarriesChangesBothWays() async throws {
        let server = try Server(["a.py": "one\n", "src/it's b.txt": "two\n", "node_modules/x.js": "no", ".git/config": "no"])
        defer { server.remove() }
        let first = try await server.sync.sync()
        #expect(first.downloaded == ["a.py", "src/it's b.txt"])
        #expect(server.here("src/it's b.txt") == "two\n")
        #expect(server.here("node_modules/x.js") == nil && server.here(".git/config") == nil)
        #expect(RemoteProject.of(server.mirror, in: server.base.appending(path: "copies", directoryHint: .isDirectory)) == server.project)

        try server.write("mine\n", here: "a.py")
        try server.write("new\n", here: "new dir/c.sh")
        let up = try await server.sync.sync(only: ["a.py", "new dir/c.sh"])
        #expect(up.uploaded == ["a.py", "new dir/c.sh"])
        #expect(server.there("a.py") == "mine\n" && server.there("new dir/c.sh") == "new\n")
        #expect(server.there("a.py.cwtmp") == nil)

        try server.write("theirs\n", there: "a.py")
        #expect(try await server.sync.sync().downloaded == ["a.py"])
        #expect(server.here("a.py") == "theirs\n")
    }

    @Test func neverOverwritesAChangeOnBothSides() async throws {
        let server = try Server(["a.txt": "start\n"])
        defer { server.remove() }
        _ = try await server.sync.sync()
        try server.write("mine\n", here: "a.txt")
        try server.write("theirs\n", there: "a.txt")
        #expect(try await server.sync.sync().conflicts == ["a.txt"])
        #expect(try await server.sync.sync(only: ["a.txt"]).conflicts == ["a.txt"])
        #expect(server.here("a.txt") == "mine\n" && server.there("a.txt") == "theirs\n")
        _ = try await server.sync.sync(keepingMine: ["a.txt"])
        #expect(server.there("a.txt") == "mine\n")
    }

    @Test func deletesThereOnlyWhenAllowed() async throws {
        let server = try Server(["a.txt": "1", "b.txt": "2"])
        defer { server.remove() }
        _ = try await server.sync.sync()
        try FileManager.default.removeItem(at: server.mirror.appending(path: "a.txt"))
        #expect(try await server.sync.sync().toDelete == ["a.txt"])
        #expect(server.there("a.txt") == "1")
        _ = try await server.sync.sync(deleting: ["a.txt"])
        #expect(server.there("a.txt") == nil && server.there("b.txt") == "2")

        // Losing the whole copy fetches it again and deletes nothing.
        try FileManager.default.removeItem(at: server.mirror)
        let again = try await server.sync.sync()
        #expect(again.downloaded == ["b.txt"] && again.toDelete.isEmpty)
        #expect(server.there("b.txt") == "2")
    }

    @Test func refusesNamesThatWouldBeOptionsOrEscape() {
        #expect(throws: RemoteFailure.self) { try RemoteProject(host: "-oProxyCommand=x", path: "/a") }
        #expect(throws: RemoteFailure.self) { try RemoteProject(host: "a b", path: "/a") }
        #expect(throws: RemoteFailure.self) { try RemoteProject(host: "h", path: "relative") }
        #expect(throws: RemoteFailure.self) { try RemoteProject(host: "h", path: "/") }
        #expect(RemoteSync.parse("1 2 ./ok\n1 2 ./../out\n1 2 /etc/x\n") == ["ok": "1 2"])
    }
}
