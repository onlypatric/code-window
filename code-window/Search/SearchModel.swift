import Foundation
import Observation
import Workspace

/// The folder search of one window. It keeps its results while another
/// sidebar section is shown.
@Observable
final class SearchModel {
    var query = TextSearch.Query(text: "")
    /// Goes up when the search field should take the keyboard.
    private(set) var focusRequests = 0
    /// Goes up when files changed, so the results may be old.
    private(set) var revision = 0
    private(set) var results = TextSearch.Results()
    /// The query the results belong to.
    private(set) var searched: TextSearch.Query?
    /// Files whose matches are folded away.
    var collapsed: Set<String> = []

    /// Places something else found, shown instead of search results.
    struct References: Equatable {
        var title: String
        var results: TextSearch.Results
    }
    private(set) var references: References?

    func show(_ references: References?) {
        self.references = references
        collapsed = []
    }

    /// Everything that should start a new search when it changes.
    struct Trigger: Equatable {
        let query: TextSearch.Query
        let revision: Int
    }

    var trigger: Trigger { Trigger(query: query, revision: revision) }

    func focus() { focusRequests += 1 }

    func filesDidChange() {
        if searched != nil { revision += 1 }
    }

    /// Searches after a short pause in typing. Cancelled by the next one.
    func run(in window: WindowModel) async {
        guard let folder = window.folder, !query.text.isEmpty else {
            results = TextSearch.Results()
            searched = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let query = query
        let paths = await window.filePaths()
        let new = await TextSearch.run(query, in: folder, paths: paths, openTexts: window.unsavedTexts)
        guard !Task.isCancelled else { return }
        if query != searched { collapsed = [] }
        if new != results {
            results = new
            window.redrawMarks()
        }
        searched = query
    }
}
