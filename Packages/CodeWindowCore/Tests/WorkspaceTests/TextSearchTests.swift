import Foundation
import Testing
import Workspace

struct TextSearchTests {
    private let folder = try! TemporaryFolder()

    private func search(_ query: TextSearch.Query, _ texts: [String: String], limit: Int = 100) async throws -> TextSearch.Results {
        for (path, text) in texts { try folder.addFile(path, text) }
        return await TextSearch.run(query, in: folder.url, paths: texts.keys.sorted(), limit: limit)
    }

    @Test func findsLinesAndPlaces() async throws {
        let results = try await search(.init(text: "price"), ["b/menu.js": "// 👋\r\n\r\n    let Price = 3, price2\r\n", "a.txt": "nothing"])
        #expect(results.files.map(\.path) == ["b/menu.js"])
        let matches = results.files[0].matches
        #expect(matches.map(\.line) == [3, 3])
        #expect(matches[0].preview == "let Price = 3, price2")
        #expect(matches.map { String($0.preview[$0.previewRange]) } == ["Price", "price"])
        let text = "// 👋\r\n\r\n    let Price = 3, price2\r\n" as NSString
        #expect(matches.map { text.substring(with: $0.range) } == ["Price", "price"])
    }

    @Test(arguments: [
        (TextSearch.Query(text: "Cat", matchesCase: true), 1), (.init(text: "cat", wholeWords: true), 2),
        (.init(text: "cat"), 3), (.init(text: "c.t", isRegex: true), 4), (.init(text: "^cat", isRegex: true), 1),
        (.init(text: "c.t"), 0), (.init(text: "$x", wholeWords: true), 1), (.init(text: "(", isRegex: true), 0),
    ])
    func options(query: TextSearch.Query, count: Int) async throws {
        #expect(try await search(query, ["a": "a Cat\ncat\nconcat cut $x"]).count == count)
    }

    @Test func skipsWhatIsNotText() async throws {
        try Data([0x61, 0, 0x61]).write(to: folder.url.appending(path: "binary"))
        try folder.addFolder("folder")
        let results = await TextSearch.run(.init(text: "a"), in: folder.url, paths: ["binary", "folder", "missing"])
        #expect(results.files.isEmpty)
    }

    @Test func unsavedTextReplacesTheFile() async throws {
        try folder.addFile("a", "old")
        let results = await TextSearch.run(.init(text: "new"), in: folder.url, paths: ["a"], openTexts: ["a": "new"])
        #expect(results.count == 1)
    }

    @Test func stopsAtTheLimit() async throws {
        let results = try await search(.init(text: "x"), ["a": "x x x", "b": "x x x", "c": "x"], limit: 4)
        #expect(results.count == 4 && results.isCut)
    }

    @Test func longLinesAreShortened() async throws {
        let results = try await search(.init(text: "needle"), ["a": String(repeating: "a", count: 5000) + "needle" + String(repeating: "b", count: 5000)])
        let match = results.files[0].matches[0]
        #expect(match.preview.count < 250 && match.preview.hasPrefix("…") && match.preview[match.previewRange] == "needle")
    }

    @Test func placesBecomeResults() async throws {
        try folder.addFile("a.js", "one\n  two()\n")
        let results = await TextSearch.results(
            for: ["a.js": [.init(line: 1, column: 2, endLine: 1, endColumn: 5), .init(line: 9, column: 0, endLine: 9, endColumn: 1)]], in: folder.url)
        #expect(results.count == 1)
        let match = results.files[0].matches[0]
        #expect(match.line == 2 && match.preview == "two()" && match.preview[match.previewRange] == "two")
    }
}
