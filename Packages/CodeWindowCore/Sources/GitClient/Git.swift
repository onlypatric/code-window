import Foundation

/// Runs the `git` command in one folder.
public struct Git: Sendable {
    public struct Output: Sendable {
        public let status: Int32
        public let data: Data
        public let errorText: String
        public var text: String { String(decoding: data, as: UTF8.self) }
        /// The output without the line break at the end.
        public var line: String { text.trimmingCharacters(in: .newlines) }
        public var isSuccess: Bool { status == 0 }
    }

    public let folder: URL
    /// The person's own environment, so hooks and login helpers are found.
    public let environment: [String: String]

    public init(folder: URL, environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.folder = folder
        self.environment = environment
    }

    /// Runs a command and throws an explanation if it fails.
    @discardableResult
    public func run(_ arguments: [String], input: Data? = nil, extra: [String: String] = [:]) async throws -> Output {
        let output = try await attempt(arguments, input: input, extra: extra)
        guard output.isSuccess else { throw GitFailure(output) }
        return output
    }

    @discardableResult
    public func run(_ arguments: String..., input: Data? = nil) async throws -> Output {
        try await run(arguments, input: input)
    }

    /// Runs a command that's allowed to fail.
    public func attempt(_ arguments: [String], input: Data? = nil, extra: [String: String] = [:]) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        // The file system monitor is a program a repository can choose.
        process.arguments = ["-c", "core.fsmonitor=false", "-c", "core.quotePath=false"] + arguments
        process.currentDirectoryURL = folder

        var environment = environment
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_PREFIX"] { environment[key] = nil }
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        environment["GIT_LITERAL_PATHSPECS"] = "1"
        environment["GIT_EDITOR"] = "true"
        environment["GIT_MERGE_AUTOEDIT"] = "no"
        environment["LC_ALL"] = "en_US.UTF-8"
        environment["LANGUAGE"] = "en"
        environment.merge(extra) { $1 }
        process.environment = environment

        let output = Pipe(), errors = Pipe(), stdin = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = input == nil ? FileHandle.nullDevice : stdin
        let running = RunningProcess(process)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let queue = DispatchQueue.global(qos: .userInitiated)
                queue.async {
                    do {
                        try running.start()
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                    if let input {
                        // Git may stop reading early; that mustn't end the app.
                        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                        // Threads of their own: waiting here for more queued
                        // work could use up every thread the queues have.
                        Thread.detachNewThread {
                            try? stdin.fileHandleForWriting.write(contentsOf: input)
                            try? stdin.fileHandleForWriting.close()
                        }
                    }
                    // Both at once, so neither can fill up and block Git.
                    let errorData = Box(Data())
                    let done = DispatchSemaphore(value: 0)
                    Thread.detachNewThread {
                        errorData.value = errors.fileHandleForReading.readDataToEndOfFile()
                        done.signal()
                    }
                    let data = output.fileHandleForReading.readDataToEndOfFile()
                    done.wait()
                    process.waitUntilExit()
                    continuation.resume(returning: Output(
                        status: process.terminationStatus, data: data,
                        errorText: String(decoding: errorData.value, as: UTF8.self)))
                }
            }
        } onCancel: {
            running.stop()
        }
    }

    private var executable: URL {
        let folders = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let path = folders.map { $0 + "/git" }.first { FileManager.default.isExecutableFile(atPath: $0) }
        return URL(filePath: path ?? "/usr/bin/git")
    }
}

/// `Process` isn't marked as safe to share; the lock makes sure a cancelled
/// command is stopped, or never started.
private final class RunningProcess: @unchecked Sendable {
    private let process: Process
    private let lock = NSLock()
    private var isCancelled = false

    init(_ process: Process) { self.process = process }

    func start() throws {
        try lock.withLock {
            if isCancelled { throw CancellationError() }
            try process.run()
        }
    }

    func stop() {
        lock.withLock {
            isCancelled = true
            if process.isRunning { process.terminate() }
        }
    }
}

private final class Box<Value>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}
