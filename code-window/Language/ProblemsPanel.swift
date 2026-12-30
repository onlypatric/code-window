import LanguageClient
import SwiftUI
import Workspace

/// The problems of the open files, live, and of the rest of the project.
struct ProblemsPanel: View {
    let window: WindowModel

    var body: some View {
        let files = window.documents.filter { document in document.problems.contains { $0.severity != .hint } }
        let others = window.problemsElsewhere
        let running = window.runProblems
        VStack(spacing: 0) {
            header
            if files.isEmpty, others.isEmpty, running.isEmpty, window.checker.notes.isEmpty, !window.checker.needsShellCheck {
                ContentUnavailableView("No Problems", systemImage: "checkmark.circle")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !running.isEmpty {
                        Section("From the Run Panel") {
                            ForEach(running, id: \.self) { problem in
                                row(.error, "\((problem.path as NSString).lastPathComponent): \(problem.message)", line: problem.line) {
                                    window.open(problem)
                                }
                            }
                        }
                    }
                    ForEach(files) { document in
                        Section(document.name) {
                            ForEach(document.problems.filter { $0.severity != .hint }) { problem in
                                row(problem.severity, problem.message,
                                    line: (document.editor?.position(problem.range.location).line ?? 0) + 1) {
                                    window.open(document.url, showing: .range(problem.range))
                                }
                                .contextMenu {
                                    Button("Copy for Agents") { window.copyForAssistant([window.reportItem(problem, in: document)]) }
                                }
                            }
                        }
                    }
                    ForEach(Dictionary(grouping: others, by: \.path).sorted { $0.key < $1.key }, id: \.key) { path, problems in
                        Section {
                            // A broken setup can report thousands.
                            ForEach(problems.prefix(50), id: \.self) { problem in
                                row(problem.severity == .error ? .error : .warning, problem.message, line: problem.line) {
                                    window.open(problem)
                                }
                                .contextMenu {
                                    Button("Copy for Agents") { window.copyForAssistant([window.reportItem(problem)]) }
                                    Button("Copy This File’s Problems") { window.copyForAssistant(problems.map { window.reportItem($0) }) }
                                }
                            }
                        } header: {
                            Text(verbatim: path).lineLimit(1).truncationMode(.head)
                        }
                    }
                    if window.checker.needsShellCheck {
                        Section("Shell Scripts") {
                            if window.checker.isInstalling {
                                ProgressView("Installing…").controlSize(.small)
                            } else {
                                Button("Install ShellCheck") { window.checker.installShellCheck() }
                                    .buttonStyle(.link)
                            }
                        }
                    }
                    if !window.checker.notes.isEmpty {
                        Section("Not Checked") {
                            ForEach(window.checker.notes, id: \.self) { note in
                                Text(verbatim: note).font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        // Looking here is what asks for the whole project.
        .task(id: window.isTrusted) { if !window.checker.hasChecked { window.checkProject() } }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if window.checker.isChecking {
                ProgressView().controlSize(.mini)
                Text("Checking the project…")
            } else if window.checker.hasChecked {
                Text("Whole project checked")
            } else {
                Text("Open files only")
            }
            Spacer(minLength: 4)
            Button("Copy All for Agents", systemImage: "doc.on.clipboard") { window.copyAllProblems() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Copy All for Agents (⌃⌘C)")
            Button("Check Project", systemImage: "arrow.clockwise") { window.checkProject() }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Check Project")
                .disabled(window.folder == nil)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func row(_ severity: Problem.Severity, _ message: String, line: Int, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ProblemIcon(severity: severity)
                // Advice follows after an empty line. Hovering over the code shows it.
                Text(verbatim: message.components(separatedBy: "\n\n")[0])
                    .lineLimit(3)
                Spacer(minLength: 4)
                Text(verbatim: "\(line)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.callout)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
