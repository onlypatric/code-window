import Foundation

/// The environment the person's terminal has. Apps started from the Dock get
/// a much smaller one, without tools from Homebrew or nvm.
public enum ShellEnvironment {
    /// Asks the login shell, in a folder. Falls back to the app's own
    /// environment if the shell takes too long or prints something odd.
    @concurrent
    public static func load(in folder: URL) async -> [String: String] {
        let own = ProcessInfo.processInfo.environment
        let mark = "__CODE_WINDOW_\(UUID().uuidString)__"
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: own["SHELL"] ?? "/bin/zsh")
        // Startup files can print things, so the part that matters is marked.
        process.arguments = ["-l", "-i", "-c", "printf %s \(mark); /usr/bin/env -0; printf %s \(mark)"]
        process.currentDirectoryURL = folder
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return own }
        let timeout = DispatchWorkItem { process.terminate(); kill(process.processIdentifier, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: timeout)
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        timeout.cancel()
        return parse(text, mark: mark).map { own.merging($0) { $1 } } ?? own
    }

    static func parse(_ text: String, mark: String) -> [String: String]? {
        let parts = text.components(separatedBy: mark)
        guard parts.count == 3 else { return nil }
        var environment: [String: String] = [:]
        for entry in parts[1].split(separator: "\0") {
            let pair = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if pair.count == 2 { environment[pair[0]] = pair[1] }
        }
        return environment["PATH"] == nil ? nil : environment
    }
}
