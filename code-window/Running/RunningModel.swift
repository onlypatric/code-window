import Foundation
import LanguageClient
import Observation
import Workspace

/// What the window has running, and how much memory each part takes.
@Observable
final class RunningModel: Identifiable {
    struct Sizes: Equatable {
        var app: UInt64 = 0
        var servers: [ServerKind: UInt64] = [:]
        var tabs: [UUID: UInt64] = [:]

        var total: UInt64 { app + servers.values.reduce(0, +) + tabs.values.reduce(0, +) }
    }

    let id = UUID()
    private(set) var sizes = Sizes()

    /// Reads the sizes again. The system is asked away from the main thread.
    func measure(_ window: WindowModel) async {
        let servers = window.intelligence?.processes ?? [:]
        var tabs: [UUID: Int32] = [:]
        for tab in window.tabs {
            switch tab {
            case .terminal(let session): tabs[tab.id] = session.shellProcess
            case .preview(let preview): tabs[tab.id] = preview.webProcess
            default: break
            }
        }
        sizes = await Self.read(servers: servers, tabs: tabs)
    }

    @concurrent
    private nonisolated static func read(servers: [ServerKind: Int32], tabs: [UUID: Int32]) async -> Sizes {
        Sizes(app: ProcessMemory.footprint(of: getpid()) ?? 0,
              servers: servers.mapValues { ProcessMemory.total(of: $0) },
              tabs: tabs.mapValues { ProcessMemory.total(of: $0) })
    }
}
