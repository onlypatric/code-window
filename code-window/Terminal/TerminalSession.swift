import AppKit
import Observation
import SwiftTerm
import Workspace

/// A shell in a tab. It owns its view, so the shell keeps running while
/// another tab is selected.
@Observable
final class TerminalSession: NSObject, Identifiable, LocalProcessTerminalViewDelegate {
    let id = UUID()
    /// The shell's current folder.
    private(set) var directory: URL
    /// The running command, or nil at the prompt. Only zsh reports this.
    private(set) var runningCommand: String?
    /// The running command, once it has run long enough to be worth showing.
    private(set) var shownCommand: String?
    private(set) var lastExitCode: Int?

    @ObservationIgnored let view: ShellView
    /// Called when the shell ends, such as after `exit`.
    /// Saves every file when this terminal takes over, for an agent in it.
    @ObservationIgnored var savesOnFocus = false
    @ObservationIgnored var onExit: (() -> Void)?
    /// Called when `edit FILE` asks to open a file.
    @ObservationIgnored var onEdit: ((URL) -> Void)?

    /// `edit` has to send this, so text that only passes through the terminal,
    /// such as a downloaded file, can't open anything.
    @ObservationIgnored private let editToken = UUID().uuidString
    @ObservationIgnored private var observation: TerminalOscObservation?
    /// Whether the shell has shown its first prompt.
    @ObservationIgnored private var isReady = false
    /// A command to type at the first prompt.
    @ObservationIgnored private var waitingCommand: String?

    /// The tab's title: what's running, or else the folder.
    var name: String {
        if let shownCommand { return shownCommand }
        return directory.plainPath == NSHomeDirectory() ? "~" : directory.lastPathComponent
    }

    var displayPath: String { (directory.plainPath as NSString).abbreviatingWithTildeInPath }

    /// Whether the last command failed. Stopping one with Control-C isn't a failure.
    var hasFailed: Bool { runningCommand == nil && ![nil, 0, 130].contains(lastExitCode) }

    init(directory: URL) {
        self.directory = directory
        view = ShellView(frame: NSRect(x: 0, y: 0, width: 800, height: 500), options: TerminalOptions(scrollback: 5000))
        super.init()

        view.processDelegate = self
        view.font = EditorSettings.shared.font
        // Option types the characters of the keyboard layout, such as ~ on an
        // Italian one. With the arrow keys it still moves by word.
        view.optionAsMetaKey = false
        view.optionAsMetaKeyForFunctionalKeys = true

        // The codes arrive on another queue. The session owns the observation,
        // so it's captured weakly.
        let session = WeakSession(self)
        observation = view.observeOscEvents(codes: [7, 133, ZshIntegration.editCode]) { event in
            Task { @MainActor in session.value?.receive(code: event.code, payload: event.payload) }
        }
        start()
    }

    private func start() {
        let inherited = ProcessInfo.processInfo.environment
        let shell = inherited["SHELL"] ?? "/bin/zsh"
        let shellName = (shell as NSString).lastPathComponent

        var environment = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        // The SSH agent is needed for `git push`.
        for key in ["SSH_AUTH_SOCK", "TMPDIR", "SHELL"] {
            if let value = inherited[key] { environment.append("\(key)=\(value)") }
        }
        environment.append("TERM_PROGRAM=CodeWindow")
        if shellName == "zsh", let integration = ZshIntegration.environment(editToken: editToken) {
            environment += integration
        }
        view.startProcess(
            executable: shell, args: [], environment: environment,
            // The dash makes it a login shell, which loads the full PATH.
            execName: "-" + shellName, currentDirectory: directory.plainPath)

        // Shells without the integration never report their first prompt.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(shellName == "zsh" ? 5 : 1))
            self?.becomeReady()
        }
    }

    // MARK: Commands

    /// Whether a program is running, so closing the tab would stop it. This
    /// asks the system, so it works for every shell.
    var shellProcess: Int32? { view.process.shellPid > 0 ? view.process.shellPid : nil }

    var isBusy: Bool {
        if runningCommand != nil { return true }
        // While starting, the shell runs programs of its own.
        return isReady && foregroundProgram != nil
    }

    /// Whether a command can be typed now, or as soon as the shell has started.
    var acceptsCommand: Bool { !isBusy && waitingCommand == nil }

    /// Types a command at the prompt and runs it, as if by hand.
    func run(_ command: String) {
        guard isReady else {
            waitingCommand = command
            return
        }
        // Marked as a paste, if the shell knows about those, so plugins don't
        // react to each character. All in one piece, because SwiftTerm's own
        // paste arrives later than keys sent after it.
        let isPasteMarked = view.terminalInputStateSnapshot()?.bracketedPasteMode == true
        let typed = isPasteMarked ? "\u{1B}[200~" + command + "\u{1B}[201~" : command
        // Control-U removes anything half typed. Control-Y brings it back.
        view.send(txt: "\u{15}" + typed + "\r")
    }

    /// Puts text at the prompt without running it.
    func type(_ text: String) {
        view.send(txt: text)
    }

    private func becomeReady() {
        guard !isReady else { return }
        isReady = true
        if let command = waitingCommand {
            waitingCommand = nil
            run(command)
        }
    }

    /// Ends the shell and what it's running, like closing a Terminal window.
    ///
    /// First the program, then the shell once it's back at its prompt. A zsh
    /// that's hung up in the middle of something can die while saving its
    /// history. That leaves a lock behind, which holds up every other shell
    /// for several seconds.
    func terminate() {
        onExit = nil
        // SwiftTerm kills the shell once its view is gone, so keep the view
        // until the shell has ended. One that's stuck is killed after a while.
        Task { [view] in
            hangUpProgram()
            for _ in 0..<20 where foregroundProgram != nil { try? await Task.sleep(for: .milliseconds(50)) }
            // Time to notice the program is gone and show the prompt.
            try? await Task.sleep(for: .milliseconds(isBusy ? 300 : 0))
            hangUpShell()
            for _ in 0..<100 where view.process.shellPid > 0 { try? await Task.sleep(for: .milliseconds(100)) }
        }
    }

    /// The same for all shells when quitting, where nothing can happen later.
    /// Waits about a second at most.
    static func terminateAll(_ sessions: [TerminalSession]) {
        let running = sessions.filter { $0.view.process.shellPid > 0 }
        for session in running {
            session.onExit = nil
            session.hangUpProgram()
        }
        if running.contains(where: \.isBusy) { usleep(300_000) }
        for session in running { session.hangUpShell() }
        let shells = running.map { $0.view.process.shellPid }.filter { $0 > 0 }
        for _ in 0..<35 where !shells.allSatisfy(hasEnded) { usleep(20_000) }
    }

    /// Asks the system, because SwiftTerm can't report it while we wait here.
    private static func hasEnded(_ shell: pid_t) -> Bool {
        var info = siginfo_t()
        // WNOWAIT leaves the result for SwiftTerm to collect.
        let result = waitid(P_PID, id_t(shell), &info, WEXITED | WNOHANG | WNOWAIT)
        return result != 0 || info.si_pid == shell
    }

    /// The process group of the program running in the shell, if any.
    private var foregroundProgram: pid_t? {
        guard let process = view.process, process.shellPid > 0 else { return nil }
        let group = tcgetpgrp(process.childfd)
        return group > 0 && group != process.shellPid ? group : nil
    }

    private func hangUpProgram() {
        if let group = foregroundProgram { killpg(group, SIGHUP) }
    }

    private func hangUpShell() {
        if view.process.shellPid > 0 { kill(view.process.shellPid, SIGHUP) }
    }

    // MARK: Reports from the shell

    private func receive(code: Int, payload: [UInt8]) {
        guard let text = String(bytes: payload, encoding: .utf8) else { return }
        switch code {
        case 7:
            if let url = URL(string: text), url.isFileURL {
                let folder = URL(filePath: url.path(percentEncoded: false), directoryHint: .notDirectory)
                if folder != directory { directory = folder }
            }
            becomeReady()
        case 133:
            let fields = text.split(separator: ";", omittingEmptySubsequences: false)
            if fields.first == "C" {
                let prefix = "cmdline_url="
                let field = fields.first { $0.hasPrefix(prefix) }
                commandDidStart(field?.dropFirst(prefix.count).removingPercentEncodingText ?? "")
            } else if fields.first == "D" {
                runningCommand = nil
                shownCommand = nil
                lastExitCode = fields.count > 1 ? Int(fields[1]) : nil
            }
        case ZshIntegration.editCode:
            let parts = text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == editToken,
                  let path = parts[1].removingPercentEncodingText, path.hasPrefix("/")
            else { return }
            // The same file must have the same URL however it was reached.
            let url = URL(filePath: path, directoryHint: .notDirectory)
            onEdit?(url.deletingLastPathComponent().resolvedFolder
                .appending(path: url.lastPathComponent, directoryHint: .notDirectory))
        default:
            break
        }
    }

    private func commandDidStart(_ command: String) {
        let command = command.trimmingCharacters(in: .whitespacesAndNewlines)
        runningCommand = command
        // Quick commands would only make the title flicker.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self, runningCommand == command else { return }
            shownCommand = String(command.prefix { !$0.isNewline }.prefix(40))
        }
    }

    // MARK: LocalProcessTerminalViewDelegate

    func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func processTerminated(source: TerminalView, exitCode: Int32?) { onExit?() }
}

private extension Substring {
    var removingPercentEncodingText: String? { String(self).removingPercentEncoding }
}

/// Lets code on another queue refer to the session without keeping it alive.
/// It's only read on the main actor.
private final class WeakSession: @unchecked Sendable {
    weak let value: TerminalSession?
    init(_ value: TerminalSession) { self.value = value }
}
