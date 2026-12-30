import AppKit
import LanguageClient
import Syntax
import Workspace

/// The editor for one document: the text view, the line numbers and the
/// highlighting. It lives as long as the tab, so the cursor, scroll position
/// and undo history survive switching tabs.
final class CodeEditor: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
    let view: CodeEditorView
    let textView: CodeTextView
    private(set) var lines: LineIndex
    /// How this file wants to be shown and typed.
    private(set) var preferences = EditorSettings.defaults
    let folds = Folds()
    var blame: (line: Int, text: String)?
    var blameTask: Task<Void, Never>?

    private(set) weak var document: Document?
    /// Set on an extra view of a file: the editor whose text it copies.
    private(set) weak var original: CodeEditor?
    /// While copying a change from the other side, so it isn't sent back.
    private var isSyncing = false
    /// Small enough for highlighting and language servers.
    var isHighlightable = false
    /// Goes up with every edit.
    private(set) var revision = 0
    private(set) lazy var completions = CompletionController(editor: self)
    private(set) lazy var hover = HoverController(editor: self)
    private(set) lazy var signatures = SignatureController(editor: self)
    private var highlighter: Highlighter?
    private var startTask: Task<Void, Never>?
    private var highlightTask: Task<Void, Never>?
    /// Edits the highlighter hasn't seen yet.
    private var pendingEdits: [TextEdit] = []
    private var needsHighlighting = false

    private var storage: NSTextStorage { textView.textStorage ?? NSTextStorage() }

    /// A real copy: the storage's own string changes as the person types.
    var text: String { String(decoding: Array(textView.string.utf16), as: UTF16.self) }
    var firstLine: String { String(textView.string.prefix { !$0.isNewline }.prefix(200)) }

    init(document: Document, text: String, rules: EditingRules) {
        self.document = document
        lines = LineIndex(text)
        textView = CodeTextView(usingTextLayoutManager: true)
        textView.rules = rules
        view = CodeEditorView(textView: textView)
        super.init()

        textView.setUp()
        textView.fileDrops = { [weak document] in document?.window }
        storage.setAttributedString(NSAttributedString(
            string: text, attributes: CodeTextView.attributes(font: EditorSettings.shared.font)))
        textView.typingAttributes = CodeTextView.attributes(font: EditorSettings.shared.font)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.delegate = self
        textView.editor = self
        storage.delegate = self
        (textView.textLayoutManager?.textContentManager as? NSTextContentStorage)?.delegate = folds
        view.sticky.editor = self
        view.gutter.editor = self
        view.overview.editor = self
        view.onScroll = { [weak self] in
            self?.setNeedsHighlighting()
            self?.closePanels()
            self?.view.sticky.update()
        }
        view.onLayout = { [weak self] in self?.reveal() }
        view.updateGutterWidth(lineCount: lines.count)
        view.makeRoom(forColumns: Self.longestLine(in: text))
    }

    /// Something in the system keeps parts of a text view that has been in a
    /// window, a few megabytes for each file ever opened. So it's emptied, once
    /// whatever let the editor go is over.
    isolated deinit {
        textView.delegate = nil
        textView.textStorage?.delegate = nil
        Task { [textView] in Self.takeApart(textView) }
    }

    private static func takeApart(_ textView: CodeTextView) {
        guard textView.window == nil, let content = textView.textContentStorage, let layout = textView.textLayoutManager else { return }
        content.delegate = nil
        // Laying out nothing retires the views made for each line.
        textView.textStorage?.setAttributedString(NSAttributedString())
        layout.textViewportLayoutController.layoutViewport()
        content.removeTextLayoutManager(layout)
        content.textStorage = NSTextStorage()
    }

    /// Another view of the same text, with its own cursor and scrolling. Edits
    /// made in it go to the original, which keeps undo and tells everyone else.
    convenience init(document: Document, mirroring original: CodeEditor) {
        self.init(document: document, text: original.text, rules: original.textView.rules)
        isSyncing = true
        storage.setAttributedString(original.storage)
        isSyncing = false
        self.original = original
        isHighlightable = original.isHighlightable
        textView.allowsUndo = false
        textView.isEditable = original.textView.isEditable
        textView.setSelectedRange(original.textView.selectedRange())
    }

    /// Makes the same change as was made in another view of this file.
    private func take(_ edit: TextEdit) {
        guard !isSyncing else { return }
        isSyncing = true
        storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: textView.typingAttributes))
        isSyncing = false
    }

    /// Makes a mirror's change here, as something that can be undone.
    private func adopt(_ edit: TextEdit, from mirror: CodeEditor) {
        guard textView.shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
        mirror.isSyncing = true
        storage.replaceCharacters(in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: textView.typingAttributes))
        textView.didChangeText()
        mirror.isSyncing = false
    }

    /// The most columns any line takes up, counting tabs as four and wide
    /// characters, such as emoji, as two.
    private static func longestLine(in text: String) -> Int {
        var longest = 0, current = 0
        for unit in text.utf16 {
            switch unit {
            case 10: longest = max(longest, current); current = 0
            case 9: current += 4
            case 0..<0x1100: current += 1
            default: current += 2
            }
        }
        return max(longest, current)
    }

    /// Takes the settings for this file. `explicit` is what the project says,
    /// which wins over how the file already looks.
    func apply(_ preferences: Preferences, explicit: Preferences) {
        self.preferences = preferences
        let width = preferences.tabWidth ?? 4
        let detected = textView.rules.indentUnit
        var unit = detected
        // An empty file has nothing to go by.
        if explicit.insertSpaces != nil || explicit.tabWidth != nil || storage.length == 0 {
            let usesSpaces = explicit.insertSpaces ?? (storage.length == 0 ? preferences.insertSpaces ?? true : detected != "\t")
            let size = explicit.tabWidth ?? (storage.length == 0 ? width : detected == "\t" ? width : detected.count)
            unit = usesSpaces ? String(repeating: " ", count: size) : "\t"
        }
        textView.rules.indentUnit = unit
        if textView.tabWidth != width {
            textView.tabWidth = width
            apply(font: EditorSettings.shared.font)
        }
        view.wraps = preferences.wrap == true
        view.sticky.update()
        if preferences.blame != true { blame = nil } else { updateBlame() }
        textView.needsDisplay = true
    }

    /// Colors again after the theme changed.
    func themeDidChange() {
        textView.backgroundColor = SyntaxTheme.background
        view.scrollView.backgroundColor = SyntaxTheme.background
        storage.addAttribute(.foregroundColor, value: SyntaxTheme.text, range: NSRange(location: 0, length: storage.length))
        textView.typingAttributes = CodeTextView.attributes(font: EditorSettings.shared.font, tabWidth: textView.tabWidth)
        setNeedsHighlighting()
        textView.needsDisplay = true
        view.marksDidChange()
    }

    /// Text to scroll to once the view has a size.
    private var rangeToReveal: NSRange?

    func show(_ range: NSRange) {
        let range = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
        unfold(at: range.location)
        textView.setSelectedRange(range)
        rangeToReveal = range
        reveal()
    }

    /// Scrolls to the text, a third of the way down, if the view is on screen.
    func reveal() {
        guard let range = rangeToReveal, textView.window != nil, view.scrollView.contentSize.height > 50 else { return }
        rangeToReveal = nil
        textView.scrollRangeToVisible(range)
        guard let frame = textView.frame(of: range.location) else { return }
        let visible = view.scrollView.contentSize.height
        let top = min(max(0, frame.midY - visible / 3), max(0, textView.frame.height - visible))
        textView.scroll(NSPoint(x: textView.visibleRect.minX, y: top))
        textView.showFindIndicator(for: range)
    }

    /// The selected text, if it's short and on one line.
    var selectedWord: String? {
        let range = textView.selectedRange()
        guard (1...100).contains(range.length) else { return nil }
        let text = (textView.string as NSString).substring(with: range)
        return text.contains(where: \.isNewline) ? nil : text
    }

    func apply(font: NSFont) {
        let attributes = CodeTextView.attributes(font: font, tabWidth: textView.tabWidth)
        storage.beginEditing()
        // Not the color, so the highlighting stays.
        for key in [NSAttributedString.Key.font, .paragraphStyle] {
            if let value = attributes[key] {
                storage.addAttribute(key, value: value, range: NSRange(location: 0, length: storage.length))
            }
        }
        storage.endEditing()
        textView.typingAttributes = attributes
        view.updateGutterWidth(lineCount: lines.count)
        view.needsLayout = true
    }

    /// Replaces the whole text, for a file that changed on disk.
    func replaceAll(with text: String) {
        let selection = textView.selectedRange()
        storage.replaceCharacters(
            in: NSRange(location: 0, length: storage.length),
            with: NSAttributedString(
                string: text, attributes: CodeTextView.attributes(font: EditorSettings.shared.font, tabWidth: textView.tabWidth)))
        textView.setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
    }

    func closePanels() {
        completions.hide()
        hover.hide()
        signatures.hide()
    }

    // MARK: Places

    func position(_ location: Int) -> Position {
        let line = lines.line(at: location)
        return Position(line: line, character: location - lines.start(ofLine: line))
    }

    func location(_ position: Position) -> Int {
        lines.location(line: position.line, column: position.character, length: storage.length)
    }

    func range(_ range: PositionRange) -> NSRange {
        let start = location(range.start)
        return NSRange(location: start, length: max(0, location(range.end) - start))
    }

    /// The name at a position, or an empty text.
    func name(at position: Position) -> String {
        let text = textView.string as NSString, location = location(position)
        func isPart(_ index: Int) -> Bool {
            guard index >= 0, index < text.length, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            return scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "_" || scalar == "$"
        }
        var start = location, end = location
        while isPart(start - 1) { start -= 1 }
        while isPart(end) { end += 1 }
        return text.substring(with: NSRange(location: start, length: end - start))
    }

    // MARK: Edits made by commands

    /// Replaces some text as one step for undo.
    func replace(_ range: NSRange, with text: String, cursor: Int) {
        guard textView.shouldChangeText(in: range, replacementString: text) else { return }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: textView.typingAttributes))
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: range.location + cursor, length: 0))
    }

    /// Makes several edits, which all refer to the text as it is now, as one
    /// step for undo. The cursor stays beside the same text.
    func apply(_ edits: [Edit]) {
        let changes = edits.enumerated().map { (range: range($1.range), text: $1.newText, index: $0) }
            .filter { $0.range.length > 0 || !$0.text.isEmpty }
            .sorted { ($0.range.location, $0.index) < ($1.range.location, $1.index) }
        guard !changes.isEmpty, textView.shouldChangeText(
            inRanges: changes.map { NSValue(range: $0.range) }, replacementStrings: changes.map(\.text)) else { return }
        var cursor = textView.selectedRange().location
        for change in changes where NSMaxRange(change.range) <= textView.selectedRange().location {
            cursor += change.text.utf16.count - change.range.length
        }
        storage.beginEditing()
        for change in changes.reversed() {
            storage.replaceCharacters(in: change.range, with: NSAttributedString(string: change.text, attributes: textView.typingAttributes))
        }
        storage.endEditing()
        textView.didChangeText()
        textView.setSelectedRange(NSRange(location: min(max(0, cursor), storage.length), length: 0))
    }

    // MARK: Problems

    func problemsDidChange() {
        textView.needsDisplay = true
        view.marksDidChange()
    }

    /// Keeps problems beside their text until the servers answer again.
    private func moveProblems(for edit: TextEdit) {
        guard let document, !document.problems.isEmpty else { return }
        let end = NSMaxRange(edit.range), delta = edit.replacement.utf16.count - edit.range.length
        for index in document.problems.indices {
            var range = document.problems[index].range
            if range.location >= end { range.location += delta }
            else if NSMaxRange(range) > edit.range.location { range.length = max(0, range.length + delta) }
            document.problems[index].range = range
        }
    }

    // MARK: Delegates

    func undoManager(for view: NSTextView) -> UndoManager? { document?.undoManager }

    func textViewDidChangeSelection(_ notification: Notification) {
        textView.needsDisplay = true
        view.gutter.needsDisplay = true
        let location = textView.selectedRange().location
        unfold(at: location)
        updateBlame()
        let line = lines.line(at: location)
        let cursor = Document.Cursor(line: line + 1, column: location - lines.start(ofLine: line) + 1)
        if document?.cursor != cursor { document?.cursor = cursor }
    }

    /// Watches the storage rather than the text view, so undo, find and
    /// replace, and changes from disk are all seen the same way.
    func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange, changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        let edit = TextEdit(
            range: NSRange(location: editedRange.location, length: editedRange.length - delta),
            replacement: (textStorage.string as NSString).substring(with: editedRange))
        if original != nil {
            noteOwnChange(edit, in: textStorage, range: editedRange)
            if !isSyncing { original?.adopt(edit, from: self) }
            return
        }
        // Servers need the places from before the edit.
        if let document, let intelligence = document.intelligence {
            let end = NSMaxRange(edit.range)
            intelligence.didEdit(document, Edit(range: PositionRange(start: position(edit.range.location), end: position(end)), newText: edit.replacement))
        }
        moveProblems(for: edit)
        noteOwnChange(edit, in: textStorage, range: editedRange)
        for mirror in document?.mirrors ?? [] { mirror.take(edit) }
        if startTask != nil || highlighter != nil { pendingEdits.append(edit) }
        setNeedsHighlighting()
        document?.textDidChange(length: textStorage.length)
    }

    /// What every view of the text does after it changes.
    private func noteOwnChange(_ edit: TextEdit, in textStorage: NSTextStorage, range editedRange: NSRange) {
        revision += 1
        moveFolds(for: edit)
        hover.hide()
        let lineCount = lines.count
        lines.apply(edit)
        if lines.count != lineCount { view.updateGutterWidth(lineCount: lines.count) }
        let changedLines = (textStorage.string as NSString).lineRange(for: editedRange)
        view.makeRoom(forColumns: Self.longestLine(in: (textStorage.string as NSString).substring(with: changedLines)))
        view.marksDidChange()
    }

    // MARK: Highlighting

    func startHighlighting(_ language: SourceLanguage) {
        let text = text
        pendingEdits = []
        startTask = Task { [weak self] in
            let highlighter = await Highlighter(language: language, text: text)
            guard let self, !Task.isCancelled else { return }
            self.highlighter = highlighter
            startTask = nil
            setNeedsHighlighting()
        }
    }

    func languageDidChange(to language: SourceLanguage?) {
        startTask?.cancel()
        startTask = nil
        highlighter = nil
        textView.rules.language = language
        storage.addAttribute(
            .foregroundColor, value: SyntaxTheme.text, range: NSRange(location: 0, length: storage.length))
        if let language, storage.length <= Document.maxHighlightedBytes { startHighlighting(language) }
    }

    /// Colors what's visible, soon. Any number of calls lead to one update at
    /// a time, and results for text that has changed since are dropped.
    private func setNeedsHighlighting() {
        // A mirror is colored by the editor it copies.
        if let original { return original.setNeedsHighlighting() }
        needsHighlighting = true
        guard highlightTask == nil, let highlighter else { return }
        highlightTask = Task { [weak self] in
            while let self, needsHighlighting, self.highlighter === highlighter {
                needsHighlighting = false
                let edits = pendingEdits
                pendingEdits = []
                await highlighter.apply(edits)
                // Each view may be looking somewhere else.
                for shown in [self] + (document?.mirrors ?? []) {
                    let range = shown.visibleRange
                    let tokens = await highlighter.tokens(in: range)
                    guard pendingEdits.isEmpty, self.highlighter === highlighter else { break }
                    for editor in [self] + (document?.mirrors ?? []) { editor.paint(tokens, in: range) }
                    LaunchTiming.mark("colors")
                }
            }
            self?.highlightTask = nil
            // A new language may have started meanwhile.
            if let self, needsHighlighting, self.highlighter != nil { setNeedsHighlighting() }
        }
    }

    /// The text on screen, with some extra above and below for scrolling.
    private var visibleRange: NSRange {
        guard let manager = textView.textLayoutManager,
              let visible = manager.textViewportLayoutController.viewportRange
        else { return NSRange(location: 0, length: min(storage.length, 8000)) }
        let margin = 3000
        let start = manager.offset(from: manager.documentRange.location, to: visible.location)
        let end = manager.offset(from: manager.documentRange.location, to: visible.endLocation)
        // Whole lines, so nothing is cut in half.
        let first = lines.start(ofLine: lines.line(at: max(0, start - margin)))
        let last = min(storage.length, end + margin)
        return NSRange(location: first, length: max(0, last - first))
    }

    /// Sets only the colors that differ, because every change makes the text
    /// view lay out that piece again.
    private func paint(_ tokens: [Token], in range: NSRange) {
        var changes: [(NSRange, NSColor)] = []
        func want(_ color: NSColor, in range: NSRange) {
            storage.enumerateAttribute(.foregroundColor, in: range) { value, piece, _ in
                if value as? NSColor !== color { changes.append((piece, color)) }
            }
        }
        var position = range.location
        for token in tokens {
            if token.range.location > position {
                want(SyntaxTheme.text, in: NSRange(location: position, length: token.range.location - position))
            }
            want(SyntaxTheme.color(for: token.kind), in: token.range)
            position = NSMaxRange(token.range)
        }
        if position < NSMaxRange(range) {
            want(SyntaxTheme.text, in: NSRange(location: position, length: NSMaxRange(range) - position))
        }
        guard !changes.isEmpty else { return }
        storage.beginEditing()
        for (range, color) in changes { storage.addAttribute(.foregroundColor, value: color, range: range) }
        storage.endEditing()
    }
}
