import AppKit
import Syntax

/// The editor for one document: the text view, the line numbers and the
/// highlighting. It lives as long as the tab, so the cursor, scroll position
/// and undo history survive switching tabs.
final class CodeEditor: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
    let view: CodeEditorView
    let textView: CodeTextView
    private(set) var lines: LineIndex

    private weak var document: Document?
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
        storage.setAttributedString(NSAttributedString(
            string: text, attributes: CodeTextView.attributes(font: EditorSettings.shared.font)))
        textView.typingAttributes = CodeTextView.attributes(font: EditorSettings.shared.font)
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.delegate = self
        storage.delegate = self
        view.gutter.editor = self
        view.onScroll = { [weak self] in self?.setNeedsHighlighting() }
        view.onLayout = { [weak self] in self?.reveal() }
        view.updateGutterWidth(lineCount: lines.count)
        view.makeRoom(forColumns: Self.longestLine(in: text))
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

    /// Text to scroll to once the view has a size.
    private var rangeToReveal: NSRange?

    func show(_ range: NSRange) {
        let range = NSIntersectionRange(range, NSRange(location: 0, length: storage.length))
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
        let attributes = CodeTextView.attributes(font: font)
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
                string: text, attributes: CodeTextView.attributes(font: EditorSettings.shared.font)))
        textView.setSelectedRange(NSRange(location: min(selection.location, storage.length), length: 0))
    }

    // MARK: Delegates

    func undoManager(for view: NSTextView) -> UndoManager? { document?.undoManager }

    func textViewDidChangeSelection(_ notification: Notification) {
        textView.needsDisplay = true
        view.gutter.needsDisplay = true
        let location = textView.selectedRange().location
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
        let lineCount = lines.count
        lines.apply(edit)
        if lines.count != lineCount { view.updateGutterWidth(lineCount: lines.count) }
        let changedLines = (textStorage.string as NSString).lineRange(for: editedRange)
        view.makeRoom(forColumns: Self.longestLine(in: (textStorage.string as NSString).substring(with: changedLines)))
        view.gutter.needsDisplay = true
        if startTask != nil || highlighter != nil { pendingEdits.append(edit) }
        setNeedsHighlighting()
        document?.textDidChange(length: textStorage.length)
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
        needsHighlighting = true
        guard highlightTask == nil, let highlighter else { return }
        highlightTask = Task { [weak self] in
            while let self, needsHighlighting, self.highlighter === highlighter {
                needsHighlighting = false
                let edits = pendingEdits
                pendingEdits = []
                await highlighter.apply(edits)
                let range = visibleRange
                let tokens = await highlighter.tokens(in: range)
                if pendingEdits.isEmpty, self.highlighter === highlighter { paint(tokens, in: range) }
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
