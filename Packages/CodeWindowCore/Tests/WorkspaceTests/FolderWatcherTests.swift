import Foundation
import Testing
import Workspace

@Suite(.timeLimit(.minutes(1)))
struct FolderWatcherTests {
    @Test func reportsChangedFoldersAndSkipsIgnoredOnes() async throws {
        let folder = try TemporaryFolder()
        try folder.addFolder("src")
        try folder.addFolder("node_modules")
        // Let events from the setup pass first.
        try await Task.sleep(for: .milliseconds(500))

        var iterator = FolderWatcher.changes(in: folder.url, latency: 0.05).makeAsyncIterator()
        try folder.addFile("node_modules/ignored.js")
        try folder.addFile("src/new.js")

        let source = folder.url.appending(path: "src", directoryHint: .notDirectory)
        while let changes = await iterator.next() {
            #expect(!changes.folders.contains { $0.contains("node_modules") })
            if changes.affects(source) {
                #expect(changes.files[source.plainPath + "/new.js"] == .created)
                return
            }
        }
        Issue.record("The change in src was never reported")
    }
}
