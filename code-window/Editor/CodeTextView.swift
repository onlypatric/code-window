import AppKit
import Syntax
import Workspace

/// A text view for code: plain text, no automatic corrections, and typing
/// commands that know about indentation, brackets and comments.
///
/// It uses TextKit 2, which lays out only what's visible. Never read its
/// `layoutManager`: that switches it to TextKit 1 for good.
final class CodeTextView: NSTextView {
    weak var editor: CodeEditor?
    var rules = EditingRules(language: nil, indentUnit: "    ", lineEnding: "\n")
    /// The cursors besides the view's own selection.
    var extraCursors: [NSRange] = []
    /// Set while the cursors move together, so they aren't dropped for it.
    var isPlacingCursors = false
    /// Whether Command-D looks for whole names, as after starting from one.
    var matchesWholeWords = false
    /// Columns a tab takes.
    var tabWidth = 4

    // A click or a command that moves the selection leaves just that one.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        if !isPlacingCursors, !extraCursors.isEmpty {
            extraCursors = []
            needsDisplay = true
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    }

    // Other changes to the text would leave the cursors in the wrong places.
    override func becomeFirstResponder() -> Bool {
        let did = super.becomeFirstResponder()
        if did, let editor { editor.document?.focus(editor) }
        return did
    }

    override func didChangeText() {
        if !isPlacingCursors { extraCursors = [] }
        super.didChangeText()
    }

    static func attributes(font: NSFont, tabWidth: Int = 4) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = CGFloat(tabWidth) * (" " as NSString).size(withAttributes: [.font: font]).width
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
        drawIndentGuides()
        drawMatches()
        drawColors()
        drawCursors()
        drawProblems(in: rect)
        drawProblemMessages()
        drawBlame()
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
            case .suggestion: .systemGreen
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

    /// What's wrong, written after the line it's on: the worst problem of each
    /// visible line, so nothing has to be pointed at to be read.
    private func drawProblemMessages() {
        guard let editor, let problems = editor.document?.problems, !problems.isEmpty, let manager = textLayoutManager,
              let visible = manager.textViewportLayoutController.viewportRange else { return }
        let start = manager.offset(from: manager.documentRange.location, to: visible.location)
        let end = manager.offset(from: manager.documentRange.location, to: visible.endLocation)
        let text = contents
        var lines: [Int: Problem] = [:]
        for problem in problems
        where problem.severity != .hint && problem.range.location >= start && problem.range.location <= min(end, text.length) {
            let line = editor.lines.line(at: problem.range.location)
            if lines[line].map({ problem.severity.rawValue < $0.severity.rawValue }) ?? true { lines[line] = problem }
        }
        let font = NSFont.systemFont(ofSize: EditorSettings.shared.fontSize - 1.5)
        for problem in lines.values {
            var lineEnd = NSMaxRange(text.lineRange(for: NSRange(location: problem.range.location, length: 0)))
            while lineEnd > 0, [10, 13].contains(text.character(at: lineEnd - 1)) { lineEnd -= 1 }
            guard let place = rect(of: lineEnd) else { continue }
            let color: NSColor = problem.severity == .error ? .systemRed : problem.severity == .warning ? .systemOrange : .systemGreen
            let message = String(problem.message.prefix { !$0.isNewline }.prefix(160)) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color.withAlphaComponent(0.8)]
            let size = message.size(withAttributes: attributes)
            message.draw(at: NSPoint(x: place.maxX + 32, y: place.midY - size.height / 2), withAttributes: attributes)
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
        if event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty, event.clickCount == 1,
           let literal = colorBar(at: convert(event.locationInWindow, from: nil)) {
            return editColor(literal)
        }
        // Option-click adds a cursor. Option-drag still selects a column.
        if event.modifierFlags.intersection([.command, .option, .shift, .control]) == .option, event.clickCount == 1,
           window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: .distantFuture, inMode: .eventTracking, dequeue: false)?.type == .leftMouseUp {
            return toggleCursor(at: characterIndexForInsertion(at: convert(event.locationInWindow, from: nil)))
        }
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

    // MARK: Dropped files

    /// The window, which opens what's dropped. Without this the text view
    /// would type the path into the file.
    var fileDrops: (() -> WindowModel?)?

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let urls = DroppedFiles.urls(on: sender.draggingPasteboard)
        guard !urls.isEmpty, let model = fileDrops?() else { return super.draggingEntered(sender) }
        model.filesDragged(urls, over: window)
        return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let urls = DroppedFiles.urls(on: sender.draggingPasteboard)
        guard !urls.isEmpty, let model = fileDrops?() else { return super.draggingUpdated(sender) }
        model.filesDragged(urls, over: window)
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        fileDrops?()?.filesDragEnded()
        super.draggingExited(sender)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        DroppedFiles.urls(on: sender.draggingPasteboard).isEmpty ? super.prepareForDragOperation(sender) : true
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = DroppedFiles.urls(on: sender.draggingPasteboard)
        guard !urls.isEmpty, let model = fileDrops?() else { return super.performDragOperation(sender) }
        model.filesDropped(urls, over: window)
        return true
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
        if let sender, !DroppedFiles.urls(on: sender.draggingPasteboard).isEmpty { return }
        super.concludeDragOperation(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        // The commands are about what was clicked, not where the cursor was.
        if let index = character(at: convert(event.locationInWindow, from: nil)), !NSLocationInRange(index, selectedRange()) {
            setSelectedRange(NSRange(location: index, length: 0))
        }
        let menu = NSMenu()
        if let document = editor?.document, let model = document.window {
            let clicked = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            let title: String? = switch model.previewTarget(in: document, at: clicked) {
            case .usage(let usage)?: String(localized: "Preview This <\(usage.name)>")
            case .component(let component)?: String(localized: "Preview This: \(component.name ?? document.name)")
            case .none: document.url.pathExtension.lowercased() == "html" ? String(localized: "Preview This Page")
                : model.isSchema(document) ? String(localized: "Preview This API") : nil
            }
            if let title {
                menu.addItem(MenuAction.item(title) { model.previewSelection(at: clicked) })
                menu.addItem(.separator())
            }
        }
        if let document = editor?.document, document.intelligence?.canAnswer(document) == true, let model = document.window {
            menu.addItem(MenuAction.item(String(localized: "Go to Definition")) { model.goToDefinition() })
            menu.addItem(MenuAction.item(String(localized: "Find References")) { model.findReferences() })
            menu.addItem(MenuAction.item(String(localized: "Rename Symbol…")) { model.askToRename() })
            menu.addItem(MenuAction.item(String(localized: "Quick Fix…")) { model.showFixes() })
            menu.addItem(MenuAction.item(String(localized: "Format File")) { model.formatFile() })
            menu.addItem(.separator())
        }
        if let model = editor?.document?.window {
            if let literal = color(at: selectedRange().location) {
                menu.addItem(MenuAction.item(String(localized: "Edit Color…")) { [weak self] in self?.editColor(literal) })
            }
            menu.addItem(MenuAction.item(String(localized: "Copy Path with Line Numbers")) { model.copyReference() })
            if let document = editor?.document, let editor {
                let line = editor.lines.line(at: selectedRange().location)
                let here = document.problems.filter { $0.severity != .hint && editor.lines.line(at: $0.range.location) == line }
                for problem in here {
                    for fix in problem.fixes {
                        menu.addItem(MenuAction.item(fix.title) { model.apply([fix], of: problem.revision, in: document) })
                    }
                }
                if !here.isEmpty {
                    menu.addItem(MenuAction.item(String(localized: "Copy Problem for Agents")) {
                        model.copyForAssistant(here.map { model.reportItem($0, in: document) })
                    })
                }
            }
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

    var contents: NSString { string as NSString }

    /// The text as it is stored, without a copy. It changes under you, so it's
    /// for looking things up while drawing or folding, not for keeping.
    var characters: NSString { textStorage?.mutableString ?? "" }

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
        if let typed, !extraCursors.isEmpty, !hasMarkedText(), replacementRange.location == NSNotFound {
            let text = contents
            return changeAtCursors { rules.typing(typed, in: text, selection: $0) ?? MultiCursor.replacing($0, with: typed) }
        }
        let linked = replacementRange.location == NSNotFound ? typed.flatMap { linkedTag(replacing: selectedRange(), with: $0) } : nil
        defer { linked?() }
        if hasMarkedText() || replacementRange.location != NSNotFound || typed == nil
            || !perform(rules.typing(typed ?? "", in: contents, selection: selectedRange())) {
            super.insertText(string, replacementRange: replacementRange)
        }
        if let typed, !hasMarkedText() {
            editor?.completions.didType(typed)
            editor?.signatures.didType(typed)
        }
    }

    override func doCommand(by selector: Selector) {
        if performAtCursors(selector) { return }
        if editor?.completions.handle(selector) == true { return }
        // Moving the cursor away ends the completion.
        if selector != #selector(deleteBackward(_:)) { editor?.completions.hide() }
        // Escape closes the parameters. Moving to another line does too.
        if selector == #selector(cancelOperation(_:)), editor?.signatures.isVisible == true {
            editor?.signatures.hide()
            return
        }
        if ![#selector(deleteBackward(_:)), #selector(moveLeft(_:)), #selector(moveRight(_:)), #selector(insertTab(_:))].contains(selector) {
            editor?.signatures.hide()
        }
        editor?.hover.hide()
        super.doCommand(by: selector)
    }

    override func insertNewline(_ sender: Any?) {
        breakUndoCoalescing()
        _ = perform(rules.newline(in: contents, selection: selectedRange()))
    }

    override func insertTab(_ sender: Any?) {
        if editor?.expandSnippet() == true || expandAbbreviation() { return }
        _ = perform(rules.indent(in: contents, selection: selectedRange()))
    }

    override func insertBacktab(_ sender: Any?) {
        _ = perform(rules.outdent(in: contents, selection: selectedRange()))
    }

    override func deleteBackward(_ sender: Any?) {
        let selection = selectedRange()
        let removed = selection.length > 0 ? selection : NSRange(location: max(0, selection.location - 1), length: min(1, selection.location))
        // Only when what goes is part of a name.
        let linked = removed.length > 0 && TagPair.isName(contents.substring(with: removed)) ? linkedTag(replacing: removed, with: "") : nil
        defer { linked?() }
        if hasMarkedText() || !perform(rules.deleteBackward(in: contents, selection: selectedRange())) { super.deleteBackward(sender) }
        editor?.completions.didDelete()
        editor?.signatures.didDelete()
    }

    func toggleComment() {
        if !perform(rules.toggleComment(in: contents, selection: selectedRange())) { NSSound.beep() }
    }

    // MARK: Lines

    // The menu has these too. Handling them here as well means they work
    // however up to date the menu is.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, let command = LineCommand(event) else { return super.performKeyEquivalent(with: event) }
        run(command)
        return true
    }

    override func keyDown(with event: NSEvent) {
        // A menu doesn't get an Option key alone while text is being typed.
        if !hasMarkedText(), event.modifierFlags.intersection([.command, .option, .control, .shift]) == .option,
           event.charactersIgnoringModifiers == "z", KeyBindings.shared.custom["Wrap Lines"] == nil {
            editor?.document?.window?.toggle(\.wrap)
        } else if !hasMarkedText(), let command = LineCommand(event) { run(command) } else { super.keyDown(with: event) }
    }

    func run(_ command: LineCommand) {
        editor?.closePanels()
        breakUndoCoalescing()
        switch command {
        case .nextOccurrence: return selectNextOccurrence()
        case .allOccurrences: return selectAllOccurrences()
        case .cursorAbove: return addCursor(above: true)
        case .cursorBelow: return addCursor(above: false)
        default: break
        }
        let text = contents, selection = selectedRange()
        let change: TypingChange? = switch command {
        case .moveUp: rules.moveLines(in: text, selection: selection, down: false)
        case .moveDown: rules.moveLines(in: text, selection: selection, down: true)
        case .copyUp: rules.duplicateLines(in: text, selection: selection, down: false)
        case .copyDown: rules.duplicateLines(in: text, selection: selection, down: true)
        case .delete: rules.deleteLines(in: text, selection: selection)
        case .insertBelow: rules.insertLine(in: text, selection: selection, above: false)
        case .insertAbove: rules.insertLine(in: text, selection: selection, above: true)
        case .join: rules.joinLines(in: text, selection: selection)
        case .indent: rules.indentLines(in: text, selection: selection)
        case .outdent: rules.outdent(in: text, selection: selection)
        case .sortLines, .upperCase, .lowerCase: rewrite(command, selection)
        // These only move cursors, and were done above.
        case .nextOccurrence, .allOccurrences, .cursorAbove, .cursorBelow: nil
        }
        if !perform(change) { NSSound.beep() }
        breakUndoCoalescing()
    }

    /// Sorts the selected lines, or changes the case of the selection or of
    /// the word at the cursor.
    private func rewrite(_ command: LineCommand, _ selection: NSRange) -> TypingChange? {
        var range = selection
        if command == .sortLines {
            guard range.length > 0 else { return nil }
            range = contents.lineRange(for: range)
        } else if range.length == 0 {
            range = selectionRange(forProposedRange: range, granularity: .selectByWord)
        }
        let text = contents.substring(with: range)
        let new: String
        switch command {
        case .upperCase: new = text.uppercased()
        case .lowerCase: new = text.lowercased()
        default:
            let ending = rules.lineEnding, ends = text.hasSuffix(ending)
            let lines = text.components(separatedBy: ending).dropLast(ends ? 1 : 0)
            new = lines.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.joined(separator: ending) + (ends ? ending : "")
        }
        return TypingChange(edit: TextEdit(range: range, replacement: new), selection: NSRange(location: range.location, length: new.utf16.count))
    }

    /// Marks copied text as whole lines, so pasting puts it above the cursor's.
    private static let linesType = NSPasteboard.PasteboardType("app.codewindow.lines")

    /// With nothing selected, Copy and Cut take the whole line.
    private func copyLine() {
        var line = contents.substring(with: contents.lineRange(for: selectedRange()))
        if !line.hasSuffix("\n"), !line.hasSuffix("\r\n") { line += rules.lineEnding }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(line, forType: .string)
        pasteboard.setString(line, forType: Self.linesType)
    }

    override func copy(_ sender: Any?) {
        if copyAtCursors() { return }
        if selectedRange().length == 0 { copyLine() } else { super.copy(sender) }
    }

    override func cut(_ sender: Any?) {
        if copyAtCursors() { return changeAtCursors { MultiCursor.replacing($0, with: "") } }
        guard selectedRange().length == 0 else { return super.cut(sender) }
        copyLine()
        run(.delete)
    }

    override func paste(_ sender: Any?) {
        if pasteAtCursors() { return }
        let pasteboard = NSPasteboard.general
        guard selectedRange().length == 0, pasteboard.string(forType: Self.linesType) != nil,
              let lines = pasteboard.string(forType: .string)
        else { return super.paste(sender) }
        let cursor = selectedRange().location
        let start = contents.lineRange(for: NSRange(location: cursor, length: 0)).location
        _ = perform(TypingChange(
            edit: TextEdit(range: NSRange(location: start, length: 0), replacement: lines),
            selection: NSRange(location: cursor + lines.utf16.count, length: 0)))
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(copy(_:)) { return true }
        if item.action == #selector(cut(_:)) { return isEditable }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: Home

    override func moveToLeftEndOfLine(_ sender: Any?) { goHome(selecting: false) }
    override func moveToBeginningOfLine(_ sender: Any?) { goHome(selecting: false) }
    override func moveToLeftEndOfLineAndModifySelection(_ sender: Any?) { goHome(selecting: true) }
    override func moveToBeginningOfLineAndModifySelection(_ sender: Any?) { goHome(selecting: true) }

    private func goHome(selecting: Bool) {
        let selection = selectedRange()
        let target = rules.home(in: contents, from: selection.location)
        let anchor = selecting ? NSMaxRange(selection) : target
        setSelectedRange(NSRange(location: min(target, anchor), length: abs(anchor - target)))
        scrollRangeToVisible(NSRange(location: target, length: 0))
    }
}

/// The commands that work on whole lines.
enum LineCommand {
    case moveUp, moveDown, copyUp, copyDown, delete, insertBelow, insertAbove, join, indent, outdent
    case sortLines, upperCase, lowerCase
    case nextOccurrence, allOccurrences, cursorAbove, cursorBelow

    /// The command for a key press, as in VS Code.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        switch (event.keyCode, flags) {
        case (126, .option): self = .moveUp
        case (125, .option): self = .moveDown
        case (126, [.option, .shift]): self = .copyUp
        case (125, [.option, .shift]): self = .copyDown
        case (36, .command): self = .insertBelow
        case (36, [.command, .shift]): self = .insertAbove
        case (126, [.command, .option]): self = .cursorAbove
        case (125, [.command, .option]): self = .cursorBelow
        case (_, .command) where key == "d": self = .nextOccurrence
        case (_, [.command, .shift]) where key == "l": self = .allOccurrences
        case (_, [.command, .shift]) where key == "k": self = .delete
        case (_, [.control, .shift]) where key == "j": self = .join
        default: return nil
        }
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
