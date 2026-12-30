import Foundation
import Observation
import Security
import Workspace

/// The model servers you've set up, for every project. Keys are in the Keychain.
@Observable
final class ChatServers {
    static let shared = ChatServers()

    /// Ollama on this Mac is always first.
    var servers: [ModelServer] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(servers), forKey: "chatServers") }
    }

    private init() {
        let saved = UserDefaults.standard.data(forKey: "chatServers").flatMap { try? JSONDecoder().decode([ModelServer].self, from: $0) }
        servers = saved?.isEmpty == false ? saved! : [.ollama]
    }

    func add() {
        servers.append(ModelServer(name: String(localized: "New Server"), kind: .openAI, address: "https://"))
    }

    func remove(_ server: ModelServer) {
        setKey("", for: server)
        servers.removeAll { $0.id == server.id }
    }

    // MARK: Keys

    /// Stored under the address too, so a key never follows an address that changed.
    private func query(_ server: ModelServer) -> [String: Any] {
        let origin = server.url.map { "\($0.scheme ?? "")://\($0.host() ?? ""):\($0.port ?? 0)" } ?? ""
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "app.codewindow.chat",
                kSecAttrAccount as String: server.id.uuidString + " " + origin]
    }

    func key(for server: ModelServer) -> String {
        var request = query(server)
        request[kSecReturnData as String] = true
        var found: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    func setKey(_ key: String, for server: ModelServer) {
        SecItemDelete(query(server) as CFDictionary)
        guard !key.isEmpty, server.url != nil else { return }
        var item = query(server)
        item[kSecValueData as String] = Data(key.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }
}
