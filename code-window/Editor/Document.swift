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
    @ObservationIgnored private(set) var committed: String?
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
    /// New or empty when opened, so it may be a script being written.
    @ObservationIgnored var wasEmpty = false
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
        mirror.apply(source.preferences, explicit: Preferences())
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

    /// How the bytes on disk spell the text, kept when saving.
    struct Encoding: Equatable {
        var encoding = String.Encoding.utf8
        var hasMark = false

        var name: String {
            switch encoding {
            case .utf16LittleEndian: "UTF-16 LE"
            case .utf16BigEndian: "UTF-16 BE"
            case .isoLatin1: "Latin-1"
            default: hasMark ? "UTF-8 with BOM" : "UTF-8"
            }
        }

        private var mark: [UInt8] {
            guard hasMark else { return [] }
            return switch encoding {
            case .utf16LittleEndian: [0xFF, 0xFE]
            case .utf16BigEndian: [0xFE, 0xFF]
            default: [0xEF, 0xBB, 0xBF]
            }
        }

        /// Nil if the text has characters this encoding can't write.
        func data(_ text: String) -> Data? {
            text.data(using: encoding).map { Data(mark) + $0 }
        }

        /// Nil for a binary file.
        nonisolated static func read(_ data: Data) -> (String, Encoding)? {
            for (mark, encoding) in [([0xEF, 0xBB, 0xBF], String.Encoding.utf8), ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian)]
            where data.starts(with: mark.map(UInt8.init)) {
                return String(data: data.dropFirst(mark.count), encoding: encoding).map { ($0, Encoding(encoding: encoding, hasMark: true)) }
            }
            guard !data.contains(0) else { return nil }
            if let text = String(data: data, encoding: .utf8) { return (text, Encoding()) }
            return String(data: data, encoding: .isoLatin1).map { ($0, Encoding(encoding: .isoLatin1)) }
        }
    }

    private(set) var encoding = Encoding()

    /// Changes what saving writes.
    func save(as encoding: Encoding) throws {
        self.encoding = encoding
        try save()
    }

    private enum Contents {
        case text(String, language: SourceLanguage?, highlights: Bool, rules: EditingRules, Fingerprint?, Encoding)
        case unsupported(String)
    }

    /// Reads the file for the first time and creates its editor.
    func load() async {
        switch await Self.read(url, mayBeNew: mayBeNew) {
        case .unsupported(let reason):
            state = .unsupported(reason)
        case .text(let text, let language, let highlights, let rules, let fingerprint, let encoding):
            self.encoding = encoding
            self.language = language
            self.fingerprint = fingerprint
            let editor = CodeEditor(document: self, text: text, rules: rules)
            source = editor
            window?.apply(to: self)
            markSaved(text)
            wasEmpty = text.isEmpty
            state = .ready
            LaunchTiming.mark("file")
            if highlights, let language { editor.startHighlighting(language) }
            editor.isHighlightable = highlights
            loadCommitted()
            if let placeToShow { show(placeToShow) }
            placeToShow = nil
            intelligence?.didOpen(self)
            checkModelfile(after: .zero)
        }
    }

    @ObservationIgnored private var modelfileCheck: Task<Void, Never>?

    /// A Modelfile has no language server; it's checked here as it's typed.
    private func checkModelfile(after delay: Duration) {
        guard language == .modelfile else { return }
        modelfileCheck?.cancel()
        modelfileCheck = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, let editor else { return }
            let folder = url.deletingLastPathComponent()
            let scan = Modelfile.scan(editor.text)
            var found = scan.problems.map { ($0.range, $0.isError, $0.message) }
            for (path, range) in scan.paths {
                let file = path.hasPrefix("/") ? URL(filePath: path) : path.hasPrefix("~")
                    ? URL(filePath: (path as NSString).expandingTildeInPath) : folder.appending(path: path)
                if !FileManager.default.fileExists(atPath: file.plainPath) { found.append((range, true, String(localized: "No file at this path"))) }
            }
            problems = found.sorted { $0.0.location < $1.0.location }.map { range, isError, message in
                Problem(
                    range: range, severity: isError ? .error : .warning, message: message, source: "Modelfile",
                    isUnused: false, kind: nil,
                    diagnostic: Diagnostic(message: message, code: "modelfile", range: PositionRange(
                        start: editor.position(range.location), end: editor.position(NSMaxRange(range)))))
            }
            for editor in editors { editor.problemsDidChange() }
        }
    }

    @concurrent
    private nonisolated static func read(_ url: URL, mayBeNew: Bool = false) async -> Contents {
        let fingerprint = Fingerprint(url)
        if mayBeNew, !FileManager.default.fileExists(atPath: url.plainPath) {
            let language = SourceLanguage(fileName: url.lastPathComponent)
            return .text("", language: language, highlights: true, rules: EditingRules(language: language, text: ""), nil, Encoding())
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
        guard let (text, encoding) = Encoding.read(data) else {
            return .unsupported(String(localized: "This looks like a binary file, not text."))
        }

        let firstLine = String(text.prefix { !$0.isNewline }.prefix(200))
        let language = SourceLanguage(fileName: url.lastPathComponent, text: text)
        var longest = 0, current = 0
        for byte in data {
            if byte == 10 { longest = max(longest, current); current = 0 } else { current += 1 }
        }
        let highlights = data.count <= maxHighlightedBytes && max(longest, current) <= maxHighlightedLine
        return .text(text, language: language, highlights: highlights,
                     rules: EditingRules(language: language, text: text), fingerprint, encoding)
    }

    /// Takes in a change made by another program. Unsaved edits are never
    /// replaced; saving asks about the conflict instead.
    func refreshFromDisk() async {
        guard state == .ready, !isDirty else { return }
        guard let current = Fingerprint(url), current != fingerprint else { return }
        guard case .text(let text, _, _, _, let newFingerprint, let newEncoding) = await Self.read(url),
              !isDirty, let editor
        else { return }
        fingerprint = newFingerprint
        encoding = newEncoding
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
        // A character the old encoding lacks moves the file to UTF-8.
        if encoding.data(text) == nil { encoding = Encoding() }
        try (encoding.data(text) ?? Data(text.utf8)).write(to: url)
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
        checkModelfile(after: .milliseconds(200))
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
