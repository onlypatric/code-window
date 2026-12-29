import LanguageClient
import SwiftUI

/// What's running and what it costs, with a way to switch each thing off.
struct RunningTab: View {
    let window: WindowModel
    let model: RunningModel

    var body: some View {
        List {
            Section {
                row("Code Window itself", "The window, editors and file tree", size: model.sizes.app) { EmptyView() }
            } header: {
                Text("Using \(format(model.sizes.total)) in this window")
            }
            Section {
                if let intelligence = window.intelligence, !intelligence.kinds.isEmpty {
                    ForEach(intelligence.kinds, id: \.self) { kind in
                        let isOff = intelligence.disabled.contains(kind)
                        row(kind.displayName, purpose(of: kind), size: isOff ? nil : model.sizes.servers[kind]) {
                            Toggle("On", isOn: Binding { !isOff } set: { intelligence.setEnabled($0, for: kind) })
                                .toggleStyle(.switch)
                                .labelsHidden()
                        }
                    }
                } else {
                    Text("None").foregroundStyle(.secondary)
                }
            } header: {
                Text("Language Servers")
            } footer: {
                Text("Turning one off stops its completion and live errors until you turn it on or close the window.")
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Project Check") {
                row("Check after changes", "Runs the compilers and linters on the whole project", size: nil) {
                    Toggle("On", isOn: Binding { !window.checker.isPaused } set: { window.checker.isPaused = !$0 })
                        .toggleStyle(.switch)
                        .labelsHidden()
                }
            }
            tabs("Previews", window.tabs.filter { if case .preview = $0 { true } else { false } })
            tabs("Terminals", window.tabs.filter { $0.terminal != nil })
            Section {
                let unchanged = window.documents.filter { !$0.isDirty }
                row(window.documents.count == 1 ? "1 open file" : "\(window.documents.count) open files", "Each takes little. Their language servers stop a few minutes after the last closes.", size: nil) {
                    Button("Close Unchanged") { window.closeUnchangedFiles() }
                        .disabled(unchanged.isEmpty)
                }
            } header: {
                Text("Files")
            }
        }
        .listStyle(.inset)
        .task {
            while !Task.isCancelled {
                await model.measure(window)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @ViewBuilder private func tabs(_ title: LocalizedStringKey, _ found: [Tab]) -> some View {
        if !found.isEmpty {
            Section {
                ForEach(found) { tab in
                    row(tab.name, detail(of: tab), size: model.sizes.tabs[tab.id]) {
                        Button("Close") { window.requestClose(tab) }
                    }
                }
            } header: {
                Text(title)
            }
        }
    }

    private func detail(of tab: Tab) -> String {
        if case .terminal(let session) = tab, let command = session.runningCommand { return command }
        return tab.detail
    }

    private func row(_ name: String, _ detail: String, size: UInt64?, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name)
                Text(verbatim: detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Text(verbatim: size.map(format) ?? "")
                .monospacedDigit()
                .foregroundStyle(.secondary)
            control()
        }
    }

    private func format(_ bytes: UInt64) -> String {
        Int64(bytes).formatted(.byteCount(style: .memory))
    }

    private func purpose(of kind: ServerKind) -> String {
        switch kind {
        case .typescript: "TypeScript and JavaScript"
        case .ty: "Python types and completion"
        case .ruff: "Python warnings and formatting"
        case .html: "HTML"
        case .css: "CSS"
        case .json: "JSON"
        }
    }
}
