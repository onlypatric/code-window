import AppKit
import SwiftUI
import Workspace

/// A conversation with a model about the project.
struct ChatTab: View {
    let window: WindowModel
    @Bindable var model: ChatModel
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(model: model)
            Divider()
            transcript
            if let proposal = model.session.pending {
                ApprovalCard(session: model.session, proposal: proposal, server: window.remote?.project.host)
                    .id(proposal.id)
            }
            input
        }
        .task(id: model.server) { await model.refresh() }
        .onAppear { isTyping = true }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let failure = model.failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if model.session.items.isEmpty {
                    Text("Reads run by themselves. Every change and command waits for you.")
                        .foregroundStyle(.secondary)
                }
                if !model.session.usesTools {
                    Text("This model can’t use tools, so it sees only what you send.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.session.items) { ChatRow(item: $0) }
                if model.session.isBusy, model.session.pending == nil {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(14)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let attachment = model.attachment(from: window) {
                Toggle(isOn: $model.attaches) {
                    Label(attachment.label, systemImage: "paperclip")
                }
                .toggleStyle(.button)
                .controlSize(.small)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about the project", text: $model.draft, axis: .vertical)
                    .lineLimit(1...8)
                    .textFieldStyle(.roundedBorder)
                    .focused($isTyping)
                    .onSubmit { model.send(in: window) }
                if model.session.isBusy {
                    Button("Stop", systemImage: "stop.fill") { model.session.stop() }
                } else {
                    Button("Send", systemImage: "arrow.up") { model.send(in: window) }
                        .disabled(model.draft.isEmpty || model.session.model.isEmpty)
                }
            }
            .labelStyle(.iconOnly)
        }
        .padding(12)
        .frame(maxWidth: 820)
    }
}

private struct ChatHeader: View {
    @Bindable var model: ChatModel
    @State private var showsMemory = false

    var body: some View {
        let session = model.session
        HStack(spacing: 10) {
            Picker("Server", selection: $model.serverID) {
                ForEach(ChatServers.shared.servers) { Text(verbatim: $0.name).tag($0.id) }
            }
            Picker("Model", selection: Binding { session.model } set: { name in Task { await model.choose(name) } }) {
                ForEach(model.models) { Text(verbatim: $0.name).tag($0.name) }
            }
            .frame(maxWidth: 260)
            Picker("Context", selection: Binding { session.contextLength } set: { model.setContext($0) }) {
                ForEach(ChatModel.contextSizes.filter { $0 <= model.info?.contextLength ?? .max }, id: \.self) {
                    Text(verbatim: "\($0 / 1024)k").tag($0)
                }
            }
            .help("How much the model can see at once. More takes more memory.")
            Gauge(value: min(1, Double(session.used) / Double(max(1, session.contextLength)))) {}
                .gaugeStyle(.accessoryLinearCapacity)
                .frame(width: 60)
                .help("About \(session.used) of \(session.contextLength) tokens")
            if model.isElsewhere {
                Image(systemName: "icloud")
                    .help("What you send, and what the model reads, leaves this Mac")
            }
            Spacer()
            Button("Memory", systemImage: "memorychip") { showsMemory.toggle() }
                .popover(isPresented: $showsMemory) { MemoryView(model: model) }
            Button("New Conversation", systemImage: "square.and.pencil") { session.clear() }
                .disabled(session.isBusy)
        }
        .labelsHidden()
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

private struct MemoryView: View {
    let model: ChatModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Mac: \(bytes(model.memory.used)) of \(bytes(model.memory.total))")
            ProgressView(value: Double(model.memory.used), total: Double(max(1, model.memory.total)))
            if model.server.kind == .ollama, model.loaded.isEmpty {
                Text("No model is loaded.").foregroundStyle(.secondary)
            }
            ForEach(model.loaded) { loaded in
                HStack {
                    VStack(alignment: .leading) {
                        Text(verbatim: loaded.name)
                        Text("\(bytes(UInt64(max(0, loaded.bytes)))), \(Int(Double(loaded.bytesOnGPU) / Double(max(1, loaded.bytes)) * 100))% on the GPU")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Unload") { Task { await model.unload(loaded.name) } }
                }
            }
        }
        .padding()
        .frame(width: 320)
        .task {
            while !Task.isCancelled {
                await model.updateMemory()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func bytes(_ count: UInt64) -> String { Int64(count).formatted(.byteCount(style: .memory)) }
}

private struct ChatRow: View {
    let item: ChatSession.Item
    @State private var isOpen = false

    var body: some View {
        switch item.content {
        case .question(let text):
            Text(verbatim: text)
                .textSelection(.enabled)
                .padding(10)
                .background(.tint.opacity(0.15), in: .rect(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .answer(let text, let thinking):
            VStack(alignment: .leading, spacing: 8) {
                if !thinking.isEmpty {
                    DisclosureGroup("Thinking", isExpanded: $isOpen) {
                        Text(verbatim: thinking).font(.callout).textSelection(.enabled)
                    }
                    .foregroundStyle(.secondary)
                }
                AnswerText(text: text)
            }
        case .tool(let call, let result):
            DisclosureGroup(isExpanded: $isOpen) {
                Text(verbatim: ToolGuard.visible(String((result ?? "").prefix(4000))))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack(spacing: 6) {
                    Text(verbatim: call.name).fontWeight(.medium)
                    Text(verbatim: ToolGuard.visible(subject(of: call)))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if result == nil { ProgressView().controlSize(.mini) }
                }
                .font(.callout)
            }
            .foregroundStyle(.secondary)
        case .notice(let text):
            Label(text, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }

    private func subject(of call: ToolCall) -> String {
        let values = call.values
        return ["path", "command", "query", "folder", "name"].compactMap { values[$0] as? String }.first ?? ""
    }
}

/// An answer, with its code set apart. Nothing is loaded from links.
private struct AnswerText: View {
    let text: String

    var body: some View {
        let parts = text.components(separatedBy: "```")
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index.isMultiple(of: 2) {
                    let prose = part.trimmingCharacters(in: .newlines)
                    if !prose.isEmpty { Text(Self.styled(prose)).textSelection(.enabled) }
                } else {
                    CodeBlock(code: String(part.drop { $0 != "\n" }.dropFirst()))
                }
            }
        }
    }

    private static func styled(_ text: String) -> AttributedString {
        var styled = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        // Where a link goes is written out, so nothing hides behind its words.
        for run in styled.runs.reversed() {
            guard let link = run.link else { continue }
            styled[run.range].link = nil
            if String(styled[run.range].characters) != link.absoluteString {
                styled.insert(AttributedString(" (\(link.absoluteString))"), at: run.range.upperBound)
            }
        }
        return styled
    }
}

private struct CodeBlock: View {
    let code: String

    var body: some View {
        let shown = code.trimmingCharacters(in: .newlines)
        Text(verbatim: shown)
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
            .overlay(alignment: .topTrailing) {
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(shown, forType: .string)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .padding(6)
            }
    }
}

/// A change waiting for you. Nothing here has a key, so typing can't approve.
private struct ApprovalCard: View {
    let session: ChatSession
    let proposal: ProjectTools.Proposal
    /// Where commands run, when not on this Mac.
    let server: String?
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title).font(.headline)
            if let warning = proposal.warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            ScrollView {
                content
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .frame(maxHeight: 280)
            .fixedSize(horizontal: false, vertical: true)
            .background(.background, in: .rect(cornerRadius: 8))
            HStack {
                TextField("Why not, or what instead", text: $note)
                    .textFieldStyle(.roundedBorder)
                Button("Deny") { session.decide(false, note: note) }
                Button(approval) { session.decide(true) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
        .padding(.horizontal, 12)
        .frame(maxWidth: 820)
    }

    private var title: String {
        switch proposal.change {
        case .command: server.map { String(localized: "Run this command on \($0)?") } ?? String(localized: "Run this command in the project?")
        case .write(let path, let before, _):
            ToolGuard.visible(before == nil ? String(localized: "Create \(path)?") : String(localized: "Change \(path)?"))
        case .readSecret(let path): ToolGuard.visible(String(localized: "Let the model read \(path)?"))
        }
    }

    private var approval: LocalizedStringKey {
        switch proposal.change {
        case .command: "Run"
        case .write: "Write"
        case .readSecret: "Allow"
        }
    }

    @ViewBuilder private var content: some View {
        switch proposal.change {
        case .command(let command):
            Text(verbatim: ToolGuard.visible(command))
        case .readSecret(let path):
            Text(verbatim: ToolGuard.visible(path))
        case .write(_, let before, let after):
            let lines = before.map { LineDiff.lines(from: $0, to: after) }
                ?? after.split(separator: "\n", omittingEmptySubsequences: false).map { LineDiff.Line(kind: .added, text: String($0)) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    DiffLine(line: line)
                }
            }
        }
    }
}

private struct DiffLine: View {
    let line: LineDiff.Line

    var body: some View {
        let (mark, color): (String, Color) = switch line.kind {
        case .added: ("+ ", .green)
        case .removed: ("− ", .red)
        case .same: ("  ", .clear)
        case .skipped: ("⋯ ", .clear)
        }
        Text(verbatim: mark + ToolGuard.visible(line.text))
            .foregroundStyle(line.kind == .skipped ? .secondary : .primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.18))
    }
}
