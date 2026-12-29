import Foundation
import Testing
@testable import Workspace

struct CheckedProblemTests {
    @Test func readsEachChecker() {
        let typescript = CheckedProblem.parse(
            "src/app/(shop)/page.tsx(5,9): error TS2322: Type 'string' is not assignable.\n  More detail.\n",
            from: .typescript, in: "web")
        #expect(typescript == [CheckedProblem(
            path: "web/src/app/(shop)/page.tsx", line: 5, column: 9, severity: .error,
            message: "Type 'string' is not assignable.", code: "TS2322")])

        let ty = CheckedProblem.parse(
            "scripts/a.py:3:7: error[unresolved-reference] Name `nme` used when not defined\nFound 1 diagnostic\n", from: .ty)
        #expect(ty.map(\.code) == ["unresolved-reference"] && ty[0].line == 3 && ty[0].severity == .error)

        let ruff = CheckedProblem.parse(
            "a.py:1:8: F401 [*] `os` imported but unused\na.py:3:7: F821 Undefined name `nme`\n[*] 1 fixable.\n", from: .ruff)
        #expect(ruff.map(\.severity) == [.warning, .error])
        #expect(ruff[0].message == "`os` imported but unused")
    }

    @Test func readsShellCheckAndESLint() {
        let shell = CheckedProblem.parse("a.sh:3:6: note: Double quote to prevent globbing. [SC2086]\n", from: .shellcheck)
        #expect(shell == [CheckedProblem(path: "a.sh", line: 3, column: 6, severity: .warning,
                                         message: "Double quote to prevent globbing.", code: "SC2086")])
        let json = #"(node) warning\n[{"filePath":"/p/src/a.js","messages":[{"line":2,"column":1,"severity":2,"message":"x is unused","ruleId":"no-unused-vars"}]}]"#
        let found = CheckedProblem.parse(json, from: .eslint).map { $0.relative(to: "/p") }
        #expect(found.map(\.path) == ["src/a.js"] && found[0].severity == .error && found[0].code == "no-unused-vars")
    }

    @Test func writesAReportAnAssistantCanActOn() {
        let text = ProblemReport.text(for: [.init(path: "a.py", line: 3, column: 1, isError: true, message: "Bad", code: "F821", source: "  print(x)")])
        #expect(text == "Fix this problem:\n\na.py:3:1 error F821: Bad\n    print(x)\n")
        let run = ProblemReport.text(command: "python3 a.py", exitStatus: 1, output: "```\nboom\n")
        #expect(run.hasPrefix("I ran `python3 a.py` and it exited with status 1:\n\n````\n"))
    }
}

struct LintMessageTests {
    @Test func readsFixesAndSuggestions() {
        let found = LintMessage.parse(#"[{"messages":[{"line":2,"column":3,"severity":2,"message":"Use const.","ruleId":"prefer-const","fix":{"range":[1,4],"text":"const"}},{"line":1,"column":1,"severity":1,"message":"x","suggestions":[{"desc":"Remove it","fix":{"range":[0,1],"text":""}}]}]}]"#)
        #expect(found?.map(\.fixes.count) == [1, 1])
        #expect(found?[0].fixes[0].range == NSRange(location: 1, length: 3))
        #expect(found?[1].fixes[0].title == "Remove it")
    }
}
