import AppKit
import Syntax

/// A text view for code: plain text, no automatic corrections, and typing
/// commands that know about indentation, brackets and comments.
///
/// It uses TextKit 2, which lays out only what's visible. Never read its
/// `layoutManager`: that switches it to TextKit 1 for good.
final class CodeTextView: NSTextView {
    var rules = EditingRules(language: nil, indentUnit: "    ", lineEnding: "\n")

    static func attributes(font: NSFont) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = 4 * (" " as NSString).size(withAttributes: [.font: font]).width
        return [.font: font, .foregroundColor: SyntaxTheme.text, .paragraphStyle: paragraph]
    }

    func setUp() {
        isRichText = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        writingToolsBehavior = .none
        inlinePredictionType = .no

        drawsBackground = true
        backgroundColor = SyntaxTheme.background
        insertionPointColor = .controlAccentColor
        textContainerInset = NSSize(width: 0, height: 6)

        // Long lines scroll sideways instead of wrapping. `CodeEditorView`
        // sets the width: letting the text view work it out makes TextKit 2
        // measure every following line after each key press.
        let huge = CGFloat.greatestFiniteMagnitude
        maxSize = NSSize(width: huge, height: huge)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = []
        textContainer?.widthTracksTextView = true
        setAccessibilityLabel(String(localized: "Code"))
    }

    // MARK: Current line

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard selectedRange().length == 0, let line = currentLineFrame else { return }
        SyntaxTheme.currentLine.setFill()
        NSRect(x: rect.minX, y: line.minY, width: rect.width, height: line.height).intersection(rect).fill()
    }

    private var currentLineFrame: NSRect? {
        guard let manager = textLayoutManager else { return nil }
        let start = manager.documentRange.location
        let position = selectedRange().location
        let length = manager.offset(from: start, to: manager.documentRange.endLocation)
        // The empty line after a final line break is part of the line above.
        let isLastEmptyLine = position == length && position > 0
            && (string as NSString).character(at: position - 1) == 10
        guard let location = manager.location(start, offsetBy: position == length ? max(0, position - 1) : position),
              let fragment = manager.textLayoutFragment(for: location),
              let line = isLastEmptyLine ? fragment.textLineFragments.last : fragment.textLineFragments.first
        else { return nil }
        return line.typographicBounds.offsetBy(
            dx: 0, dy: fragment.layoutFragmentFrame.minY + textContainerOrigin.y)
    }

    /// Where the line with some position is.
    func frame(of position: Int) -> NSRect? {
        guard let manager = textLayoutManager,
              let location = manager.location(manager.documentRange.location, offsetBy: position) else { return nil }
        manager.ensureLayout(for: NSTextRange(location: location))
        return manager.textLayoutFragment(for: location)?.layoutFragmentFrame
    }

    // MARK: Typing

    private var contents: NSString { string as NSString }

    /// Makes a change as one step for undo.
    private func perform(_ change: TypingChange?) -> Bool {
        guard let change, isEditable else { return false }
        if change.edit.range.length > 0 || !change.edit.replacement.isEmpty {
            guard shouldChangeText(in: change.edit.range, replacementString: change.edit.replacement) else { return true }
            textStorage?.replaceCharacters(in: change.edit.range, with: NSAttributedString(
                string: change.edit.replacement, attributes: typingAttributes))
            didChangeText()
        }
        setSelectedRange(change.selection)
        scrollRangeToVisible(change.selection)
        return true
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // Leave accents and other languages' input methods alone.
        if !hasMarkedText(), replacementRange.location == NSNotFound, let typed = string as? String,
           perform(rules.typing(typed, in: contents, selection: selectedRange())) { return }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func insertNewline(_ sender: Any?) {
        breakUndoCoalescing()
        _ = perform(rules.newline(in: contents, selection: selectedRange()))
    }

    override func insertTab(_ sender: Any?) {
        _ = perform(rules.indent(in: contents, selection: selectedRange()))
    }

    override func insertBacktab(_ sender: Any?) {
        _ = perform(rules.outdent(in: contents, selection: selectedRange()))
    }

    override func deleteBackward(_ sender: Any?) {
        if !hasMarkedText(), perform(rules.deleteBackward(in: contents, selection: selectedRange())) { return }
        super.deleteBackward(sender)
    }

    func toggleComment() {
        if !perform(rules.toggleComment(in: contents, selection: selectedRange())) { NSSound.beep() }
    }
}
