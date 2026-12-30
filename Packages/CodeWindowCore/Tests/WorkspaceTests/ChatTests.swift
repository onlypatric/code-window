import Foundation
import Synchronization
import Testing
@testable import Workspace

private func makeFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "chat-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder.appending(path: ".git"), withIntermediateDirectories: true)
    try Data("one\ntwo\nthree\n".utf8).write(to: folder.appending(path: "a.txt"))
    try Data("KEY=hunter2\n".utf8).write(to: folder.appending(path: ".env"))
    return folder
}

private func tools(_ folder: URL) -> ProjectTools {
    ProjectTools(root: folder, isTrusted: true, paths: { ["a.txt", ".env"] })
}

/// Says what it was told to, one reply per request.
private final class Script_: ChatClient {
    let replies: Mutex<[[ChatEvent]]>
    let seen = Mutex<[[ChatMessage]]>([])
    init(_ replies: [[ChatEvent]]) { self.replies = Mutex(replies) }

    func reply(to messages: [ChatMessage], tools: [ToolSpec], model: String, contextLength: Int) -> AsyncThrowingStream<ChatEvent, Error> {
        seen.withLock { $0.append(messages) }
        let events = replies.withLock { $0.isEmpty ? [.text("done")] : $0.removeFirst() }
        return AsyncThrowingStream { continuation in
            events.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}

private func call(_ name: String, _ arguments: String) -> ChatEvent { .call(ToolCall(name: name, arguments: arguments)) }

@MainActor private func waitForProposal(_ session: ChatSession) async {
    for _ in 0..<500 where session.pending == nil { try? await Task.sleep(for: .milliseconds(10)) }
}

struct ChatTests {
    @Test func staysInsideTheFolder() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createSymbolicLink(atPath: folder.plainPath + "/out", withDestinationPath: "/etc")
        try FileManager.default.createSymbolicLink(atPath: folder.plainPath + "/dangling", withDestinationPath: "/tmp/not-there-\(UUID())")
        for path in ["../x", "/etc/passwd", "~/x", "a/../../x", "out/passwd", "out/new", "dangling", "", "."] {
            #expect(throws: (any Error).self) { try ToolGuard.resolve(path, in: folder) }
        }
        #expect(try ToolGuard.resolve("new/file.txt", in: folder).plainPath == folder.plainPath + "/new/file.txt")
        #expect(try ToolGuard.resolve(folder.plainPath + "/a.txt", in: folder).lastPathComponent == "a.txt")
    }

    @Test func knowsSecretsAndRiskyFiles() {
        for path in [".env", "web/.env.local", "prod.env", "certs/a.pem", "NOTIFICATION-KEYS.txt", "secrets.json", ".git/config"] {
            #expect(ToolGuard.looksSecret(path), "\(path)")
        }
        for path in [".env.example", "django-password.ts", "tokens.css", "app.py"] { #expect(!ToolGuard.looksSecret(path), "\(path)") }
        #expect(ToolGuard.warning(forWriting: "eslint.config.mjs") != nil)
        #expect(ToolGuard.warning(forWriting: "a.ts") == nil)
        #expect(ToolGuard.visible("ls\u{202E}x\u{1B}") == "ls⟨U+202E⟩x⟨U+1B⟩")
    }

    @Test func neverWritesIntoGit() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for path in [".git/hooks/pre-commit", ".GIT/config"] {
            let step = await tools(folder).step(ToolCall(name: "write_file", arguments: #"{"path":"\#(path)","content":"x"}"#), limit: 1000)
            guard case .done(let result) = step else { Issue.record("\(path) was proposed"); continue }
            #expect(result.hasPrefix("Error"))
        }
    }

    @Test @MainActor func changesNothingWithoutAYes() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = Script_([
            [call("write_file", #"{"path":"new.txt","content":"x"}"#), call("run_command", #"{"command":"touch ran"}"#)],
        ])
        let session = ChatSession()
        session.model = "m"
        session.send("go", client: client, tools: tools(folder))
        await waitForProposal(session)
        #expect(!FileManager.default.fileExists(atPath: folder.plainPath + "/new.txt"))
        session.decide(false, note: "not now")
        await waitForProposal(session)
        #expect(session.pending?.change == .command("touch ran"))
        #expect(!FileManager.default.fileExists(atPath: folder.plainPath + "/ran"))
        session.stop()
        await session.finished()
        #expect(!FileManager.default.fileExists(atPath: folder.plainPath + "/new.txt"))
        #expect(!FileManager.default.fileExists(atPath: folder.plainPath + "/ran"))
        #expect(session.pending == nil)
    }

    @Test @MainActor func doesWhatWasApproved() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let client = Script_([
            [call("edit_file", #"{"path":"a.txt","old_text":"two","new_text":"2"}"#)],
            [call("run_command", #"{"command":"cat a.txt; read x; echo after"}"#)],
            [call("read_file", #"{"path":"a.txt","from_line":2,"to_line":2}"#)],
        ])
        let session = ChatSession()
        session.model = "m"
        session.send("go", client: client, tools: tools(folder))
        for _ in 0..<2 {
            await waitForProposal(session)
            session.decide(true)
        }
        await session.finished()
        #expect(try String(contentsOf: folder.appending(path: "a.txt"), encoding: .utf8) == "one\n2\nthree\n")
        let answers = client.seen.withLock { $0.last!.filter { $0.role == .tool }.map(\.text) }
        #expect(answers[0] == "Written.")
        #expect(answers[1].contains("Exit status 0") && answers[1].contains("after"))
        #expect(answers[2].contains("\n2"))
    }

    @Test func leavesAChangedFileAlone() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tools = tools(folder)
        guard case .ask(let proposal) = await tools.step(ToolCall(name: "write_file", arguments: #"{"path":"a.txt","content":"x"}"#), limit: 1000)
        else { Issue.record("Not proposed"); return }
        try Data("mine".utf8).write(to: folder.appending(path: "a.txt"))
        #expect(await tools.perform(proposal, limit: 1000).hasPrefix("Error"))
        #expect(try String(contentsOf: folder.appending(path: "a.txt"), encoding: .utf8) == "mine")
    }

    @Test func holdsSecretsBackFromModelsElsewhere() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var tools = tools(folder)
        let read = ToolCall(name: "read_file", arguments: #"{"path":".env"}"#)
        let search = ToolCall(name: "search", arguments: #"{"query":"hunter2"}"#)
        guard case .done = await tools.step(read, limit: 1000), case .done(let found) = await tools.step(search, limit: 1000)
        else { Issue.record("A local model reads freely"); return }
        #expect(found.contains("hunter2"))
        tools.guardsSecrets = true
        guard case .ask = await tools.step(read, limit: 1000), case .done(let held) = await tools.step(search, limit: 1000)
        else { Issue.record("Should ask"); return }
        #expect(!held.contains("hunter2"))
    }

    @Test func stopsACommandThatRunsTooLong() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var tools = tools(folder)
        tools.commandTimeout = .milliseconds(500)
        guard case .ask(let proposal) = await tools.step(ToolCall(name: "run_command", arguments: #"{"command":"sleep 30"}"#), limit: 1000)
        else { Issue.record("Not proposed"); return }
        let start = Date()
        #expect(await tools.perform(proposal, limit: 1000).contains("Stopped after"))
        #expect(-start.timeIntervalSinceNow < 10)
    }

    @Test func trimsOldToolAnswersFirst() {
        let big = String(repeating: "word ", count: 2000)
        let history: [ChatMessage] = [
            .init(.system, "s"), .init(.user, "first"), .init(.assistant, "", toolCalls: [ToolCall(name: "read_file", arguments: "{}")]),
            .init(.tool, big), .init(.assistant, "ok"), .init(.user, "second"),
        ]
        let (kept, left) = ContextBudget(limit: 2000).fit(history, tools: [])
        #expect(left == 1 && kept.count == history.count)
        #expect(kept[3].text == ContextBudget.removed)
        let (fewer, _) = ContextBudget(limit: 2000).fit([.init(.system, "s"), .init(.user, big), .init(.assistant, big), .init(.user, "now")], tools: [])
        #expect(fewer.map(\.text) == ["s", "now"])
    }

    @Test func readsBothKindsOfStream() throws {
        var ollama = ReplyDecoder(kind: .ollama)
        #expect(try ollama.read(#"{"message":{"content":"Hi"},"done":false}"#) == [.text("Hi")])
        let events = try ollama.read(#"{"message":{"content":"","tool_calls":[{"id":"1","function":{"name":"search","arguments":{"query":"x"}}}]},"done":true,"prompt_eval_count":10,"eval_count":2}"#)
        #expect(events == [.call(ToolCall(id: "1", name: "search", arguments: #"{"query":"x"}"#)), .usage(TokenUsage(prompt: 10, reply: 2))])
        #expect(throws: ChatFailure.self) { try ollama.read(#"{"error":"model not found"}"#) }

        var open = ReplyDecoder(kind: .openAI)
        #expect(try open.read(#"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"read_file","arguments":"{\"pa"}}]}}]}"#) == [])
        #expect(try open.read(#"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"th\":\"a\"}"}}]}}]}"#) == [])
        #expect(try open.read("data: [DONE]") == [.call(ToolCall(id: "c1", name: "read_file", arguments: #"{"path":"a"}"#))])
    }

    @Test func knowsWhatStaysOnThisMac() {
        #expect(ModelServer.ollama.isOnThisMac)
        #expect(!ModelServer(name: "x", kind: .openAI, address: "https://localhost.example.com/v1").isOnThisMac)
        #expect(ModelServer(name: "x", kind: .openAI, address: "file:///etc").url == nil)
    }
}
