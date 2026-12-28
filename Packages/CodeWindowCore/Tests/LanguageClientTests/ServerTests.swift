import Foundation
import Synchronization
import Testing
@testable import LanguageClient

private let tools = LanguageTools(environment: ProcessInfo.processInfo.environment.merging([
    "PATH": (try? FileManager.default.contentsOfDirectory(atPath: NSHomeDirectory() + "/.nvm/versions/node"))?.first { $0.hasPrefix("v") }
        .map { NSHomeDirectory() + "/.nvm/versions/node/\($0)/bin:" + (ProcessInfo.processInfo.environment["PATH"] ?? "") }
        ?? ProcessInfo.processInfo.environment["PATH"] ?? "",
]) { $1 })

private func isInstalled(_ kind: ServerKind) -> Bool { tools.command(for: kind, project: URL(filePath: "/none")) != nil }

/// A small project on disk, with one server running in it.
private final class Project {
    let folder: URL
    init(_ files: [String: String]) throws {
        let made = FileManager.default.temporaryDirectory.appending(path: "ServerTests-\(UUID().uuidString)")
        for (path, text) in files {
            let url = made.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        folder = URL(filePath: made.path.replacingOccurrences(of: "/var/", with: "/private/var/"), directoryHint: .notDirectory)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
    func url(_ path: String) -> URL { folder.appending(path: path, directoryHint: .notDirectory) }
    func text(_ path: String) -> String { (try? String(contentsOf: url(path), encoding: .utf8)) ?? "" }

    func start(_ kind: ServerKind, open path: String, language: String) async throws -> LanguageServer {
        let server = try await LanguageServer.start(try #require(tools.command(for: kind, project: folder)), in: folder) { _ in }
        server.open(url(path), language: language, text: text(path))
        return server
    }
}

/// These use the real servers, and are skipped where they aren't installed.
@Suite(.timeLimit(.minutes(2)))
struct TypeScriptTests {
    private let project = try! Project([
        "tsconfig.json": #"{"compilerOptions":{"strict":true,"module":"esnext","moduleResolution":"bundler","target":"esnext"},"include":["src"]}"#,
        "src/user.ts": "export interface User { name: string }\n/** Says hello. */\nexport function greet(user: User): string {\n  return user.name;\n}\n",
        "src/main.ts": "import { greet } from \"./user\";\n\nconst n: number = greet({ name: \"Ada\" });\ngreet({ name: \"Bob\" });\n",
        "src/other.ts": "gree\n",
    ])

    @Test(.enabled(if: isInstalled(.typescript))) func findsErrorsAndSeesEdits() async throws {
        let server = try await project.start(.typescript, open: "src/main.ts", language: "typescript"), url = project.url("src/main.ts")
        #expect(try await server.diagnostics(url)?.filter { $0.severity == .error }.map(\.message) == ["Type 'string' is not assignable to type 'number'."])
        server.change(url, Edit(range: .init(start: .init(line: 2, character: 9), end: .init(line: 2, character: 15)), newText: "string"))
        // An unused constant is only a hint.
        #expect(try await server.diagnostics(url)?.map(\.severity) == [.hint])
        server.stop()
    }

    @Test(.enabled(if: isInstalled(.typescript))) func navigatesAndRenames() async throws {
        let server = try await project.start(.typescript, open: "src/main.ts", language: "typescript"), url = project.url("src/main.ts")
        let place = Position(line: 3, character: 2)
        let definition = try await server.definition(url, at: place)
        #expect(definition == [Location(url: project.url("src/user.ts"), range: .init(start: .init(line: 2, character: 16), end: .init(line: 2, character: 21)))])
        #expect(try await server.references(url, at: place).count == 4)
        #expect(try await server.hover(url, at: place)?.contents.text.contains("Says hello.") == true)
        let edits = try #require(try await server.rename(url, at: place, to: "welcome")).edits
        #expect(edits[url]?.count == 3 && edits[project.url("src/user.ts")]?.count == 1)
        #expect(try await server.symbols(in: url).contains { $0.name == "n" })
        #expect(try await server.symbols(named: "greet").contains { $0.url == project.url("src/user.ts") })
        server.stop()
    }

    @Test(.enabled(if: isInstalled(.typescript))) func completionsBringTheirImports() async throws {
        let server = try await project.start(.typescript, open: "src/other.ts", language: "typescript"), url = project.url("src/other.ts")
        let list = try await server.completions(url, at: .init(line: 0, character: 4))
        let item = try #require(list.items.first { $0.label == "greet" })
        let full = try await server.resolve(item)
        #expect(full.additionalTextEdits?.contains { $0.newText.contains("import") && $0.newText.contains("./user") } == true)
        // The same as a quick fix.
        server.change(url, Edit(range: .init(start: .init(line: 0, character: 4), end: .init(line: 0, character: 4)), newText: "t"))
        let problems = try #require(try await server.diagnostics(url))
        let fixes = try await server.fixes(url, in: problems[0].range, for: problems)
        let fix = try #require(fixes.first { $0.title.contains("import") }, "\(fixes.map(\.title))")
        #expect(try await server.edit(for: fix)?.edits[url]?.isEmpty == false)
        server.stop()
    }

    @Test(.enabled(if: isInstalled(.typescript))) func noticesFilesChangedByOthers() async throws {
        let server = try await project.start(.typescript, open: "src/main.ts", language: "typescript"), url = project.url("src/main.ts")
        _ = try await server.diagnostics(url)
        try Data("export function greet(user: { name: string }): number { return 1 }\n".utf8).write(to: project.url("src/user.ts"))
        server.filesDidChange([(project.url("src/user.ts"), .changed)])
        #expect(try await server.diagnostics(url)?.contains { $0.severity == .error } == false)
        server.stop()
    }

    @Test(.enabled(if: isInstalled(.typescript))) func aStoppedServerAnswersWithAnError() async throws {
        let closed = Mutex(false)
        let server = try await LanguageServer.start(try #require(tools.command(for: .typescript, project: project.folder)), in: project.folder) {
            if case .closed = $0 { closed.withLock { $0 = true } }
        }
        kill(server.processID, SIGKILL)
        await #expect(throws: (any Error).self) { try await server.hover(project.url("src/main.ts"), at: .init(line: 0, character: 0)) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(closed.withLock { $0 })
    }
}

@Suite(.timeLimit(.minutes(2)))
struct OtherServerTests {
    @Test(.enabled(if: isInstalled(.ty))) func python() async throws {
        let project = try Project([
            "app/__init__.py": "", "app/lib.py": "def add(a: int, b: int) -> int:\n    return a + b\n",
            "app/main.py": "import os\nfrom app.lib import add\nx: str = add(1, 2)\n\n\ndef f( ):\n  return add\n",
        ])
        let url = project.url("app/main.py")
        let types = try await project.start(.ty, open: "app/main.py", language: "python")
        #expect(try await types.diagnostics(url)?.count == 1)
        #expect(try await types.definition(url, at: .init(line: 2, character: 10)).first?.url == project.url("app/lib.py"))
        #expect(try await types.symbols(named: "add").contains { $0.name == "add" })
        let style = try await project.start(.ruff, open: "app/main.py", language: "python")
        #expect(try await style.diagnostics(url)?.contains { $0.message.contains("os") } == true)
        #expect(try await !style.format(url, tabSize: 4, usesSpaces: true).isEmpty)
        types.stop()
        style.stop()
    }

    @Test(.enabled(if: isInstalled(.css))) func webLanguages() async throws {
        let project = try Project(["a.css": "a { colr: red; }\nb { col }\n", "i.html": "<div>\n<sp\n</div>\n", "x.json": "{ \"a\": 1,, }"])
        let css = try await project.start(.css, open: "a.css", language: "css")
        #expect(try await css.diagnostics(project.url("a.css"))?.contains { $0.message.contains("colr") } == true)
        #expect(try await css.completions(project.url("a.css"), at: .init(line: 1, character: 7)).items.contains { $0.label == "color" })
        let html = try await project.start(.html, open: "i.html", language: "html")
        #expect(try await html.completions(project.url("i.html"), at: .init(line: 1, character: 3)).items.contains { $0.label == "span" })
        let json = try await project.start(.json, open: "x.json", language: "json")
        #expect(try await json.diagnostics(project.url("x.json"))?.count == 1)
        for server in [css, html, json] { server.stop() }
    }
}
