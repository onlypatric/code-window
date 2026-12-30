import AppKit
import Observation
import Workspace

/// A window on a folder of a server: when to exchange changes, and what to ask.
/// The connection is only used for an exchange; nothing keeps running there.
@Observable
final class RemoteModel {
    let project: RemoteProject
    let folder: URL
    private(set) var isSyncing = false
    private(set) var failure: String?
    private(set) var conflicts: [String] = []
    private(set) var lastSync: Date?

    @ObservationIgnored private let sync: RemoteSync
    @ObservationIgnored private var changed: Set<String> = []
    @ObservationIgnored private var wantsAll = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(project: RemoteProject, folder: URL) {
        self.project = project
        self.folder = folder
        sync = RemoteSync(project: project, mirror: folder)
    }

    /// Files changed here, to send soon.
    func changedHere(_ paths: [String]) {
        changed.formUnion(paths)
        schedule(after: .milliseconds(400))
    }

    /// Looks at everything on both sides.
    func refresh() {
        wantsAll = true
        schedule(after: .zero)
    }

    /// Only if it has been a while, such as on coming back to the app.
    func refreshIfOld() {
        if lastSync.map({ -$0.timeIntervalSinceNow > 30 }) ?? false { refresh() }
    }

    /// Everything waiting has been exchanged when this returns.
    func finished() async { await task?.value }

    private func schedule(after delay: Duration) {
        guard task == nil else { return }
        task = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while let self, wantsAll || !changed.isEmpty {
                let only = wantsAll ? nil : Array(changed)
                wantsAll = false
                changed = []
                await exchange { try await $0.sync(only: only) }
                // A failure waits for the next change or a refresh.
                if failure != nil { break }
            }
            self?.task = nil
        }
    }

    private func exchange(_ work: @escaping @Sendable (RemoteSync) async throws -> RemoteSync.Report) async {
        isSyncing = true
        defer { isSyncing = false }
        do {
            let report = try await work(sync)
            failure = nil
            lastSync = .now
            // A partial look says nothing about files it didn't see.
            let settled = Set(report.uploaded + report.downloaded + report.removedHere)
            let new = report.conflicts.filter { !conflicts.contains($0) }
            conflicts = (conflicts.filter { !settled.contains($0) } + new).sorted()
            if !new.isEmpty { tellAboutConflicts(new) }
            if !report.toDelete.isEmpty { askToDelete(report.toDelete) }
        } catch {
            failure = error.localizedDescription
        }
    }

    // MARK: Questions

    func settle(_ path: String, keepingMine: Bool) {
        Task {
            await exchange { try await $0.sync(only: [path], keepingMine: keepingMine ? [path] : [], takingTheirs: keepingMine ? [] : [path]) }
            if failure == nil { conflicts.removeAll { $0 == path } }
        }
    }

    private func tellAboutConflicts(_ paths: [String]) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Changed both here and on \(project.host)")
        alert.informativeText = paths.prefix(8).joined(separator: "\n")
            + String(localized: "\n\nNeither was overwritten. Choose which to keep from the server button in the toolbar.")
        alert.runModal()
    }

    private func askToDelete(_ paths: [String]) {
        let alert = NSAlert()
        alert.messageText = paths.count == 1
            ? String(localized: "Delete “\(paths[0])” on \(project.host) too?")
            : String(localized: "Delete \(paths.count) files on \(project.host) too?")
        alert.informativeText = String(localized: "They can’t be brought back from the server.") + "\n" + paths.prefix(8).joined(separator: "\n")
        // The safe answer is the one Return gives.
        alert.addButton(withTitle: String(localized: "Keep on Server"))
        alert.addButton(withTitle: String(localized: "Delete on Server")).hasDestructiveAction = true
        let isDelete = alert.runModal() == .alertSecondButtonReturn
        let set = Set(paths)
        Task {
            await exchange { try await $0.sync(only: paths, deleting: isDelete ? set : [], takingTheirs: isDelete ? [] : set) }
        }
    }

    // MARK: Opening

    /// Asks for a server and folder, fetches it and hands back the copy.
    static func open(then show: @escaping (URL) -> Void) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Open Over SSH")
        alert.informativeText = String(localized: "A copy is kept on this Mac and changes are exchanged as you save. Nothing is installed on the server. It needs a key or the SSH agent.")
        alert.addButton(withTitle: String(localized: "Open"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let host = NSTextField(string: UserDefaults.standard.string(forKey: "sshHost") ?? "")
        host.placeholderString = "me@server"
        let path = NSTextField(string: UserDefaults.standard.string(forKey: "sshPath") ?? "")
        path.placeholderString = "~/project"
        let fields = NSStackView(views: [host, path])
        fields.orientation = .vertical
        fields.frame = NSRect(x: 0, y: 0, width: 300, height: 56)
        for field in [host, path] { field.widthAnchor.constraint(equalToConstant: 300).isActive = true }
        alert.accessoryView = fields
        alert.window.initialFirstResponder = host
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        UserDefaults.standard.set(host.stringValue, forKey: "sshHost")
        UserDefaults.standard.set(path.stringValue, forKey: "sshPath")
        do {
            let project = try RemoteProject(host: host.stringValue, path: path.stringValue)
            let mirror = project.mirror()
            let progress = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 70), styleMask: [.titled], backing: .buffered, defer: false)
            let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 25, width: 20, height: 20))
            spinner.style = .spinning
            spinner.startAnimation(nil)
            let label = NSTextField(labelWithString: String(localized: "Fetching \(project.name)…"))
            label.frame = NSRect(x: 52, y: 26, width: 210, height: 18)
            progress.contentView?.addSubview(spinner)
            progress.contentView?.addSubview(label)
            progress.isReleasedWhenClosed = false
            progress.center()
            progress.makeKeyAndOrderFront(nil)
            Task {
                defer { progress.close() }
                do {
                    // The window does this again, and asks about anything in doubt.
                    if !FileManager.default.fileExists(atPath: mirror.path(percentEncoded: false)) {
                        _ = try await RemoteSync(project: project, mirror: mirror).sync()
                    }
                    show(mirror)
                } catch {
                    let failed = NSAlert()
                    failed.messageText = String(localized: "Couldn’t open \(project.name)")
                    failed.informativeText = error.localizedDescription
                    failed.runModal()
                }
            }
        } catch {
            let failed = NSAlert()
            failed.messageText = error.localizedDescription
            failed.runModal()
        }
    }
}
