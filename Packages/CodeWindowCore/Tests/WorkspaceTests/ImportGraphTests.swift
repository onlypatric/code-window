import Foundation
import Testing
@testable import Workspace

struct ImportGraphTests {
    /// A small Next.js app, where each file is the list of what it imports.
    private func graph(_ files: [String: String]) throws -> ImportGraph {
        let folder = try TemporaryFolder()
        for (path, text) in files { try folder.addFile(path, text) }
        let root = folder.url
        return ImportGraph(root: root, paths: Array(files.keys)) { path in
            let text = (try? String(contentsOf: root.appending(path: path), encoding: .utf8)) ?? ""
            return text.split(separator: "\n").map { line in
                line.hasPrefix("type ")
                    ? .init(specifier: String(line.dropFirst(5)), isTypeOnly: true)
                    : .init(specifier: String(line))
            }
        }
    }

    @Test func followsRelativeAliasedAndIndexImports() throws {
        let graph = try graph([
            "package.json": "{}",
            "tsconfig.json": """
                {
                  // Comments and trailing commas are fine here.
                  "extends": "./tsconfig.base.json",
                  "compilerOptions": { "strict": true, },
                }
                """,
            "tsconfig.base.json": #"{ "compilerOptions": { "paths": { "@/*": ["./src/*"] } } }"#,
            "src/app/(shop)/cart/page.tsx": "@/components\nreact\n../../../lib/money.js\n./gone\n@/nothing",
            "src/components/index.tsx": "./Button",
            "src/components/Button.tsx": "./Button.module.css\n@/lib/money",
            "src/components/Button.module.css": "",
            "src/lib/money.ts": "",
            "src/lib/forgotten.ts": "",
            "next.config.mjs": "",
            "node_modules/react/index.js": "",
        ])
        let page = "src/app/(shop)/cart/page.tsx"
        #expect(graph.imports[page]?.map(\.path) == ["src/components/index.tsx", "src/lib/money.ts"])
        #expect(graph.missing.map(\.specifier) == ["./gone", "@/nothing"])
        #expect(graph.importers["src/lib/money.ts"]?.sorted() == [page, "src/components/Button.tsx"].sorted())
        #expect(graph.routes == [.init(address: "/cart", path: page)])
        #expect(graph.routes(using: "src/components/Button.module.css").map(\.address) == ["/cart"])
        #expect(graph.unused == ["src/lib/forgotten.ts"])
    }

    @Test func findsCirclesButNotThroughTypes() throws {
        let graph = try graph([
            "a.ts": "./b", "b.ts": "./c", "c.ts": "./a",
            "d.ts": "./e", "e.ts": "type ./d",
        ])
        #expect(graph.cycles == [["a.ts", "b.ts", "c.ts"]])
    }
}
