import Foundation
import Synchronization
import Testing
@testable import Workspace

struct RunningScriptTests {
    private func run(_ script: Script, afterStart: (RunningScript) -> Void = { _ in }) async throws -> (String, Int32) {
        let output = Mutex(OutputText())
        let status = try await withCheckedThrowingContinuation { continuation in
            do {
                let running = try RunningScript(script, environment: ["PATH": "/usr/bin:/bin"]) { data in
                    output.withLock { $0.append(data) }
                } onExit: { continuation.resume(returning: $0) }
                afterStart(running)
            } catch {
                continuation.resume(throwing: error)
            }
        }
        return (output.withLock { $0.text }, status)
    }

    private func bash(_ code: String) -> Script {
        let folder = URL(filePath: "/private/tmp")
        return .code(code, .bash, in: folder, project: folder)
    }

    @Test func collectsOutputAndErrorsInOrder() async throws {
        let (text, status) = try await run(bash("echo one; echo two >&2; pwd; exit 3"))
        #expect(text == "one\ntwo\n/private/tmp\n")
        #expect(status == 3)
    }

    @Test func takesInput() async throws {
        let (text, _) = try await run(bash("read name; echo hello $name")) { $0.send("Ada\n") }
        #expect(text == "hello Ada\n")
    }

    @Test(.timeLimit(.minutes(1))) func stopEndsWhatItStarted() async throws {
        let (text, status) = try await run(bash("sleep 30 & echo $!; wait")) { running in
            Thread.sleep(forTimeInterval: 0.3)
            running.stop()
        }
        #expect(status == 128 + SIGTERM, "status \(status), output \(text)")
        let child = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        try await Task.sleep(for: .milliseconds(300))
        #expect(kill(child, 0) == -1)
    }

    @Test(.timeLimit(.minutes(1))) func doesNotWaitForBackgroundPrograms() async throws {
        let (text, status) = try await run(bash("sleep 30 & echo done"))
        #expect(text == "done\n" && status == 0)
    }

    @Test func runsPython() async throws {
        let folder = URL(filePath: "/private/tmp")
        let (text, status) = try await run(.code("print('ciao', 2 * 21)", .python, in: folder, project: folder))
        #expect(text == "ciao 42\n" && status == 0)
    }

    @Test func cleansOutput() {
        var text = OutputText()
        text.append(Data("\u{1B}[31mred\u{1B}[0m\r\n10%\r20%".utf8))
        #expect(text.text == "red\n20%")
        let bytes = Array("é\u{1B}[1mx".utf8)
        for byte in bytes { text.append(Data([byte])) }
        #expect(text.text == "red\n20%éx")
    }

    @Test func dropsTheStartOfVeryLongOutput() {
        var text = OutputText(limit: 100)
        text.append(Data(String(repeating: "line\n", count: 50).utf8))
        #expect(text.isTruncated && text.text.count <= 100 && text.text.hasPrefix("line\n"))
    }
}
