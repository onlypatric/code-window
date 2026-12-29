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
}
