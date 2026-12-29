import Foundation
import Observation
import Synchronization
import Workspace

/// The Run panel of one window: what was typed, what's running and what it
/// printed.
@Observable
final class RunModel {
    var isVisible = false
    var language = Script.Language(rawValue: UserDefaults.standard.string(forKey: "runLanguage") ?? "") ?? .bash {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "runLanguage") }
    }
    /// What's in the input field.
    var input = ""
    var height = UserDefaults.standard.object(forKey: "runPanelHeight") as? Double ?? 220 {
        didSet { UserDefaults.standard.set(height, forKey: "runPanelHeight") }
    }
    /// Goes up to move the keyboard to the input field.
    private(set) var focusRequest = 0

    private(set) var output = ""
    private(set) var script: Script?
    private(set) var isRunning = false
    private(set) var exitStatus: Int32?
    private(set) var duration: Duration?
    /// Why a script couldn't be started.
    private(set) var failure: String?

    @ObservationIgnored private var process: RunningScript?
    @ObservationIgnored private var environment: [String: String] = [:]
    /// Tells output of an earlier run from the current one.
    @ObservationIgnored private var generation = 0
    /// Commands typed here before, the latest last.
    @ObservationIgnored private var history = UserDefaults.standard.stringArray(forKey: "runHistory") ?? []
    @ObservationIgnored private var historyPosition: Int?

    func show(focusing: Bool) {
        isVisible = true
        if focusing { focusRequest += 1 }
    }

    /// Runs a script, stopping the one before.
    func run(_ script: Script, environment: [String: String]) {
        stop()
        generation += 1
        let generation = generation
        self.script = script
        self.environment = environment
        output = ""
        exitStatus = nil
        duration = nil
        failure = nil
        isVisible = true

        var environment = environment
        // There's no terminal to draw on or to page through.
        environment.merge(["TERM": "dumb", "NO_COLOR": "1", "PAGER": "cat", "GIT_PAGER": "cat", "PYTHONUNBUFFERED": "1"]) { $1 }
        let buffer = OutputBuffer()
        let start = ContinuousClock.now
        do {
            process = try RunningScript(script, environment: environment) { [weak self] data in
                // Many small pieces become one update of the screen.
                guard buffer.append(data) else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(30))
                    let text = buffer.take()
                    if let self, self.generation == generation { self.output = text }
                }
            } onExit: { [weak self] status in
                Task { @MainActor in
                    guard let self, self.generation == generation else { return }
                    self.output = buffer.take()
                    self.exitStatus = status
                    self.duration = .now - start
                    self.isRunning = false
                    self.process = nil
                }
            }
            isRunning = true
        } catch {
            failure = error.localizedDescription
        }
    }

    func runAgain() {
        if let script { run(script, environment: environment) }
    }

    func stop() {
        process?.stop()
    }

    /// The command, how it ended and what it printed, for an assistant.
    var report: String? {
        guard let script, !output.isEmpty || failure != nil else { return nil }
        let command = script.arguments.first == "-c" ? script.title
            : ([script.executable.hasPrefix("/usr/bin/env") ? "" : (script.executable as NSString).lastPathComponent]
                + script.arguments.filter { $0 != "-u" }).filter { !$0.isEmpty }.joined(separator: " ")
        return ProblemReport.text(command: command, exitStatus: exitStatus, output: failure ?? output)
    }

    func clear() {
        output = ""
    }

    /// A line for the running program, such as an answer to `input()`.
    func send(_ line: String) {
        process?.send(line + "\n")
    }

    // MARK: History

    func remember(_ code: String) {
        history = Array((history.filter { $0 != code } + [code]).suffix(100))
        historyPosition = nil
        UserDefaults.standard.set(history, forKey: "runHistory")
    }

    /// Puts an earlier or later command in the input field.
    func recall(earlier: Bool) {
        let position = (historyPosition ?? history.count) + (earlier ? -1 : 1)
        if position >= history.count {
            if historyPosition != nil { input = "" }
            historyPosition = nil
        } else if position >= 0 {
            historyPosition = position
            input = history[position]
        }
    }
}

/// Collects output on the thread that reads it.
private nonisolated final class OutputBuffer: Sendable {
    private let state = Mutex((text: OutputText(), isWaiting: false))

    /// Whether someone has to be told that there's new text.
    func append(_ data: Data) -> Bool {
        state.withLock { state in
            state.text.append(data)
            defer { state.isWaiting = true }
            return !state.isWaiting
        }
    }

    func take() -> String {
        state.withLock { state in
            state.isWaiting = false
            return (state.text.isTruncated ? "… earlier output was dropped\n" : "") + state.text.text
        }
    }
}
