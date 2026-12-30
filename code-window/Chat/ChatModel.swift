import AppKit
import LanguageClient
import Observation
import Workspace

/// One chat tab: the conversation and where it goes.
@Observable
final class ChatModel: Identifiable {
    let id = UUID()
    let session = ChatSession()
    private(set) var models: [ModelInfo] = []
    private(set) var failure: String?
    private(set) var loaded: [LoadedModel] = []
    private(set) var memory = ProcessMemory.system()
    var draft = ""
    var attaches = false

    var serverID = UUID(uuidString: UserDefaults.standard.string(forKey: "chatServer") ?? "") ?? ModelServer.ollama.id

    init(folder: URL?) {
        if let folder {
            // Named after the folder, with its path told apart.
            var hash: UInt64 = 14_695_981_039_346_656_037
            for byte in folder.plainPath.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
            session.file = URL.applicationSupportDirectory.appending(
                path: "CodeWindow/chats/\(folder.lastPathComponent)-\(String(hash, radix: 16)).json", directoryHint: .notDirectory)
        }
        let saved = UserDefaults.standard.integer(forKey: "chatContext")
        if saved > 0 { session.contextLength = saved }
    }

    var server: ModelServer {
        ChatServers.shared.servers.first { $0.id == serverID } ?? ChatServers.shared.servers[0]
    }

    var client: ModelClient { ModelClient(server: server, key: ChatServers.shared.key(for: server)) }

    var info: ModelInfo? { models.first { $0.name == session.model } }

    /// Whether what's sent leaves this Mac.
    var isElsewhere: Bool { !server.isOnThisMac || info?.isElsewhere == true || session.model.hasSuffix("cloud") }

    static let contextSizes = [4096, 8192, 16_384, 32_768, 65_536, 131_072, 262_144]

    func setContext(_ length: Int) {
        session.contextLength = length
        UserDefaults.standard.set(length, forKey: "chatContext")
    }

    /// Asks the server what it has.
    func refresh() async {
        UserDefaults.standard.set(serverID.uuidString, forKey: "chatServer")
        let client = client
        do {
            let found = try await client.models()
            guard client.server == server else { return }
            models = found
            failure = nil
            let saved = UserDefaults.standard.string(forKey: "chatModel \(serverID)")
            let name = [session.model, saved ?? ""].first { name in found.contains { $0.name == name } } ?? found.first?.name ?? ""
            await choose(name)
        } catch {
            models = []
            session.model = ""
            failure = error.localizedDescription
        }
    }

    func choose(_ name: String) async {
        session.model = name
        guard let info else { return }
        UserDefaults.standard.set(name, forKey: "chatModel \(serverID)")
        let detailed = (try? await client.details(of: info)) ?? info
        guard session.model == name, let index = models.firstIndex(where: { $0.name == name }) else { return }
        models[index] = detailed
        session.usesTools = detailed.usesTools
        if let most = detailed.contextLength, session.contextLength > most { session.contextLength = most }
    }

    func updateMemory() async {
        memory = ProcessMemory.system()
        loaded = server.kind == .ollama ? (try? await client.loaded()) ?? [] : []
    }

    func unload(_ name: String) async {
        try? await client.unload(name)
        try? await Task.sleep(for: .milliseconds(500))
        await updateMemory()
    }

    // MARK: Sending

    /// The file you were just reading, and what's selected in it.
    func attachment(from window: WindowModel) -> (label: String, text: String)? {
        guard let document = window.lastFile, let editor = document.editor else { return nil }
        let url = document.url
        let path = window.relativePath(of: url)
        let selection = editor.textView.selectedRange()
        guard selection.length > 0 else {
            return (url.lastPathComponent, "About the file \(path).")
        }
        let selected = (editor.text as NSString).substring(with: selection)
        let line = editor.position(selection.location).line + 1
        return (String(localized: "Selection in \(url.lastPathComponent)"), "From \(path), line \(line):\n```\n\(selected)\n```")
    }

    func send(in window: WindowModel) {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !session.isBusy, !session.model.isEmpty else { return }
        if attaches, let attachment = attachment(from: window) { text += "\n\n" + attachment.text }
        draft = ""
        attaches = false
        session.send(text, client: client, tools: tools(for: window))
    }

    private func tools(for window: WindowModel) -> ProjectTools? {
        guard let folder = window.folder else { return nil }
        var tools = ProjectTools(
            root: folder, isTrusted: window.isTrusted,
            paths: { [weak window] in await window?.filePaths() ?? [] },
            unsaved: { [weak window] in await window?.unsavedTexts ?? [:] },
            environment: { [weak window] in await window?.loginEnvironment() ?? [:] })
        tools.guardsSecrets = isElsewhere && UserDefaults.standard.object(forKey: "chatGuardsSecrets") as? Bool != false
        if window.isTrusted {
            tools.problems = { [weak window] path in await window?.checkedProblems(under: path) ?? "" }
        }
        if let remote = window.remote {
            tools.server = remote.project
            tools.exchange = { [weak remote] in
                await remote?.refresh()
                await remote?.finished()
            }
        }
        tools.imports = { [weak window] path in await window?.importsDescription(of: path) ?? "" }
        return tools
    }
}

extension WindowModel {
    /// A fresh project check, as lines of text.
    func checkedProblems(under path: String?) async -> String {
        checkProject()
        await checker.finished()
        var found = checker.problems
        if let path, path != "." { found = found.filter { $0.path == path || $0.path.hasPrefix(path + "/") } }
        if found.isEmpty { return (["No problems."] + checker.notes).joined(separator: "\n") }
        let lines = found.prefix(200).map { "\($0.path):\($0.line):\($0.column) \($0.severity) \($0.code) \($0.message)" }
        return "\(found.count) problems.\n" + (lines + checker.notes).joined(separator: "\n")
    }

    func importsDescription(of path: String) async -> String {
        guard let folder else { return "" }
        await imports.update(root: folder) { [weak self] in await self?.filePaths() ?? [] }
        guard let graph = imports.graph else { return "The imports are still being read." }
        let own = graph.imports[path]?.map(\.path) ?? [], others = graph.importers[path] ?? []
        if own.isEmpty, others.isEmpty { return "Nothing known about imports of \(path)." }
        return "Imports:\n" + own.joined(separator: "\n") + "\nImported by:\n" + others.joined(separator: "\n")
    }
}
