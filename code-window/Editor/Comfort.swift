import AppKit
import GitClient
import LanguageClient
import SwiftUI
import Syntax
import Workspace

// MARK: Folding

/// The lines folded away in one view. The text stays; TextKit is told to leave
/// those paragraphs out.
final class Folds: NSObject, @MainActor NSTextContentStorageDelegate {
    /// Where each folded block's first line starts.
    var headers: Set<Int> = []
    /// What's hidden, worked out from the headers.
    var hidden: [NSRange] = []

    func textContentManager(
        _ manager: NSTextContentManager, shouldEnumerate element: NSTextElement,
        options: NSTextContentManager.EnumerationOptions = []
    ) -> Bool {
        guard !hidden.isEmpty, let start = element.elementRange?.location else { return true }
        let location = manager.offset(from: manager.documentRange.location, to: start)
        // Asked about every paragraph, so not one range after another.
        var low = 0, high = hidden.count
        while low < high {
            let middle = (low + high) / 2
            if NSMaxRange(hidden[middle]) <= location { low = middle + 1 } else { high = middle }
        }
        return low == hidden.count || location < hidden[low].location
    }
}

extension CodeEditor {
    /// Columns before the text of a line, or nil if it's blank.
    func indent(ofLine line: Int) -> Int? {
        let text = textView.characters
        var index = lines.start(ofLine: line), columns = 0
        while index < text.length {
            switch text.character(at: index) {
            case 32: columns += 1
            case 9: columns += textView.tabWidth - columns % textView.tabWidth
            case 10, 13: return nil
            default: return columns
            }
            index += 1
        }
        return nil
    }

    func foldEnd(ofLine line: Int) -> Int? {
        Folding.end(of: line, count: lines.count, indent: indent(ofLine:))
    }

    /// The line that ends after the last one, or the end of the text.
    private func end(ofLine line: Int) -> Int {
        line + 1 < lines.count ? lines.start(ofLine: line + 1) : textView.characters.length
    }

    func isFolded(line: Int) -> Bool { folds.headers.contains(lines.start(ofLine: line)) }

    func toggleFold(line: Int) {
        let start = lines.start(ofLine: line)
        if folds.headers.remove(start) == nil {
            guard foldEnd(ofLine: line) != nil else { return NSSound.beep() }
            folds.headers.insert(start)
            // The cursor can't stay in what goes away.
            let cursor = textView.selectedRange().location
            if cursor >= end(ofLine: line), let last = foldEnd(ofLine: line), cursor < end(ofLine: last) {
                textView.setSelectedRange(NSRange(location: max(start, end(ofLine: line) - 1), length: 0))
            }
        }
        applyFolds()
    }

    /// Folds or unfolds the block around the cursor.
    func fold(_ isFolded: Bool) {
        let line = lines.line(at: textView.selectedRange().location)
        let candidates = [line] + Folding.enclosing(line, count: lines.count, indent: indent(ofLine:)).reversed()
        guard let target = candidates.first(where: { foldEnd(ofLine: $0) != nil && self.isFolded(line: $0) != isFolded }) else { return NSSound.beep() }
        toggleFold(line: target)
    }

    /// Every block that isn't inside another, or all of them opened again.
    func foldAll(_ isFolded: Bool) {
        folds.headers = []
        if isFolded {
            var line = 0
            while line < lines.count {
                if let last = foldEnd(ofLine: line) {
                    folds.headers.insert(lines.start(ofLine: line))
                    line = last + 1
                } else {
                    line += 1
                }
            }
            textView.setSelectedRange(NSRange(location: 0, length: 0))
        }
        applyFolds()
    }

    func applyFolds() {
        let hidden = folds.headers.sorted().compactMap { start -> NSRange? in
            let line = lines.line(at: start)
            guard let last = foldEnd(ofLine: line) else { return nil }
            let from = end(ofLine: line)
            return NSRange(location: from, length: end(ofLine: last) - from)
        }
        guard hidden != folds.hidden else { return view.marksDidChange() }
        folds.hidden = hidden
        if let manager = textView.textLayoutManager {
            manager.invalidateLayout(for: manager.documentRange)
            manager.textViewportLayoutController.layoutViewport()
        }
        textView.sizeToFit()
        textView.needsDisplay = true
        view.marksDidChange()
        view.needsLayout = true
    }

    /// Keeps folds on their lines as text changes, and opens one that's edited.
    func moveFolds(for edit: TextEdit) {
        guard !folds.headers.isEmpty else { return }
        let end = NSMaxRange(edit.range), delta = edit.replacement.utf16.count - edit.range.length
        for block in folds.hidden where edit.range.location < NSMaxRange(block) && end > block.location - 1 {
            folds.headers.remove(lines.start(ofLine: max(0, lines.line(at: block.location) - 1)))
        }
        folds.headers = Set(folds.headers.map { $0 >= end ? $0 + delta : $0 })
        folds.hidden = []
        // Once the change is in.
        Task { [weak self] in self?.applyFolds() }
    }

    /// Opens whatever hides a place, such as a search result.
    func unfold(at location: Int) {
        let hiding = folds.hidden.filter { NSLocationInRange(location, $0) }
        guard !hiding.isEmpty else { return }
        for block in hiding { folds.headers.remove(lines.start(ofLine: max(0, lines.line(at: block.location) - 1))) }
        applyFolds()
    }

    // MARK: Blame

    /// Who wrote the line the cursor is on, once it has rested there.
    func updateBlame() {
        blameTask?.cancel()
        let line = lines.line(at: textView.selectedRange().location)
        if blame?.line != line, blame != nil { blame = nil; textView.needsDisplay = true }
        guard preferences.blame == true, let document, let git = document.window?.git else { return }
        blameTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            let found = await git.blame(document.url, line: line, contents: text)
            guard !Task.isCancelled else { return }
            blame = found.map { (line, "\($0.author), \($0.date.formatted(.relative(presentation: .named))) · \($0.summary)") }
            textView.needsDisplay = true
        }
    }

    // MARK: Change blocks

    /// What a changed line was before, with ways to take it back or stage it.
    func showChange(atLine line: Int, from place: NSRect, in anchor: NSView) {
        guard let document, let committed = document.committed else { return }
        let text = text
        guard let block = ChangeBlock.between(committed, and: text).first(where: { $0.touches(line) }) else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: ChangeView(block: block, revert: { [weak self, weak popover] in
            popover?.close()
            guard let self, self.text == text else { return NSSound.beep() }
            revert(block)
        }, stage: document.window?.git?.reviewBase != nil ? nil : { [weak popover, weak document] in
            popover?.close()
            guard let document, let git = document.window?.git else { return }
            git.stage(block, of: document.url, committed: committed)
        }))
        popover.show(relativeTo: place, of: anchor, preferredEdge: .maxX)
    }

    /// Puts back what a run of lines was before.
    func revert(_ block: ChangeBlock) {
        let start = block.newStart < lines.count ? lines.start(ofLine: block.newStart) : textView.characters.length
        let length = block.new.reduce(0) { $0 + $1.utf16.count }
        replace(NSRange(location: start, length: length), with: block.old.joined(), cursor: 0)
    }

    // MARK: Snippets

    /// Tab after a snippet's prefix writes the snippet.
    func expandSnippet() -> Bool {
        let cursor = textView.selectedRange().location
        guard textView.selectedRange().length == 0, textView.isEditable, let window = document?.window else { return false }
        let text = textView.characters
        let line = text.lineRange(for: NSRange(location: cursor, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: cursor - line.location))
        let word = String(before.reversed().prefix { !$0.isWhitespace && !"()[]{}\"'`;,".contains($0) }.reversed())
        guard !word.isEmpty, let snippet = window.snippets(for: document?.language).first(where: { $0.prefix == word }) else { return false }
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let body = snippet.body.replacingOccurrences(of: "\t", with: textView.rules.indentUnit).replacingOccurrences(of: "\n", with: textView.rules.lineEnding + indent)
        let plain = Snippet.plain(body)
        replace(NSRange(location: cursor - word.utf16.count, length: word.utf16.count), with: plain.text, cursor: plain.cursor)
        return true
    }
}

private struct ChangeView: View {
    let block: ChangeBlock
    let revert: () -> Void
    /// Nil while comparing with an older commit, which can't be staged against.
    let stage: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 0) {
                    lines(block.old, color: .red, mark: "−")
                    lines(block.new, color: .green, mark: "+")
                }
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
            }
            .frame(width: 520, height: min(240, CGFloat(block.old.count + block.new.count) * 16 + 8))
            HStack {
                Spacer()
                Button("Revert", action: revert)
                if let stage { Button("Stage", action: stage) }
            }
            .controlSize(.small)
        }
        .padding(10)
    }

    private func lines(_ lines: [String], color: Color, mark: String) -> some View {
        ForEach(Array(lines.prefix(200).enumerated()), id: \.offset) { _, line in
            Text(verbatim: mark + " " + line.trimmingCharacters(in: .newlines))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color.opacity(0.15))
        }
    }
}

// MARK: Sticky scroll

/// The first lines of the blocks you've scrolled inside of, kept at the top.
final class StickyView: NSView {
    weak var editor: CodeEditor?
    private var shown: [Int] = []
    var gutterWidth: CGFloat = 40

    override var isFlipped: Bool { true }

    private var rowHeight: CGFloat { ceil(EditorSettings.shared.fontSize * 1.45) }

    /// Works out which lines to show and how tall to be.
    func update() {
        var headers: [Int] = []
        if let editor, editor.preferences.stickyScroll == true, editor.document?.language != .markdown,
           let manager = editor.textView.textLayoutManager {
            let visible = editor.textView.visibleRect
            if visible.minY > rowHeight {
                // The first line below what would be covered.
                for _ in 0..<2 {
                    let y = visible.minY + CGFloat(headers.count) * rowHeight + 2 - editor.textView.textContainerOrigin.y
                    guard let fragment = manager.textLayoutFragment(for: NSPoint(x: 0, y: y)) else { break }
                    let location = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
                    headers = Array(Folding.enclosing(editor.lines.line(at: location), count: editor.lines.count, indent: editor.indent(ofLine:)).suffix(4))
                }
            }
        }
        shown = headers
        isHidden = headers.isEmpty
        setFrameSize(NSSize(width: frame.width, height: CGFloat(headers.count) * rowHeight + 1))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let storage = editor.textView.textStorage else { return }
        SyntaxTheme.background.setFill()
        bounds.fill()
        let text = editor.textView.characters
        let x = gutterWidth + 5 - editor.textView.visibleRect.minX
        for (row, line) in shown.enumerated() where line < editor.lines.count {
            var range = text.lineRange(for: NSRange(location: editor.lines.start(ofLine: line), length: 0))
            while range.length > 0, [10, 13].contains(text.character(at: NSMaxRange(range) - 1)) { range.length -= 1 }
            range.length = min(range.length, 400)
            let y = CGFloat(row) * rowHeight
            NSGraphicsContext.saveGraphicsState()
            NSRect(x: gutterWidth, y: y, width: bounds.width - gutterWidth, height: rowHeight).clip()
            storage.attributedSubstring(from: range).draw(at: NSPoint(x: x, y: y + 1))
            NSGraphicsContext.restoreGraphicsState()
            let number = String(line + 1) as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: GutterView.font, .foregroundColor: NSColor.tertiaryLabelColor]
            number.draw(at: NSPoint(x: gutterWidth - GutterView.padding - number.size(withAttributes: attributes).width, y: y + 2), withAttributes: attributes)
        }
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    override func mouseDown(with event: NSEvent) {
        let row = Int(convert(event.locationInWindow, from: nil).y / rowHeight)
        guard let editor, shown.indices.contains(row) else { return }
        editor.show(NSRange(location: editor.lines.start(ofLine: shown[row]), length: 0))
    }
}

// MARK: Guides and blame

extension CodeTextView {
    /// Thin lines down each level of indentation.
    func drawIndentGuides() {
        guard let editor, editor.preferences.indentGuides == true, editor.document?.language != .markdown,
              let manager = textLayoutManager, let viewport = manager.textViewportLayoutController.viewportRange else { return }
        let unit = rules.indentUnit == "\t" ? tabWidth : max(1, rules.indentUnit.count)
        let width = (" " as NSString).size(withAttributes: [.font: EditorSettings.shared.font]).width
        NSColor.separatorColor.withAlphaComponent(0.5).setFill()
        manager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard manager.textContentManager?.offset(from: viewport.endLocation, to: fragment.rangeInElement.location) ?? 1 <= 0 else { return false }
            let location = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
            var line = editor.lines.line(at: location)
            var columns = editor.indent(ofLine: line)
            // A blank line continues the block around it.
            if columns == nil {
                let end = min(editor.lines.count, line + 50)
                while columns == nil, line + 1 < end { line += 1; columns = editor.indent(ofLine: line) }
            }
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: 0, dy: textContainerOrigin.y)
            for column in stride(from: unit, to: columns ?? 0, by: unit) {
                let x = textContainerOrigin.x + 5 + CGFloat(column) * width
                NSRect(x: x, y: frame.minY, width: 1, height: frame.height).fill()
            }
            return true
        }
    }

    func drawBlame() {
        guard let editor, let blame = editor.blame, selectedRange().length == 0, blame.line < editor.lines.count else { return }
        // A problem's message has the place first.
        if editor.document?.problems.contains(where: { $0.severity != .hint && editor.lines.line(at: $0.range.location) == blame.line }) == true { return }
        let text = contents
        var end = NSMaxRange(text.lineRange(for: NSRange(location: editor.lines.start(ofLine: blame.line), length: 0)))
        while end > 0, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        guard let place = rect(of: end) else { return }
        let message = String(blame.text.prefix(120)) as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: EditorSettings.shared.fontSize - 1.5), .foregroundColor: NSColor.tertiaryLabelColor]
        message.draw(at: NSPoint(x: place.maxX + 40, y: place.midY - message.size(withAttributes: attributes).height / 2), withAttributes: attributes)
    }
}
