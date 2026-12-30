import SwiftUI
import Workspace

/// ⌘, ▸ Models: where replies come from.
struct ModelsPane: View {
    @AppStorage("chatGuardsSecrets") private var guardsSecrets = true
    @AppStorage("agentCommand") private var agentCommand = ""

    var body: some View {
        let store = ChatServers.shared
        Form {
            ForEach(store.servers) { server in
                Section {
                    ServerFields(server: server)
                }
            }
            Section {
                TextField("Agent terminal runs", text: $agentCommand, prompt: Text(verbatim: "claude"))
                    .autocorrectionDisabled()
            }
            Section {
                Button("Add an OpenAI-Compatible Server") { store.add() }
                Toggle("Ask before a model elsewhere reads secrets", isOn: $guardsSecrets)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ServerFields: View {
    let server: ModelServer
    @State private var draft = ModelServer.ollama
    @State private var key = ""

    var body: some View {
        TextField("Name", text: $draft.name)
        TextField("Address", text: $draft.address, prompt: Text(verbatim: "https://example.com/v1"))
            .autocorrectionDisabled()
        if draft.kind == .openAI {
            SecureField("API key", text: $key)
                .onSubmit(save)
        }
        if draft.url != nil, draft.url?.scheme == "http", !draft.isOnThisMac {
            Label("Not encrypted: the key and your code can be read on the way.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        HStack {
            Button("Save", action: save)
                .disabled(draft == server && key == ChatServers.shared.key(for: server))
            Spacer()
            if server.id != ModelServer.ollama.id {
                Button("Remove", role: .destructive) { ChatServers.shared.remove(server) }
            }
        }
        .onAppear {
            draft = server
            key = ChatServers.shared.key(for: server)
        }
    }

    private func save() {
        let store = ChatServers.shared
        guard let index = store.servers.firstIndex(where: { $0.id == server.id }) else { return }
        // A key entered for one address isn't kept for another.
        if draft.address != server.address { store.setKey("", for: server) }
        store.servers[index] = draft
        store.setKey(key, for: draft)
    }
}
