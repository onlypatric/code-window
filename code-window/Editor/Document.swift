import AppKit
import LanguageClient
import Observation
import Syntax
import Workspace

/// A file open in a tab. The editor's text storage is the only copy of the
/// text here; views see just small facts such as `isDirty`.
@Observable
final class Document: Identifiable {
    enum State: Equatable {
        case loading
        case ready
        /// Can't be edited here, with the reason.
        case unsupported(String)
    }

    struct Cursor: Equatable {
        var line = 1
        var column = 1
    }

    /// Bigger files, or ones with extremely long lines, open as plain text.
    nonisolated static let maxHighlightedBytes = 5_000_000
    nonisolated static let maxHighlightedLine = 10_000
    nonisolated static let maxBytes = 50_000_000

    let id = UUID()
    private(set) var url: URL
    private(set) var language: SourceLanguage?
    private(set) var state = State.loading
    private(set) var isDirty = false
    var cursor = Cursor()
    /// The file changed on disk while it had edits here, so saving has to ask.
    var hasConflict = false

    /// The lines that differ from the last commit.
    @ObservationIgnored private(set) var changes = LineChanges()
    @ObservationIgnored private var committed: String?
    @ObservationIgnored private var compareTask: Task<Void, Never>?

    @ObservationIgnored private var wantsFirstChange = false

    /// Goes to the first changed line, now or once it's known.
    func showFirstChange() {
        if let line = changes.starts.first {
            let position = Position(line: max(0, min(line, (editor?.lines.count ?? 1) - 1)), character: 0)
            show(.lines(PositionRange(start: position, end: position)))
            wantsFirstChange = false
        } else {
            wantsFirstChange = true
        }
    }

    /// Reads the last committed version again.
    func loadCommitted() {
        guard state == .ready, let git = window?.git else { return }
        Task {
            committed = await git.committedText(of: url)
            compare(after: .zero)
        }
    }

    private func compare(after delay: Duration) {
        compareTask?.cancel()
        compareTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let editor else { return }
            let new: LineChanges = if let committed, editor.lines.count < 20_000 {
                await Self.changes(from: committed, to: editor.text)
            } else {
                LineChanges()
            }
            guard !Task.isCancelled, new != changes else { return }
            changes = new
            for editor in editors { editor.view.marksDidChange() }
            if wantsFirstChange, !new.isEmpty { showFirstChange() }
        }
    }

    @concurrent
    private nonisolated static func changes(from old: String, to new: String) async -> LineChanges {
        LineChanges(from: old, to: new)
    }

    /// What the language servers found, in the order of the text.
    var problems: [Problem] = []
    /// ESLint has looked at it, so its saved results aren't shown too.
    var isLinted = false
    /// The functions, classes and so on, for the breadcrumb and outline.
    var symbols: [Symbol] = []
    /// Goes up with each change, so they're read again.
    private(set) var changeCount = 0
    /// The window this file is open in.
    @ObservationIgnored weak var window: WindowModel?
    var intelligence: CodeIntelligence? { window?.intelligence }

    /// The editor that reads, saves and colors the text.
    @ObservationIgnored private(set) var source: CodeEditor?
    /// More views of the same text, in other panes.
    @ObservationIgnored private(set) var mirrors: [CodeEditor] = []
    @ObservationIgnored private weak var focused: CodeEditor?

    /// The view last typed or clicked in, which commands are about.
    var editor: CodeEditor? { focused ?? source }
    var editors: [CodeEditor] { source.map { [$0] + mirrors } ?? [] }

    /// Markdown shows as a finished document unless its source is asked for.
    var showsSource = false
    var showsRichText: Bool { language == .markdown && !showsSource && state == .ready }
    /// One page for each tab that shows the file.
    @ObservationIgnored private var rich: [UUID: RichMarkdown] = [:]

    func richMarkdown(_ id: UUID) -> RichMarkdown {
        if let existing = rich[id] { return existing }
        let made = RichMarkdown(document: self)
        rich[id] = made
        return made
    }

    func closeRichMarkdown(_ id: UUID) {
        rich.removeValue(forKey: id)?.close()
    }

    func focus(_ editor: CodeEditor) {
        focused = editor
    }

    func addMirror() -> CodeEditor? {
        guard let source else { return nil }
        let mirror = CodeEditor(document: self, mirroring: source)
        mirrors.append(mirror)
        return mirror
    }

    func removeMirror(_ mirror: CodeEditor) {
        mirror.closePanels()
        mirrors.removeAll { $0 === mirror }
        if focused === mirror { focused = nil }
    }
    /// Called when the text starts to differ from what's saved.
    @ObservationIgnored var onEdit: (() -> Void)?
    @ObservationIgnored let undoManager = UndoManager()
    /// What the file looked like when it was last read or written.
    @ObservationIgnored private var fingerprint: Fingerprint?
    /// Tells whether the text is back to what's saved, without a second copy.
    @ObservationIgnored private var savedLength = 0
    @ObservationIgnored private var savedHash = 0

    var name: String { url.lastPathComponent }

    /// Whether a missing file is fine, because saving will create it.
    @ObservationIgnored private let mayBeNew: Bool

    init(url: URL, mayBeNew: Bool = false) {
        self.url = url
        self.mayBeNew = mayBeNew
    }

    /// A place in the text, in either of the two ways they're given.
    enum Place {
        case range(NSRange)
        case lines(PositionRange)
    }

    /// Text to show once the file is read.
    @ObservationIgnored private var placeToShow: Place?

    /// Selects some text and scrolls to it, now or once the file is read.
    func show(_ place: Place) {
        guard let editor else { return placeToShow = place }
        if showsRichText {
            let line = switch place {
            case .range(let range): editor.lines.line(at: range.location)
            case .lines(let lines): lines.start.line
            }
            for page in rich.values { page.reveal(line: line) }
        }
        switch place {
        case .range(let range): editor.show(range)
        case .lines(let lines): editor.show(editor.range(lines))
        }
    }

    // MARK: Reading

    private struct Fingerprint: Equatable {
        var modified: Date
        var size: Int

        nonisolated init?(_ url: URL) {
            // A new URL each time, because URLs remember old answers.
            let values = try? URL(filePath: url.plainPath).resolvingSymlinksInPath()
                .resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            guard let modified = values?.contentModificationDate, let size = values?.fileSize else { return nil }
            self.modified = modified
            self.size = size
        }
    }

    private enum Contents {
        case text(String, language: SourceLanguage?, highlights: Bool, rules: EditingRules, Fingerprint?)
        case unsupported(String)
    }

    /// Reads the file for the first time and creates its editor.
    func load() async {
        switch await Self.read(url, mayBeNew: mayBeNew) {
        case .unsupported(let reason):
            state = .unsupported(reason)
        case .text(let text, let language, let highlights, let rules, let fingerprint):
            self.language = language
            self.fingerprint = fingerprint
            let editor = CodeEditor(document: self, text: text, rules: rules)
            source = editor
            markSaved(text)
            state = .ready
            if highlights, let language { editor.startHighlighting(language) }
            editor.isHighlightable = highlights
            loadCommitted()
            if let placeToShow { show(placeToShow) }
            placeToShow = nil
            intelligence?.didOpen(self)
        }
    }

    @concurrent
    private nonisolated static func read(_ url: URL, mayBeNew: Bool = false) async -> Contents {
        let fingerprint = Fingerprint(url)
        if mayBeNew, !FileManager.default.fileExists(atPath: url.plainPath) {
            let language = SourceLanguage(fileName: url.lastPathComponent)
            return .text("", language: language, highlights: true, rules: EditingRules(language: language, text: ""), nil)
        }
        if let size = fingerprint?.size, size > maxBytes {
            return .unsupported(String(localized: "This file is too large to open here."))
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            return .unsupported(error.localizedDescription)
        }
        guard !data.contains(0) else {
            return .unsupported(String(localized: "This looks like a binary file, not text."))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .unsupported(String(localized: "This file isn’t UTF-8 text."))
        }

        let firstLine = String(text.prefix { !$0.isNewline }.prefix(200))
        let language = SourceLanguage(fileName: url.lastPathComponent, firstLine: firstLine)
        var longest = 0, current = 0
        for byte in data {
            if byte == 10 { longest = max(longest, current); current = 0 } else { current += 1 }
        }
        let highlights = data.count <= maxHighlightedBytes && max(longest, current) <= maxHighlightedLine
        return .text(text, language: language, highlights: highlights,
                     rules: EditingRules(language: language, text: text), fingerprint)
    }

    /// Takes in a change made by another program. Unsaved edits are never
    /// replaced; saving asks about the conflict instead.
    func refreshFromDisk() async {
        guard state == .ready, !isDirty else { return }
        guard let current = Fingerprint(url), current != fingerprint else { return }
        guard case .text(let text, _, _, _, let newFingerprint) = await Self.read(url),
              !isDirty, let editor
        else { return }
        fingerprint = newFingerprint
        guard text != editor.text else { return }
        editor.replaceAll(with: text)
        undoManager.removeAllActions()
        markSaved(text)
    }

    // MARK: Saving

    /// Writes the text to disk, unless another program changed the file and
    /// `overwriting` is false. Returns whether the file is now saved.
    @discardableResult
    func save(overwriting: Bool = false) throws -> Bool {
        guard state == .ready, let editor else { return true }
        // A deleted file is simply created again.
        if !overwriting, let current = Fingerprint(url), current != fingerprint {
            hasConflict = true
            return false
        }
        let text = editor.text
        // In place, so the owner, permissions and links stay as they were.
        try Data(text.utf8).write(to: url)
        fingerprint = Fingerprint(url)
        // Undo stops at the moment of saving.
        editor.textView.breakUndoCoalescing()
        markSaved(text)
        intelligence?.didSave(self)
        return true
    }

    /// Throws away the edits and reads the file again.
    func revert() async {
        isDirty = false
        fingerprint = nil
        await refreshFromDisk()
    }

    private func markSaved(_ text: String) {
        savedLength = text.utf16.count
        savedHash = text.hashValue
        isDirty = false
    }

    /// Called by the editor after every change to the text.
    func textDidChange(length: Int) {
        changeCount += 1
        if committed != nil { compare(after: .milliseconds(250)) }
        // Only text of the same length can be the saved text again.
        let dirty = length != savedLength || editor?.text.hashValue != savedHash
        guard dirty != isDirty else { return }
        isDirty = dirty
        if dirty { onEdit?() }
    }

    /// Follows a file that was renamed or moved.
    func fileDidMove(to newURL: URL) {
        intelligence?.didClose(self)
        url = newURL
        problems = []
        defer { intelligence?.didOpen(self) }
        let newLanguage = SourceLanguage(fileName: newURL.lastPathComponent, firstLine: editor?.firstLine ?? "")
        if newLanguage != language {
            language = newLanguage
            for editor in editors { editor.languageDidChange(to: newLanguage) }
        }
    }
}
