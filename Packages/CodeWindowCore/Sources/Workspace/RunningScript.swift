import Foundation
import Synchronization

/// A script that has been started. It runs in a process group of its own, so
/// stopping it also stops whatever it started.
public final class RunningScript: Sendable {
    public struct StartFailure: LocalizedError {
        public let code: Int32
        public var errorDescription: String? { String(cString: strerror(code)) }
    }

    private struct State {
        var input: Int32
        var hasEnded = false
    }

    public let processID: pid_t
    private let state: Mutex<State>

    /// - Parameters:
    ///   - onOutput: What the script prints, errors included, as it arrives.
    ///   - onExit: The exit status, or 128 plus the signal that ended it.
    public init(
        _ script: Script, environment: [String: String],
        onOutput: @escaping @Sendable (Data) -> Void, onExit: @escaping @Sendable (Int32) -> Void
    ) throws {
        var input: [Int32] = [0, 0], output: [Int32] = [0, 0]
        guard pipe(&input) == 0 else { throw StartFailure(code: errno) }
        guard pipe(&output) == 0 else {
            let code = errno
            Darwin.close(input[0]); Darwin.close(input[1])
            throw StartFailure(code: code)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        posix_spawn_file_actions_adddup2(&actions, output[1], 1)
        posix_spawn_file_actions_adddup2(&actions, output[1], 2)
        posix_spawn_file_actions_addchdir(&actions, script.directory.plainPath)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // Nothing else the app has open is passed on.
        // Signals behave as usual, whatever the app does with them.
        var defaults = sigset_t(), mask = sigset_t()
        sigfillset(&defaults)
        sigemptyset(&mask)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(
            POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        posix_spawnattr_setpgroup(&attributes, 0)

        let arguments = ([script.executable] + script.arguments).map { strdup($0) }
        let variables = environment.map { strdup("\($0.key)=\($0.value)") }
        defer { (arguments + variables).forEach { free($0) } }

        var spawned: pid_t = 0
        let result = posix_spawn(&spawned, script.executable, &actions, &attributes, arguments + [nil], variables + [nil])
        Darwin.close(input[0])
        Darwin.close(output[1])
        guard result == 0 else {
            Darwin.close(input[1]); Darwin.close(output[0])
            throw StartFailure(code: result)
        }
        // Writing to a script that no longer listens must not end the app.
        _ = fcntl(input[1], F_SETNOSIGPIPE, 1)
        let process = spawned
        processID = process
        state = Mutex(State(input: input[1]))

        let read = output[0]
        let drained = DispatchSemaphore(value: 0)
        let isAbandoned = Atomic(false)
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 65536)
            var waiting = pollfd(fd: read, events: Int16(POLLIN), revents: 0)
            while !isAbandoned.load(ordering: .relaxed) {
                if poll(&waiting, 1, 100) == 0 { continue }
                let count = Darwin.read(read, &buffer, buffer.count)
                if count <= 0 { break }
                onOutput(Data(buffer[0..<count]))
            }
            Darwin.close(read)
            drained.signal()
        }
        Thread.detachNewThread { [self] in
            var status: Int32 = 0
            while waitpid(process, &status, 0) == -1 && errno == EINTR {}
            state.withLock { state in
                state.hasEnded = true
                Darwin.close(state.input)
            }
            // Whatever it left running in the background ends with it.
            killpg(process, SIGHUP)
            if drained.wait(timeout: .now() + 0.5) == .timedOut {
                isAbandoned.store(true, ordering: .relaxed)
                drained.wait()
            }
            let signal = status & 0x7f
            onExit(signal == 0 ? status >> 8 & 0xff : 128 + signal)
        }
    }

    /// Types a line into the script's input.
    public func send(_ text: String) {
        state.withLock { state in
            guard !state.hasEnded else { return }
            var bytes = Array(text.utf8)
            // A pipe that's full isn't waited for.
            _ = fcntl(state.input, F_SETFL, O_NONBLOCK)
            _ = write(state.input, &bytes, bytes.count)
        }
    }

    /// Asks the script to end, and makes it if it hasn't after a moment.
    public func stop() {
        guard !state.withLock({ $0.hasEnded }) else { return }
        killpg(processID, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
            if !state.withLock({ $0.hasEnded }) { killpg(processID, SIGKILL) }
        }
    }
}
