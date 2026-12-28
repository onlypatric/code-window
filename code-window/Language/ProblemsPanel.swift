import LanguageClient
import SwiftUI

/// The problems of all open files, in the sidebar.
struct ProblemsPanel: View {
    let window: WindowModel

    var body: some View {
        let files = window.documents.filter { document in document.problems.contains { $0.severity != .hint } }
        if files.isEmpty {
            ContentUnavailableView("No Problems", systemImage: "checkmark.circle")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(files) { document in
                    Section(document.name) {
                        ForEach(document.problems.filter { $0.severity != .hint }) { problem in
                            Button { window.open(document.url, showing: .range(problem.range)) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    ProblemIcon(severity: problem.severity)
                                    // Advice follows after an empty line. Hovering over the code shows it.
                                    Text(verbatim: problem.message.components(separatedBy: "\n\n")[0])
                                        .lineLimit(3)
                                    Spacer(minLength: 4)
                                    Text(verbatim: "\((document.editor?.position(problem.range.location).line ?? 0) + 1)")
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                .font(.callout)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }
}
