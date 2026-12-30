import Foundation

/// Where a model may reach, and what needs care.
public enum ToolGuard {
    /// The file a model means, if it's inside the folder, links included.
    public static func resolve(_ path: String, in root: URL) throws -> URL {
        let base = root.plainPath
        var relative = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if relative.hasPrefix(base + "/") { relative = String(relative.dropFirst(base.count + 1)) }
        let parts = relative.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !relative.hasPrefix("/"), !relative.hasPrefix("~"), !parts.contains(".."), !parts.isEmpty, !relative.contains("\0") else {
            throw ChatFailure("“\(path)” isn’t a path inside the project. Use paths relative to its root.")
        }
        guard let real = realPath(base) else { throw ChatFailure("The folder is gone.") }
        var current = base
        for part in parts {
            current += "/" + part
            var info = stat()
            // What doesn't exist yet can't lead anywhere.
            guard lstat(current, &info) == 0 else { continue }
            if info.st_mode & S_IFMT == S_IFLNK {
                guard let target = realPath(current), target == real || target.hasPrefix(real + "/") else {
                    throw ChatFailure("“\(path)” is a link that leads out of the project.")
                }
            }
        }
        return root.appending(path: parts.joined(separator: "/"), directoryHint: .notDirectory)
    }

    /// The path with every link followed, as far as it exists.
    static func followed(_ url: URL) -> String {
        var path = url.plainPath, rest: [String] = []
        while path.count > 1 {
            if let real = realPath(path) { return ([real] + rest).joined(separator: "/") }
            rest.insert((path as NSString).lastPathComponent, at: 0)
            path = (path as NSString).deletingLastPathComponent
        }
        return url.plainPath
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Git runs what's in here, so nothing is written into it.
    public static func isInsideGit(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.lowercased() == ".git" }
    }

    /// A file that probably holds keys or passwords.
    public static func looksSecret(_ path: String) -> Bool {
        let parts = path.lowercased().split(separator: "/")
        guard let name = parts.last.map(String.init) else { return false }
        if parts.contains(".git") || parts.contains(".ssh") || parts.contains(".aws") { return true }
        if name.hasPrefix(".env") || name.hasSuffix(".env") {
            return !["example", "sample", "template"].contains { name.hasSuffix($0) }
        }
        let extensionName = (name as NSString).pathExtension
        if ["pem", "key", "p12", "pfx", "keystore", "jks"].contains(extensionName) { return true }
        if [".npmrc", ".netrc", ".pypirc", ".envrc"].contains(name) || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519") { return true }
        // Source code about secrets isn't one; data files with such names are.
        return ["", "json", "yaml", "yml", "txt", "toml", "ini", "cfg", "conf", "xml", "plist"].contains(extensionName)
            && ["secret", "credential", "password", "-keys", "_keys", "apikey", "token"].contains { name.contains($0) }
    }

    /// Why a change to this file deserves a closer look, if it does.
    public static func warning(forWriting path: String) -> String? {
        let parts = path.lowercased().split(separator: "/")
        let name = parts.last.map(String.init) ?? ""
        let isRun = name == "package.json" || name == "makefile" || name == "pyproject.toml" || name.contains(".config.")
            || name.hasPrefix(".eslintrc") || name.hasPrefix("tsconfig") || name == ".envrc"
            || parts.contains { [".codewindow", ".husky", ".vscode"].contains(String($0)) }
        if isRun { return "Tools run or obey this file, including the project check that the model can start without asking." }
        return looksSecret(path) ? "This file looks like it holds secrets." : nil
    }

    /// Shows characters that could hide what a command or a change does.
    public static func visible(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            let properties = scalar.properties
            if scalar != "\n", scalar != "\t", properties.generalCategory == .control || properties.generalCategory == .format {
                result += "⟨U+\(String(scalar.value, radix: 16, uppercase: true))⟩"
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
