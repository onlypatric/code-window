import AppKit
import Syntax

/// Several cursors at once. The text view's own selection is one of them, the
/// latest; the others are kept and drawn here.
extension CodeTextView {
    private var allCursors: [NSRange] {
        (extraCursors + [selectedRange()]).sorted { $0.location < $1.location }
    }

    /// Sets every cursor, with one of them as the view's own.
    private func place(_ cursors: [NSRange], primary: Int) {
        guard !cursors.isEmpty else { return }
        var others = cursors
        let own = others.remove(at: min(max(0, primary), others.count - 1))
        isPlacingCursors = true
        setSelectedRange(own)
        isPlacingCursors = false
        // Cursors that have met become one.
        extraCursors = others.reduce(into: []) { kept, range in
            if range != own, !kept.contains(range) { kept.append(range) }
        }
        needsDisplay = true
    }

    /// Makes a change at every cursor, as one step for undo.
    func changeAtCursors(_ change: (NSRange) -> TypingChange) {
        guard isEditable else { return }
        let cursors = allCursors
        let primary = cursors.firstIndex(of: selectedRange()) ?? 0
        let (edits, selections) = MultiCursor.combine(cursors.map(change))
        isPlacingCursors = true
        defer { isPlacingCursors = false }
        if !edits.isEmpty {
            guard shouldChangeText(inRanges: edits.map { NSValue(range: $0.range) }, replacementStrings: edits.map(\.replacement))
            else { return }
            textStorage?.beginEditing()
            for edit in edits.reversed() {
                textStorage?.replaceCharacters(
                    in: edit.range, with: NSAttributedString(string: edit.replacement, attributes: typingAttributes))
            }
            textStorage?.endEditing()
            didChangeText()
        }
        place(selections, primary: primary)
        scrollRangeToVisible(selectedRange())
    }

    // MARK: Adding cursors

    /// Command-D: selects the name at the cursor, then each next place it is.
    func selectNextOccurrence() {
        let text = contents, selection = selectedRange()
        if selection.length == 0 {
            guard extraCursors.isEmpty, let word = MultiCursor.word(in: text, at: selection.location) else { return NSSound.beep() }
            matchesWholeWords = true
            return setSelectedRange(word)
        }
        if extraCursors.isEmpty, !MultiCursor.isWholeWord(selection, in: text) { matchesWholeWords = false }
        let selected = allCursors
        guard let next = MultiCursor.next(in: text, after: selection, selected: selected, wholeWords: matchesWholeWords)
        else { return NSSound.beep() }
        place(selected + [next], primary: selected.count)
        scrollRangeToVisible(next)
    }

    func selectAllOccurrences() {
        let text = contents
        var selection = selectedRange()
        var wholeWords = false
        if selection.length == 0 {
            guard let word = MultiCursor.word(in: text, at: selection.location) else { return NSSound.beep() }
            selection = word
            wholeWords = true
        }
        let found = MultiCursor.occurrences(
            of: text.substring(with: selection), in: text, within: NSRange(location: 0, length: text.length), wholeWords: wholeWords)
        guard !found.isEmpty else { return NSSound.beep() }
        // The one on screen stays the view's own, so nothing scrolls away.
        place(found, primary: found.firstIndex { NSIntersectionRange($0, selection).length > 0 } ?? 0)
    }

    func addCursor(above: Bool) {
        let cursors = allCursors
        guard let edge = above ? cursors.first : cursors.last else { return }
        let new = MultiCursor.moving(
            NSRange(location: edge.location, length: 0), above ? .up : .down, in: contents, selecting: false)
        guard !cursors.contains(new) else { return }
        place(cursors + [new], primary: cursors.count)
        scrollRangeToVisible(new)
    }

    /// Option-click adds a cursor there, or takes away the one that is.
    func toggleCursor(at location: Int) {
        var cursors = allCursors
        if let index = cursors.firstIndex(where: { $0.location <= location && location <= NSMaxRange($0) }) {
            if cursors.count > 1 { cursors.remove(at: index) }
        } else {
            cursors.append(NSRange(location: location, length: 0))
        }
        place(cursors, primary: cursors.count - 1)
    }

    // MARK: Keys

    /// Handles a key command at every cursor. Returns false for one that only
    /// makes sense for a single cursor, after dropping the others.
    func performAtCursors(_ selector: Selector) -> Bool {
        guard !extraCursors.isEmpty else { return false }
        let text = contents
        let movements: [Selector: (MultiCursor.Movement, Bool)] = [
            #selector(moveLeft(_:)): (.left, false), #selector(moveRight(_:)): (.right, false),
            #selector(moveUp(_:)): (.up, false), #selector(moveDown(_:)): (.down, false),
            #selector(moveWordLeft(_:)): (.wordLeft, false), #selector(moveWordRight(_:)): (.wordRight, false),
            #selector(moveToLeftEndOfLine(_:)): (.lineStart, false), #selector(moveToRightEndOfLine(_:)): (.lineEnd, false),
            #selector(moveToBeginningOfLine(_:)): (.lineStart, false), #selector(moveToEndOfLine(_:)): (.lineEnd, false),
            #selector(moveLeftAndModifySelection(_:)): (.left, true), #selector(moveRightAndModifySelection(_:)): (.right, true),
            #selector(moveWordLeftAndModifySelection(_:)): (.wordLeft, true), #selector(moveWordRightAndModifySelection(_:)): (.wordRight, true),
            #selector(moveToLeftEndOfLineAndModifySelection(_:)): (.lineStart, true),
            #selector(moveToRightEndOfLineAndModifySelection(_:)): (.lineEnd, true),
        ]
        if let (movement, selecting) = movements[selector] {
            let cursors = allCursors
            let primary = cursors.firstIndex(of: selectedRange()) ?? 0
            place(cursors.map { MultiCursor.moving($0, movement, in: text, selecting: selecting) }, primary: primary)
            scrollRangeToVisible(selectedRange())
            return true
        }
        breakUndoCoalescing()
        switch selector {
        case #selector(deleteBackward(_:)):
            changeAtCursors { rules.deleteBackward(in: text, selection: $0) ?? MultiCursor.deleting($0, in: text, forward: false) }
        case #selector(deleteForward(_:)):
            changeAtCursors { MultiCursor.deleting($0, in: text, forward: true) }
        case #selector(insertNewline(_:)):
            changeAtCursors { rules.newline(in: text, selection: $0) }
        case #selector(insertTab(_:)):
            changeAtCursors { rules.indent(in: text, selection: $0) }
        case #selector(cancelOperation(_:)), #selector(complete(_:)):
            extraCursors = []
            needsDisplay = true
        default:
            extraCursors = []
            needsDisplay = true
            return false
        }
        return true
    }

    // MARK: Drawing

    func drawCursors() {
        let length = string.utf16.count
        for range in extraCursors where NSMaxRange(range) <= length {
            if range.length > 0 {
                NSColor.selectedTextBackgroundColor.setFill()
                for frame in frames(of: range) { frame.fill() }
            } else if let frame = rect(of: range.location) {
                NSColor.controlAccentColor.setFill()
                NSRect(x: frame.minX - 1, y: frame.minY, width: 2, height: frame.height).fill()
            }
        }
    }

    /// Marks the bracket that goes with the one at the cursor, and the other
    /// places the selected name appears.
    func drawMatches() {
        guard extraCursors.isEmpty else { return }
        let text = contents, selection = selectedRange()
        if selection.length == 0 {
            guard rules.language != nil, rules.language != .markdown,
                  let (first, second) = MultiCursor.matchingBrackets(in: text, at: selection.location)
            else { return }
            NSColor.secondaryLabelColor.setStroke()
            for frame in [first, second].flatMap({ frames(of: NSRange(location: $0, length: 1)) }) {
                NSBezierPath(roundedRect: frame.insetBy(dx: -0.5, dy: 0.5), xRadius: 3, yRadius: 3).stroke()
            }
        } else if selection.length <= 100, MultiCursor.isWholeWord(selection, in: text),
                  let manager = textLayoutManager, let visible = manager.textViewportLayoutController.viewportRange {
            let start = manager.offset(from: manager.documentRange.location, to: visible.location)
            let end = min(text.length, manager.offset(from: manager.documentRange.location, to: visible.endLocation))
            let onScreen = NSRange(location: start, length: max(0, end - start))
            NSColor.quaternaryLabelColor.setFill()
            for match in MultiCursor.occurrences(of: text.substring(with: selection), in: text, within: onScreen, wholeWords: true, limit: 200)
            where match != selection {
                for frame in frames(of: match) { NSBezierPath(roundedRect: frame, xRadius: 3, yRadius: 3).fill() }
            }
        }
    }

    // MARK: Clipboard

    /// Copies what every cursor has selected, one to a line. Returns false
    /// with a single cursor.
    func copyAtCursors() -> Bool {
        guard !extraCursors.isEmpty else { return false }
        let text = contents
        let parts = allCursors.filter { $0.length > 0 }.map { text.substring(with: $0) }
        guard !parts.isEmpty else { return true }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(parts.joined(separator: rules.lineEnding), forType: .string)
        return true
    }

    /// Pastes a line at each cursor if there are as many of both, or else
    /// everything at each.
    func pasteAtCursors() -> Bool {
        guard !extraCursors.isEmpty else { return false }
        guard let pasted = NSPasteboard.general.string(forType: .string) else { return true }
        let cursors = allCursors
        let lines = pasted.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        changeAtCursors { cursor in
            let index = cursors.firstIndex(of: cursor) ?? 0
            return MultiCursor.replacing(cursor, with: lines.count == cursors.count ? lines[index] : pasted)
        }
        return true
    }
}
