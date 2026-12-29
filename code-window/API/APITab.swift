import SwiftUI
import Workspace

/// Endpoints on the left; the chosen one, to fill in and send, on the right.
struct APITab: View {
    let window: WindowModel
    @Bindable var model: APIModel

    var body: some View {
        Group {
            if let failure = model.failure, model.api == nil {
                ContentUnavailableView(failure, systemImage: "exclamationmark.triangle")
            } else if model.api == nil {
                ProgressView()
            } else {
                HSplitView {
                    list.frame(minWidth: 130, idealWidth: 200, maxWidth: 360)
                    if let operation = model.operation {
                        detail(operation).frame(minWidth: 260, maxWidth: .infinity)
                    } else {
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await window.load(model) }
    }

    private var list: some View {
        VStack(spacing: 0) {
            TextField("Filter", text: $model.filter)
                .textFieldStyle(.roundedBorder)
                .padding(6)
            List(selection: $model.selected) {
                ForEach(model.groups, id: \.tag) { group in
                    Section(group.tag) {
                        ForEach(group.operations) { operation in
                            HStack(spacing: 6) {
                                MethodLabel(method: operation.method)
                                Text(verbatim: operation.path).lineLimit(1).truncationMode(.head)
                            }
                            .help(operation.summary)
                            .contextMenu {
                                Button("Copy for Agents") { copy(operation) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func copy(_ operation: OpenAPI.Operation) {
        window.copy(model.reference(to: operation, schema: window.schemaName(of: model)))
    }

    private func detail(_ operation: OpenAPI.Operation) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    MethodLabel(method: operation.method)
                    Text(verbatim: operation.path).font(.headline.monospaced()).textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                if !operation.summary.isEmpty { Text(verbatim: operation.summary).foregroundStyle(.secondary) }
                Button("Copy for Agents", systemImage: "doc.on.clipboard") { copy(operation) }
                    .fixedSize()

                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 6) {
                    row("Server") { TextField("", text: $model.server) }
                    if operation.needsAuthorization { row("Authorization") { SecureField("Token", text: $model.authorization) } }
                    ForEach(operation.parameters) { parameter in
                        GridRow {
                            Text(verbatim: parameter.name)
                                .fontWeight(parameter.isRequired ? .semibold : .regular)
                                .help(parameter.place.rawValue)
                            field(parameter)
                        }
                    }
                }
                .textFieldStyle(.roundedBorder)

                if operation.contentType != nil {
                    TextEditor(text: $model.body)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .frame(minHeight: 100, maxHeight: 260)
                        .border(.separator)
                }

                HStack {
                    Button("Send") { model.send() }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isSending)
                    if model.isSending {
                        ProgressView().controlSize(.small)
                        Button("Cancel") { model.cancel() }
                    }
                    if let response = model.response {
                        Text(verbatim: "\(response.status)").bold()
                            .foregroundStyle(response.status < 300 ? .green : response.status < 400 ? .orange : .red)
                        Text(verbatim: "\(response.time.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))  \(response.size.formatted(.byteCount(style: .file)))")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Copy for Agents", systemImage: "doc.on.clipboard") {
                            window.copy(model.reference(to: operation, schema: window.schemaName(of: model))
                                        + "\n\nIt answered \(response.status):\n\n```\n\(String(response.body.prefix(20_000)))\n```\n")
                        }
                        .labelStyle(.iconOnly)
                        .help("Copy for Agents, with this response")
                    }
                }
                if let failure = model.sendFailure { Text(verbatim: failure).foregroundStyle(.red) }
                if let response = model.response {
                    Text(verbatim: String(response.body.prefix(200_000)))
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    DisclosureGroup("Headers") {
                        Text(verbatim: response.headers)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(14)
        }
        .id(operation.id)
    }

    private func row(_ name: LocalizedStringKey, @ViewBuilder field: () -> some View) -> some View {
        GridRow {
            Text(name)
            field()
        }
    }

    @ViewBuilder private func field(_ parameter: OpenAPI.Parameter) -> some View {
        let value = Binding { model.values[parameter.id] ?? "" } set: { model.values[parameter.id] = $0 }
        let choices = parameter.type == "boolean" ? ["true", "false"] : parameter.choices
        if choices.isEmpty {
            TextField(parameter.type, text: value)
        } else {
            Picker("", selection: value) {
                Text("—").tag("")
                ForEach(choices, id: \.self) { Text(verbatim: $0).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct MethodLabel: View {
    let method: String

    var body: some View {
        Text(verbatim: method)
            .font(.caption2.bold().monospaced())
            .foregroundStyle(color)
            .frame(width: 46, alignment: .leading)
    }

    private var color: Color {
        switch method {
        case "GET": .blue
        case "POST": .green
        case "PUT", "PATCH": .orange
        case "DELETE": .red
        default: .secondary
        }
    }
}
