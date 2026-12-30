import GitClient
import SwiftUI
import Workspace

/// The files changed since the last commit, newest first, to look through
/// after someone else, such as an AI, has been working.
struct ReviewPanel: View {
    let window: WindowModel

    var body: some View {
        VStack(spacing: 0) {
            if let git = window.git, git.phase == .ready {
                header(git)
            }
            content
        }
            .task(id: "\(window.git?.revision ?? 0) \(window.git?.reviewBase ?? "")") { await window.updateReview() }
            // For the errors beside each file.
            .task(id: window.isTrusted) { if !window.checker.hasChecked { window.checkProject() } }
    }

    private func header(_ git: GitModel) -> some View {
        HStack {
            if let mark = window.reviewMark {
                Picker("Compare with", selection: Binding { window.reviewsSinceMark } set: { window.reviewsSinceMark = $0 }) {
                    Text("Last Commit").tag(false)
                    Text("Since \(String(mark.prefix(7)))").tag(true)
                }
                .labelsHidden()
                .fixedSize()
            }
            Spacer(minLength: 4)
            Button("Mark Reviewed") { window.markReviewed() }
                .help("From now on, list what changes after the current commit")
                .disabled(git.state.head == nil)
        }
        .controlSize(.small)
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var content: some View {
        if let git = window.git, git.phase == .ready {
            let files = window.filesToReview
            if files.isEmpty {
                ContentUnavailableView("Nothing to Review", systemImage: "checkmark.circle")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let counts = window.errorCounts
                VStack(spacing: 0) {
                    Text("\(files.count(where: { !window.isReviewed($0) })) of \(files.count) left to look at")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                    List(files) { file in
                        row(file, errors: counts[window.url(of: file)?.plainPath ?? ""] ?? 0)
                    }
                    .listStyle(.sidebar)
                }
            }
        } else {
            ContentUnavailableView("No Git Repository", systemImage: "arrow.triangle.branch")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func row(_ file: FileChange, errors: Int) -> some View {
        let isReviewed = window.isReviewed(file)
        return HStack(spacing: 6) {
            Button { window.setReviewed(file, !isReviewed) } label: {
                Image(systemName: isReviewed ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isReviewed ? .green : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isReviewed ? "Looked at" : "Not looked at")
            Button { window.review(file) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(verbatim: file.name)
                            .strikethrough(file.kind == .deleted)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if errors > 0 {
                            Label("\(errors)", systemImage: "xmark.octagon.fill")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(.red)
                        }
                        if file.added > 0 { Text(verbatim: "+\(file.added)").foregroundStyle(.green) }
                        if file.removed > 0 { Text(verbatim: "−\(file.removed)").foregroundStyle(.red) }
                    }
                    Text(verbatim: file.folder)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .font(.callout.monospacedDigit())
                .opacity(isReviewed ? 0.55 : 1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}
