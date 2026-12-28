import GitClient
import SwiftUI

/// The top of the Git tab: where things stand in plain words, and one button
/// for the thing worth doing next. A problem takes its place until it's gone.
struct SituationBar: View {
    @Bindable var model: GitModel

    var body: some View {
        let headline = model.problem?.headline ?? model.headline
        HStack(spacing: 14) {
            StatusSymbol(mood: headline.mood, icon: headline.icon, isBusy: model.activity != nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.activity ?? headline.title)
                    .font(.headline)
                if model.activity == nil {
                    Text(headline.explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .help(Text(headline.explanation))
                }
            }
            .lineLimit(1)
            .layoutPriority(1)
            if !headline.details.isEmpty, model.activity == nil { DetailsButton(text: headline.details) }
            Spacer(minLength: 12)

            HStack(spacing: 8) {
                UndoButtons(model: model)
                BranchMenu(model: model)
                if model.state.operation != nil {
                    Button("Stop", role: .destructive) { model.stopOperation() }
                        .help("Everything goes back to how it was before")
                }
                if model.problem != nil {
                    Button("Dismiss", systemImage: "xmark") { model.problem = nil }
                        .labelStyle(.iconOnly)
                }
                if let title = headline.actionTitle {
                    Button(action: headline.action) {
                        Label { Text(title) } icon: { Image(systemName: headline.symbol) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .fixedSize()
            .disabled(model.activity != nil)
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

private struct StatusSymbol: View {
    let mood: GitHeadline.Mood
    let icon: String?
    let isBusy: Bool

    var body: some View {
        ZStack {
            if isBusy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: icon ?? symbol).font(.title2).foregroundStyle(color)
            }
        }
        .frame(width: 38, height: 38)
        .background(color.opacity(0.14), in: .circle)
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch mood {
        case .calm: "checkmark"
        case .ready: "arrow.up.arrow.down"
        case .attention: "exclamationmark"
        }
    }

    private var color: Color {
        switch mood {
        case .calm: .green
        case .ready: .accentColor
        case .attention: .orange
        }
    }
}

private struct DetailsButton: View {
    let text: String
    @State private var isShown = false

    var body: some View {
        Button("Details") { isShown = true }
            .buttonStyle(.link)
            .popover(isPresented: $isShown) {
                ScrollView {
                    Text(verbatim: text)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .frame(width: 460, height: 200)
            }
    }
}

private struct UndoButtons: View {
    let model: GitModel

    var body: some View {
        if let redo = model.redo {
            Button("Redo \(redo.title)", systemImage: "arrow.uturn.forward") { model.redoLast() }
                .labelStyle(.iconOnly)
                .help("Redo \(redo.title)")
        }
        if let undo = model.undo {
            Button("Undo \(undo.title)", systemImage: "arrow.uturn.backward") { model.undoLast() }
                .help("Everything goes back to how it was before")
        }
    }
}

private struct BranchMenu: View {
    let model: GitModel

    var body: some View {
        let here = model.state.branches.filter { !$0.isRemote }
        let onlyOnline = model.state.branches.filter { branch in branch.isRemote && !here.contains { $0.name == branch.name } }
        Menu {
            Button("Try Something New…", systemImage: "plus") { model.branchRequest = .init() }
            Section("Switch To") {
                ForEach(here) { branch in
                    Toggle(branch.name, isOn: Binding { branch.name == model.state.branch } set: { _ in model.switchTo(branch) })
                }
            }
            if !onlyOnline.isEmpty {
                Section("Only on \(model.serverName)") {
                    ForEach(onlyOnline) { branch in
                        Button(branch.name, systemImage: "cloud") { model.switchTo(branch) }
                    }
                }
            }
            if let current = model.currentBranch, here.count > 1 {
                Menu("Merge Into \(current.name)") {
                    ForEach(here.filter { $0.name != current.name }) { branch in
                        Button(branch.name) { model.askToMerge(branch, into: current) }
                    }
                }
                Menu("Delete Branch") {
                    ForEach(here.filter { $0.name != current.name }) { branch in
                        Button(branch.name, role: .destructive) { model.delete(branch) }
                    }
                }
            }
            if !model.state.remotes.isEmpty {
                Divider()
                Button("Check \(model.serverName) Now") { model.checkNow() }
            }
        } label: {
            Label(model.state.branch ?? String(localized: "Old Version"), systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
        }
        .disabled(model.state.operation != nil)
    }
}
