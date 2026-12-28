import SwiftUI

/// Where file tabs and the editor go. Empty until files can be opened.
struct EditorArea: View {
    var body: some View {
        ContentUnavailableView("No Editor", systemImage: "doc.text")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
    }
}

/// The bottom panel for shell tabs. Empty until terminals exist.
struct TerminalPanel: View {
    var body: some View {
        ContentUnavailableView("No Terminal", systemImage: "terminal")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
    }
}
