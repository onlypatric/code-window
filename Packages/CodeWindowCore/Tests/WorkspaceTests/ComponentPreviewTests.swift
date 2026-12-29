import Foundation
import Testing
@testable import Workspace

struct ComponentPreviewTests {
    @Test func writesPropsAsJSONAndSkipsBrokenOnes() {
        let object = ComponentPreview.object(["label": ComponentPreview.json("a \"b\""), "count": "3", "user": "{oops"])
        #expect(object == #"{"count":3,"label":"a \"b\""}"#)
        #expect(ComponentPreview.script != nil)
    }

    @Test func readsScriptsAndPicksThePackageManager() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let app = folder.appending(path: "apps/web", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try Data(#"{"scripts":{"zeta":"z","build":"b","dev":"next dev"}}"#.utf8).write(to: app.appending(path: "package.json"))
        try Data().write(to: folder.appending(path: "pnpm-lock.yaml"))
        let found = try #require(PackageScripts.read(app, project: folder))
        #expect(found.scripts.map(\.name) == ["dev", "build", "zeta"])
        #expect(found.command(for: found.scripts[0]) == "pnpm run dev" || found.command(for: found.scripts[0]) == "pnpm run 'dev'")
        #expect(PackageScripts.read(folder, project: folder) == nil)
    }
}
