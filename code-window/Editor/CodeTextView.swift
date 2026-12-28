import AppKit
import Syntax

/// A text view for code: plain text, no automatic corrections, and typing
/// commands that know about indentation, brackets and comments.
///
/// It uses TextKit 2, which lays out only what's visible. Never read its
/// `layoutManager`: that switches it to TextKit 1 for good.
final class CodeTextView: NSTextView {
    weak var editor: CodeEditor?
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
        if selectedRange().length == 0, let line = currentLineFrame {
            SyntaxTheme.currentLine.setFill()
            NSRect(x: rect.minX, y: line.minY, width: rect.width, height: line.height).intersection(rect).fill()
        }
        drawProblems(in: rect)
        if let linkRange {
            NSColor.linkColor.setFill()
            for frame in frames(of: linkRange) { NSRect(x: frame.minX, y: frame.maxY - 1.5, width: frame.width, height: 1).fill() }
        }
    }

    // MARK: Problems

    private func drawProblems(in rect: NSRect) {
        guard let problems = editor?.document?.problems, !problems.isEmpty, let manager = textLayoutManager,
              let visible = manager.textViewportLayoutController.viewportRange else { return }
        let start = manager.offset(from: manager.documentRange.location, to: visible.location)
        let end = manager.offset(from: manager.documentRange.location, to: visible.endLocation)
        // Hints first, so errors end up on top.
        for problem in problems.sorted(by: { $0.severity.rawValue > $1.severity.rawValue })
        where problem.range.location <= end && NSMaxRange(problem.range) >= start {
            var range = NSIntersectionRange(problem.range, NSRange(location: start, length: end - start))
            // Something missing has no text of its own; mark what's beside it.
            if range.length == 0 { range = NSRange(location: max(0, min(problem.range.location, string.utf16.count - 1)), length: min(1, string.utf16.count)) }
            let color: NSColor = switch problem.severity {
            case .error: .systemRed
            case .warning: .systemYellow
            case .hint: .tertiaryLabelColor
            }
            color.setStroke()
            for frame in frames(of: range) where frame.intersects(rect) {
                let path = NSBezierPath()
                let y = frame.maxY - 1.5, width = max(frame.width, 6)
                path.move(to: NSPoint(x: frame.minX, y: y))
                if problem.severity == .hint {
                    path.setLineDash([1, 2.5], count: 2, phase: 0)
                    path.line(to: NSPoint(x: frame.minX + width, y: y))
                } else {
                    // A small wave, as spelling mistakes have.
                    var x = frame.minX, isUp = true
                    while x < frame.minX + width {
                        x += 2
                        path.line(to: NSPoint(x: min(x, frame.minX + width), y: y + (isUp ? -1.5 : 0.5)))
                        isUp.toggle()
                    }
                }
                path.lineWidth = 1.2
                path.stroke()
            }
        }
    }

    // MARK: Places

    /// Where some text is in this view, one frame per line.
    func frames(of range: NSRange) -> [NSRect] {
        guard let manager = textLayoutManager,
              let start = manager.location(manager.documentRange.location, offsetBy: range.location),
              let end = manager.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end) else { return [] }
        var frames: [NSRect] = []
        let origin = textContainerOrigin
        manager.enumerateTextSegments(in: textRange, type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
            frames.append(frame.offsetBy(dx: origin.x, dy: origin.y))
            return frames.count < 200
        }
        return frames
    }

    /// Where a character is, for placing a panel beside it.
    func rect(of location: Int) -> NSRect? {
        let length = string.utf16.count
        return frames(of: NSRange(location: min(max(0, location), length), length: 0)).first
    }

    /// The character under a point, or nil beside the text.
    private func character(at point: NSPoint) -> Int? {
        let length = string.utf16.count
        guard length > 0 else { return nil }
        var index = min(characterIndexForInsertion(at: point), length - 1)
        // It rounds to the nearest gap, which may be after the character.
        if let frame = frames(of: NSRange(location: index, length: 1)).first, frame.minX > point.x, index > 0 { index -= 1 }
        guard let frame = frames(of: NSRange(location: index, length: 1)).first,
              frame.insetBy(dx: -1, dy: 0).contains(point) else { return nil }
        return index
    }

    /// The name around a character.
    private func word(at index: Int) -> NSRange? {
        let text = contents
        func isPart(_ position: Int) -> Bool {
            guard position >= 0, position < text.length, let scalar = Unicode.Scalar(text.character(at: position)) else { return false }
            return scalar.properties.isAlphabetic || ("0"..."9").contains(scalar) || scalar == "_" || scalar == "$"
        }
        guard isPart(index) else { return nil }
        var start = index, end = index + 1
        while isPart(start - 1) { start -= 1 }
        while isPart(end) { end += 1 }
        return NSRange(location: start, length: end - start)
    }

    // MARK: Pointer

    /// The name that a click with Command would follow.
    private var linkRange: NSRange? {
        didSet {
            guard linkRange != oldValue else { return }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["hover"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: ["hover": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let index = character(at: convert(event.locationInWindow, from: nil))
        updateLink(at: index, flags: event.modifierFlags)
        editor?.hover.pointerMoved(to: index.flatMap { contents.character(at: $0) > 32 ? $0 : nil })
        if linkRange != nil { NSCursor.pointingHand.set() }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        linkRange = nil
        editor?.hover.pointerMoved(to: nil)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window else { return }
        updateLink(at: character(at: convert(window.mouseLocationOutsideOfEventStream, from: nil)), flags: event.modifierFlags)
    }

    private func updateLink(at index: Int?, flags: NSEvent.ModifierFlags) {
        let isLink = flags.intersection([.command, .option, .shift, .control]) == .command
        linkRange = isLink ? index.flatMap(word(at:)) : nil
    }

    override func mouseDown(with event: NSEvent) {
        editor?.closePanels()
        if event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command, event.clickCount == 1,
           let index = character(at: convert(event.locationInWindow, from: nil)), word(at: index) != nil {
            linkRange = nil
            setSelectedRange(NSRange(location: index, length: 0))
            editor?.document?.window?.goToDefinition()
            return
        }
        super.mouseDown(with: event)
    }

    override func resignFirstResponder() -> Bool {
        editor?.closePanels()
        return super.resignFirstResponder()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // The commands are about what was clicked, not where the cursor was.
        if let index = character(at: convert(event.locationInWindow, from: nil)), !NSLocationInRange(index, selectedRange()) {
            setSelectedRange(NSRange(location: index, length: 0))
        }
        let menu = NSMenu()
        if let document = editor?.document, document.intelligence?.canAnswer(document) == true, let model = document.window {
            menu.addItem(MenuAction.item(String(localized: "Go to Definition")) { model.goToDefinition() })
            menu.addItem(MenuAction.item(String(localized: "Find References")) { model.findReferences() })
            menu.addItem(MenuAction.item(String(localized: "Rename Symbol…")) { model.askToRename() })
            menu.addItem(MenuAction.item(String(localized: "Quick Fix…")) { model.showFixes() })
            menu.addItem(MenuAction.item(String(localized: "Format File")) { model.formatFile() })
            menu.addItem(.separator())
        }
        for (title, action) in [(String(localized: "Cut"), #selector(cut(_:))), (String(localized: "Copy"), #selector(copy(_:))), (String(localized: "Paste"), #selector(paste(_:)))] {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        return menu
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
        let typed = string as? String
        if hasMarkedText() || replacementRange.location != NSNotFound || typed == nil
            || !perform(rules.typing(typed ?? "", in: contents, selection: selectedRange())) {
            super.insertText(string, replacementRange: replacementRange)
        }
        if let typed, !hasMarkedText() { editor?.completions.didType(typed) }
    }

    override func doCommand(by selector: Selector) {
        if editor?.completions.handle(selector) == true { return }
        // Moving the cursor away ends the completion.
        if selector != #selector(deleteBackward(_:)) { editor?.completions.hide() }
        editor?.hover.hide()
        super.doCommand(by: selector)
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
        if hasMarkedText() || !perform(rules.deleteBackward(in: contents, selection: selectedRange())) { super.deleteBackward(sender) }
        editor?.completions.didDelete()
    }

    func toggleComment() {
        if !perform(rules.toggleComment(in: contents, selection: selectedRange())) { NSSound.beep() }
    }
}

/// Runs a closure for a menu item, which keeps it alive.
final class MenuAction: NSObject {
    private let handler: () -> Void

    private init(_ handler: @escaping () -> Void) { self.handler = handler }

    static func item(_ title: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(handler)
        let item = NSMenuItem(title: title, action: #selector(run), keyEquivalent: "")
        item.target = action
        // The target alone is only held weakly.
        item.representedObject = action
        return item
    }

    @objc private func run() { handler() }
}
