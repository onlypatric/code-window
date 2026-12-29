import Testing
@testable import Workspace

struct FileReferenceTests {
    private func found(_ text: String) -> [String] {
        FileReference.find(in: text).map { "\($0.path) \($0.line) \($0.column)" }
    }

    @Test func findsPlacesInOutput() {
        #expect(found(#"  File "/tmp/a b.py", line 4, in <module>"#) == ["/tmp/a b.py 4 1"])
        #expect(found("src/app/(shop)/[id]/page.tsx(5,9): error TS2322") == ["src/app/(shop)/[id]/page.tsx 5 9"])
        #expect(found("at run (./src/a.ts:12:3)") == ["./src/a.ts 12 3"])
        #expect(found("see @src/lib/money.ts:3-9 and a.py:2: error") == ["@src/lib/money.ts 3 1", "a.py 2 1"])
        #expect(found("12:30:05 localhost:3000 done") == [])
    }

    @Test func splitsTheLineFromASearch() {
        #expect(FileReference.splitLine(from: "page.tsx:12") == ("page.tsx", 12))
        #expect(FileReference.splitLine(from: "src/a.ts:3-9") == ("src/a.ts", 3))
        #expect(FileReference.splitLine(from: "a.ts#L4-L8") == ("a.ts", 4))
        #expect(FileReference.splitLine(from: "a.ts:") == ("a.ts", nil))
        #expect(FileReference.splitLine(from: "money") == ("money", nil))
    }
}
