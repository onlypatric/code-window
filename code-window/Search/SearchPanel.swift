import SwiftUI
import Workspace

/// Search in all files, in the sidebar.
struct SearchPanel: View {
    let window: WindowModel
    @Bindable var model: SearchModel
    @FocusState private var isFocused: Bool
    @State private var replacement = ""
    @State private var isReplacing = false
    @State private var isConfirming = false

    var body: some View {
        if let references = model.references {
            VStack(spacing: 0) {
                HStack {
                    Text(verbatim: references.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Button("Close", systemImage: "xmark") { model.show(nil) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
                SearchResults(window: window, model: model, results: references.results)
            }
        } else {
            searchPanel
        }
    }

    private var searchPanel: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Search", text: $model.query.text)
                    .textFieldStyle(.roundedBorder)
                    .focused($isFocused)
                HStack(spacing: 4) {
                    OptionButton("Match Case", symbol: "textformat", isOn: $model.query.matchesCase)
                    OptionButton("Whole Words", symbol: "text.word.spacing", isOn: $model.query.wholeWords)
                    OptionButton("Regular Expression", symbol: "asterisk", isOn: $model.query.isRegex)
                    OptionButton("Replace", symbol: "arrow.2.squarepath", isOn: $isReplacing)
                    Spacer()
                    Text(verbatim: summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if isReplacing {
                    HStack(spacing: 4) {
                        TextField("Replace with", text: $replacement)
                            .textFieldStyle(.roundedBorder)
                        Button("All") { isConfirming = true }
                            .help("Replace every result")
                            // A list that was cut short doesn't show what would change.
                            .disabled(model.searched != model.query || model.results.count == 0 || model.results.isCut)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            SearchResults(
                window: window, model: model, results: model.results,
                replace: isReplacing && model.searched == model.query ? { window.replace(model.query, with: replacement, in: [$0]) } : nil,
                preview: isReplacing ? { TextSearch.replacing($0, model.query, with: replacement) } : nil)
        }
        .confirmationDialog(
            "Replace \(model.results.count) results in \(model.results.files.count) files?", isPresented: $isConfirming
        ) {
            Button("Replace All", role: .destructive) {
                window.replace(model.query, with: replacement, in: model.results.files.map(\.path))
            }
        } message: {
            Text("Files that aren’t open are written straight away. Git can bring them back if they were committed.")
        }
        .onAppear { isFocused = true }
        .onChange(of: model.focusRequests) { isFocused = true }
        .task(id: model.trigger) { await model.run(in: window) }
    }

    private var summary: String {
        guard model.searched != nil else { return "" }
        if !model.query.isValid { return String(localized: "Invalid expression") }
        let count = model.results.count
        if count == 0 { return String(localized: "No results") }
        return (model.results.isCut ? "\(count)+" : "\(count)") + " " + (count == 1 ? String(localized: "result") : String(localized: "results"))
    }
}

private struct OptionButton: View {
    let title: LocalizedStringKey
    let symbol: String
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, symbol: String, isOn: Binding<Bool>) {
        self.title = title
        self.symbol = symbol
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .help(title)
    }
}

private struct SearchResults: View {
    let window: WindowModel
    @Bindable var model: SearchModel
    let results: TextSearch.Results
    /// Set while replacing, to do one file.
    var replace: ((String) -> Void)?
    /// What a match would become.
    var preview: ((String) -> String)?

    var body: some View {
        List {
            ForEach(results.files) { file in
                DisclosureGroup(isExpanded: isExpanded(file)) {
                    ForEach(file.matches) { match in
                        MatchRow(match: match, preview: preview) { open(file, match) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        FileHeader(path: file.path, count: file.matches.count)
                        if let replace {
                            Button("Replace in This File", systemImage: "arrow.2.squarepath") { replace(file.path) }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .help("Replace in this file")
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .environment(\.sidebarRowSize, .small)
    }

    private func isExpanded(_ file: TextSearch.FileResult) -> Binding<Bool> {
        Binding { !model.collapsed.contains(file.path) } set: { isOn in
            if isOn { model.collapsed.remove(file.path) } else { model.collapsed.insert(file.path) }
        }
    }

    private func open(_ file: TextSearch.FileResult, _ match: TextSearch.Match) {
        guard let folder = window.folder else { return }
        // Places outside the folder have full paths.
        let url = file.path.hasPrefix("/") ? URL(filePath: file.path, directoryHint: .notDirectory)
            : folder.appending(path: file.path, directoryHint: .notDirectory)
        window.open(url, asPreview: true, showing: .range(match.range))
    }
}

private struct FileHeader: View {
    let path: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            FileIcon(name: path)
            Text(verbatim: (path as NSString).lastPathComponent)
                .layoutPriority(1)
            Text(verbatim: (path as NSString).deletingLastPathComponent)
                .font(.caption)
                .foregroundStyle(.secondary)
                .truncationMode(.head)
            Spacer(minLength: 4)
            Text(verbatim: "\(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .help(Text(verbatim: path))
    }
}

private struct MatchRow: View {
    let match: TextSearch.Match
    var preview: ((String) -> String)?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(highlighted)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Line \(match.line)")
    }

    private var highlighted: AttributedString {
        // Shown from a little before the match, as the sidebar is narrow.
        let before = match.preview[..<match.previewRange.lowerBound]
        let isLong = before.count > 16
        var text = AttributedString((isLong ? "…" : "") + String(before.suffix(isLong ? 12 : 16)))
        text.foregroundColor = .secondary
        var found = AttributedString(String(match.preview[match.previewRange]))
        found.backgroundColor = Color.yellow.opacity(0.35)
        found.font = .system(size: 11, weight: .semibold, design: .monospaced)
        var after = AttributedString(String(match.preview[match.previewRange.upperBound...]))
        after.foregroundColor = .secondary
        // What it would become goes right after what's there now.
        if let preview {
            let new = preview(String(match.preview[match.previewRange]))
            if !new.isEmpty {
                found.strikethroughStyle = .single
                var added = AttributedString(new)
                added.backgroundColor = Color.green.opacity(0.3)
                return text + found + added + after
            }
            found.strikethroughStyle = .single
        }
        return text + found + after
    }
}
