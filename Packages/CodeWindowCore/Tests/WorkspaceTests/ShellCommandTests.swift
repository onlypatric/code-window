import Foundation
import Testing
import Workspace

struct ShellCommandTests {
    private func run(_ path: String, _ firstLine: String = "", isExecutable: Bool = false) -> String {
        ShellCommand.run(script: URL(filePath: path), from: URL(filePath: "/work/app"),
                         firstLine: firstLine, isExecutable: isExecutable)
    }

    @Test func executableScriptsRunByThemselves() {
        #expect(run("/work/app/bin/go.sh", "#!/bin/zsh", isExecutable: true) == "./bin/go.sh")
    }

    @Test func otherwiseTheFirstLineDecides() {
        #expect(run("/work/app/go", "#!/usr/bin/env bash") == "/usr/bin/env bash ./go")
    }

    @Test func withoutAFirstLineTheNameDecides() {
        #expect(run("/work/app/a.sh", "echo hi") == "sh ./a.sh")
        #expect(run("/work/app/a.zsh") == "zsh ./a.zsh")
        #expect(run("/other/a.sh") == "sh /other/a.sh")
    }

    /// Real shells must read back exactly the word that was quoted.
    @Test(arguments: ["a b", "it's", "$(touch x)", "`id`", "a;b", "é👋", "", "-x", "*", "a\nb", "~", "!x",
                      "\u{1B}[201~\u{3}1\\'"])
    func quotingSurvivesTheShell(word: String) throws {
        #expect(!ShellCommand.quote(word).utf8.contains { $0 < 32 })
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-fc", "printf %s " + ShellCommand.quote(word)]
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        #expect(String(decoding: data, as: UTF8.self) == word)
    }
}
