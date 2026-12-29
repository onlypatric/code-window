import Foundation

/// The scripts of a `package.json`, ready to run.
public struct PackageScripts: Equatable, Sendable, Identifiable {
    public struct Script: Equatable, Sendable, Identifiable {
        public var name: String
        /// What it does, as written in the file.
        public var body: String
        public var id: String { name }
    }

    public var folder: URL
    public var scripts: [Script]
    /// `npm`, `pnpm`, `yarn` or `bun`, from the lock file.
    public var manager: String

    public var id: URL { folder }

    public func command(for script: Script) -> String {
        "\(manager) run \(ShellCommand.quote(script.name))"
    }

    /// Reads a folder's scripts. The lock file may be higher up, as in a monorepo.
    public static func read(_ folder: URL, project: URL) -> PackageScripts? {
        struct Package: Decodable { let scripts: [String: String]? }
        let file = folder.appending(path: "package.json", directoryHint: .notDirectory)
        guard let data = try? Data(contentsOf: file), let package = try? JSONDecoder().decode(Package.self, from: data),
              let scripts = package.scripts, !scripts.isEmpty else { return nil }
        // The ones used every day come first.
        let usual = ["dev", "start", "build", "test", "lint"]
        let sorted = scripts.map { Script(name: $0.key, body: $0.value) }
            .sorted { (usual.firstIndex(of: $0.name) ?? usual.count, $0.name) < (usual.firstIndex(of: $1.name) ?? usual.count, $1.name) }
        return PackageScripts(folder: folder, scripts: sorted, manager: manager(for: folder, project: project))
    }

    private static func manager(for start: URL, project: URL) -> String {
        let locks = [("pnpm-lock.yaml", "pnpm"), ("yarn.lock", "yarn"), ("bun.lock", "bun"), ("bun.lockb", "bun"), ("package-lock.json", "npm")]
        var folder = start
        while true {
            if let found = locks.first(where: { FileManager.default.fileExists(atPath: folder.appending(path: $0.0).plainPath) }) {
                return found.1
            }
            guard folder.plainPath != project.plainPath, folder.isInside(project) else { return "npm" }
            folder = folder.deletingLastPathComponent()
        }
    }
}
