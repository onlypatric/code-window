import Foundation
import Testing
import Workspace

struct FileIndexTests {
    private func search(_ query: String, in paths: [String]) -> [String] {
        FileIndex(paths: paths).matches(for: query).map(\.path)
    }

    @Test func lettersMustAppearInOrder() {
        #expect(search("apptsx", in: ["src/App.tsx", "src/main.tsx"]) == ["src/App.tsx"])
        #expect(search("zzz", in: ["src/App.tsx"]).isEmpty)
        #expect(search("", in: ["src/App.tsx"]).isEmpty)
    }

    @Test func nameBeatsFolder() {
        #expect(search("app", in: ["app/other/file.ts", "src/App.tsx"]).first == "src/App.tsx")
    }

    @Test func wordStartsBeatScatteredLetters() {
        #expect(search("fi", in: ["src/profile.ts", "src/FileIndex.ts"]).first == "src/FileIndex.ts")
    }

    @Test func foldersCanBeTyped() {
        #expect(search("api/user", in: ["web/user.ts", "api/user.ts"]) == ["api/user.ts"])
    }

    @Test func readsTheDiskWithoutSkippedFolders() throws {
        let folder = try TemporaryFolder()
        for path in ["a.js", "src/b.js", "node_modules/c.js", ".git/config"] { try folder.addFile(path) }
        let index = FileIndex(root: folder.url)
        #expect(index.count == 2)
        #expect(index.matches(for: "b").map(\.path) == ["src/b.js"])
    }
}
