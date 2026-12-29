import Testing
@testable import Workspace

struct SavedSessionTests {
    private typealias Part = SavedSession.Part

    @Test func dropsMissingFilesAndEmptyPanes() {
        let layout = Part.split(isHorizontal: true, parts: [
            .pane(files: [.init(path: "gone"), .init(path: "a")], selected: 1, isActive: false),
            .pane(files: [.init(path: "gone")], selected: 0, isActive: true),
            .pane(files: [.init(path: "b")], selected: 0, isActive: false),
        ], fractions: [0.25, 0.5, 0.25])
        #expect(layout.keeping { $0 != "gone" } == .split(isHorizontal: true, parts: [
            .pane(files: [.init(path: "a")], selected: 0, isActive: false),
            .pane(files: [.init(path: "b")], selected: 0, isActive: false),
        ], fractions: [0.5, 0.5]))
        #expect(layout.keeping { _ in false } == nil)
    }
}
