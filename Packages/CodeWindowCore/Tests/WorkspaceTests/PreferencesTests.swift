import Foundation
import Testing
@testable import Workspace

struct PreferencesTests {
    @Test func editorConfigAppliesBySectionAndNearness() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root.appending(path: "src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "root = true\n[*]\nindent_style = space\nindent_size = 4\nend_of_line = lf\n[*.{ts,tsx}]\nindent_size = 2\n"
            .write(to: root.appending(path: ".editorconfig"), atomically: true, encoding: .utf8)
        try "[*.ts]\nindent_style = tab\n".write(to: root.appending(path: "src/.editorconfig"), atomically: true, encoding: .utf8)
        let found = EditorConfig.preferences(for: root.appending(path: "src/a.ts"), upTo: root)
        #expect(found.tabWidth == 2)
        #expect(found.insertSpaces == false)
        #expect(found.endOfLine == "lf")
        #expect(EditorConfig.preferences(for: root.appending(path: "a.py"), upTo: root).tabWidth == 4)
    }

    @Test(arguments: [("*.py", "a/b.py", true), ("src/*.py", "src/a.py", true), ("src/*.py", "src/x/a.py", false), ("src/**.py", "src/x/a.py", true), ("Makefile", "x/Makefile", true), ("[!a]*", "abc", false)])
    func matchesPatterns(pattern: String, path: String, expected: Bool) {
        #expect(EditorConfig.matches(pattern, path) == expected)
    }

    @Test func layersAndSnippets() throws {
        var user = Preferences(), project = Preferences()
        user.tabWidth = 4; user.wrap = true; project.tabWidth = 2
        #expect(user.merging(project).tabWidth == 2)
        #expect(user.merging(project).wrap == true)
        let snippets = try CodeSnippet.parse(Data(#"{"Log":{"prefix":"log","body":["console.log($1)","$0"],"scope":"javascript,typescript"}}"#.utf8))
        #expect(snippets.first?.body == "console.log($1)\n$0")
        #expect(snippets.first?.scopes == ["javascript", "typescript"])
    }
}
