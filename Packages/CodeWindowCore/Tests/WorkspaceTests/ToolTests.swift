import Foundation
import Testing
@testable import Workspace

struct ToolTests {
    private func folder(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: "tools-\(UUID().uuidString)", directoryHint: .isDirectory)
        for (path, text) in files {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return folder
    }

    @Test func readsErrorsFromOutput() throws {
        let root = try folder(["app/page.tsx": "", "run.py": "", "lib/a.ts": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        let output = """
            ./app/page.tsx:3:5
            Type error: Cannot find name 'x'.
            Traceback (most recent call last):
              File "\(root.plainPath)/run.py", line 7, in <module>
            ValueError: nope
            TypeError: bad
                at load (\(root.plainPath)/lib/a.ts:2:9)
                at next (/elsewhere/b.js:1:1)
            """
        let found = RunProblems.parse(output, root: root, directory: root)
        #expect(found.map(\.path) == ["app/page.tsx", "run.py", "lib/a.ts"])
        #expect(found.map(\.line) == [3, 7, 2])
        #expect(found.map(\.message) == ["Type error: Cannot find name 'x'.", "ValueError: nope", "TypeError: bad"])
        #expect(RunProblems.parse(output + "\n ✓ Compiled in 2s", root: root, directory: root).isEmpty)
    }

    @Test func followsImportsBetweenPackagesAndFindsUnusedExports() throws {
        let root = try folder(["packages/ui/package.json": #"{"name":"@x/ui","main":"src/index.ts"}"#,
                               "packages/ui/src/index.ts": "", "app/main.ts": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        let graph = ImportGraph(root: root, paths: ["packages/ui/package.json", "packages/ui/src/index.ts", "app/main.ts"]) {
            $0 == "app/main.ts" ? [.init(specifier: "@x/ui", line: 0)] : []
        }
        #expect(graph.importers["packages/ui/src/index.ts"] == ["app/main.ts"])
        let unused = graph.unusedExports([
            "packages/ui/src/index.ts": ([("Button", 1), ("Old", 2)], [:]),
            "app/main.ts": ([], ["@x/ui": ["Button"]]),
        ])
        #expect(unused.map(\.name) == ["Old"])
    }
}
