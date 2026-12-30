import Foundation

/// The servers Code Window knows, and which files they're for.
public enum ServerKind: String, CaseIterable, Sendable {
    case typescript, ty, ruff, html, css, json

    /// The servers for a file, most important first, and what they call its language.
    public static func servers(forFile name: String) -> (kinds: [ServerKind], language: String)? {
        switch (name.lowercased() as NSString).pathExtension {
        case "ts", "mts", "cts": ([.typescript], "typescript")
        case "tsx": ([.typescript], "typescriptreact")
        case "js", "mjs", "cjs": ([.typescript], "javascript")
        case "jsx": ([.typescript], "javascriptreact")
        case "py", "pyi": ([.ty, .ruff], "python")
        case "html", "htm": ([.html], "html")
        case "css": ([.css], "css")
        case "json": ([.json], "json")
        case "jsonc": ([.json], "jsonc")
        default: nil
        }
    }

    public var displayName: String {
        switch self {
        case .typescript: "TypeScript"
        case .ty: "Python"
        case .ruff: "Ruff"
        case .html: "HTML"
        case .css: "CSS"
        case .json: "JSON"
        }
    }

    /// Files these servers care about when they change on disk.
    public static func isWatched(_ name: String) -> Bool {
        servers(forFile: name) != nil || ["toml", "lock", "cfg"].contains((name as NSString).pathExtension)
    }
}

/// Finds the servers: the project's own first, then the app's copies.
///
/// The app's copies live in a folder of their own, so nothing is installed
/// globally and no project is changed.
public struct LanguageTools: Sendable {
    public let folder: URL
    public let environment: [String: String]

    public static let defaultFolder = URL.applicationSupportDirectory.appending(path: "CodeWindow/tools", directoryHint: .notDirectory)

    public init(folder: URL = defaultFolder, environment: [String: String]) {
        self.folder = folder
        self.environment = environment
    }

    /// How to start a server for a project, or nil if it isn't installed.
    public func command(for kind: ServerKind, project: URL) -> LanguageServer.Command? {
        switch kind {
        case .typescript:
            #if arch(arm64)
            let name = "node_modules/@typescript/typescript-darwin-arm64/lib/tsc"
            #else
            let name = "node_modules/@typescript/typescript-darwin-x64/lib/tsc"
            #endif
            // The program itself, without Node around it. Only version 7 has
            // it, so projects on older versions get the app's copy.
            guard let path = existing([project.appending(path: name), folder.appending(path: name)]) else { return nil }
            let settings: JSONValue = ["suggest": ["autoImports": true], "preferences": [
                "includePackageJsonAutoImports": "auto",
                // Otherwise renaming an import only gives it another name in that file.
                "useAliasesForRenames": false,
            ]]
            return .init(executable: path, arguments: ["--lsp", "--stdio"], environment: environment,
                         settings: ["typescript": settings, "javascript": settings, "js/ts": settings])
        case .ty, .ruff:
            // One chosen by hand comes first.
            let chosen = environment["CODE_WINDOW_VENV"].map { URL(filePath: $0, directoryHint: .isDirectory) }
            let environments = [chosen].compactMap(\.self) + [".venv", "venv"].map { project.appending(path: $0) }
            let name = "bin/\(kind.rawValue)"
            guard let path = existing(environments.map { $0.appending(path: name) } + [folder.appending(path: "python/" + name)])
            else { return nil }
            var environment = environment
            // So the packages the project uses are found.
            if let own = environments.first(where: { isExecutable($0.appending(path: "bin/python")) }) {
                environment["VIRTUAL_ENV"] = own.path(percentEncoded: false)
            }
            return .init(executable: path, arguments: ["server"], environment: environment)
        case .html, .css, .json:
            let script = folder.appending(path: "node_modules/.bin/vscode-\(kind.rawValue)-language-server")
            guard let node = program("node"), FileManager.default.fileExists(atPath: script.path(percentEncoded: false)) else { return nil }
            return .init(
                executable: node, arguments: [script.path(percentEncoded: false), "--stdio"], environment: environment,
                options: ["provideFormatter": true, "embeddedLanguages": ["css": true, "javascript": true]],
                settings: ["css": ["validate": true], "html": ["validate": ["scripts": true, "styles": true]],
                           "json": ["validate": ["enable": true]]])
        }
    }

    /// ShellCheck, from the app's Python tools or else from `PATH`.
    public var shellCheck: URL? {
        existing([folder.appending(path: "python/bin/shellcheck")]) ?? program("shellcheck")
    }

    public struct Missing: Error, Equatable, Sendable {
        /// `node` or `python3`.
        public let program: String
    }

    public struct InstallFailure: Error, Sendable { public let details: String }

    /// Downloads the servers for a kind of file, all in the app's own folder.
    @concurrent
    public func install(for kind: ServerKind) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch kind {
        case .ty, .ruff:
            guard let python = program("python3") else { throw Missing(program: "python3") }
            let environment = folder.appending(path: "python")
            try run(python, ["-m", "venv", environment.path(percentEncoded: false)])
            try run(environment.appending(path: "bin/pip"), ["install", "--disable-pip-version-check", "--upgrade", "ty", "ruff", "shellcheck-py"])
        case .typescript, .html, .css, .json:
            guard let npm = program("npm") else { throw Missing(program: "node") }
            let package = folder.appending(path: "package.json")
            if !FileManager.default.fileExists(atPath: package.path(percentEncoded: false)) {
                try Data(#"{"private":true,"description":"Language tools for Code Window"}"#.utf8).write(to: package)
            }
            try run(npm, ["install", "--no-audit", "--no-fund", "--ignore-scripts", "typescript@7", "vscode-langservers-extracted@4"])
        }
    }

    /// An npm package in the app's folder, or nil if it isn't there.
    public func package(_ name: String) -> URL? {
        let url = folder.appending(path: "node_modules/" + name)
        return FileManager.default.fileExists(atPath: url.appending(path: "package.json").path(percentEncoded: false)) ? url : nil
    }

    /// Downloads npm packages into the app's folder, for tools that aren't
    /// language servers.
    @concurrent
    public func install(packages: [String]) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let npm = program("npm") else { throw Missing(program: "node") }
        let package = folder.appending(path: "package.json")
        if !FileManager.default.fileExists(atPath: package.path(percentEncoded: false)) {
            try Data(#"{"private":true,"description":"Language tools for Code Window"}"#.utf8).write(to: package)
        }
        try run(npm, ["install", "--no-audit", "--no-fund", "--ignore-scripts"] + packages)
    }

    private func run(_ program: URL, _ arguments: [String]) throws {
        let process = Process(), output = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = folder
        process.standardOutput = output
        process.standardError = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        if process.terminationStatus != 0 { throw InstallFailure(details: text) }
    }

    /// `shfmt`, if it's installed.
    public var shfmt: URL? { program("shfmt") }

    private func program(_ name: String) -> URL? {
        existing((environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map { URL(filePath: String($0)).appending(path: name) })
    }

    private func existing(_ candidates: [URL]) -> URL? { candidates.first(where: isExecutable) }

    private func isExecutable(_ url: URL) -> Bool { FileManager.default.isExecutableFile(atPath: url.path(percentEncoded: false)) }
}
