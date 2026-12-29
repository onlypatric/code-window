import AppKit
import SwiftUI
import Syntax

extension CodeTextView {
    private var language: SourceLanguage? { editor?.document?.language }

    // MARK: Tags

    /// What must change in the other tag when the selection is replaced inside
    /// a tag's name. Call the result after the replacement is made.
    func linkedTag(replacing selection: NSRange, with typed: String) -> (() -> Void)? {
        guard [.html, .tsx, .javascript].contains(language), extraCursors.isEmpty, !hasMarkedText(),
              TagPair.isName(typed), let match = TagPair.match(in: string, at: selection.location),
              NSMaxRange(selection) <= NSMaxRange(match.name) else { return nil }
        return { [weak self] in
            guard let self else { return }
            let delta = typed.utf16.count - selection.length
            let name = contents.substring(with: NSRange(location: match.name.location, length: match.name.length + delta))
            var partner = match.partner
            if partner.location > match.name.location { partner.location += delta }
            let caret = selectedRange()
            guard shouldChangeText(in: partner, replacementString: name) else { return }
            textStorage?.replaceCharacters(in: partner, with: NSAttributedString(string: name, attributes: typingAttributes))
            didChangeText()
            // A partner before the cursor moves it.
            let moved = partner.location < caret.location ? name.utf16.count - partner.length : 0
            setSelectedRange(NSRange(location: caret.location + moved, length: caret.length))
        }
    }

    // MARK: Abbreviations

    /// Tab after `ul>li*3` writes the elements.
    func expandAbbreviation() -> Bool {
        guard let language, [.html, .tsx, .javascript].contains(language), isEditable, extraCursors.isEmpty,
              selectedRange().length == 0 else { return false }
        let cursor = selectedRange().location
        let line = contents.lineRange(for: NSRange(location: cursor, length: 0))
        let before = contents.substring(with: NSRange(location: line.location, length: cursor - line.location))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        guard let abbreviation = Emmet.abbreviation(endingLine: before),
              let expansion = Emmet.expand(abbreviation, jsx: language != .html, indent: indent, unit: rules.indentUnit) else { return false }
        let range = NSRange(location: cursor - abbreviation.utf16.count, length: abbreviation.utf16.count)
        guard shouldChangeText(in: range, replacementString: expansion.text) else { return false }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: expansion.text, attributes: typingAttributes))
        didChangeText()
        setSelectedRange(NSRange(location: range.location + expansion.cursor, length: 0))
        return true
    }

    // MARK: Colors

    private var showsColors: Bool {
        [.css, .html, .tsx, .javascript, .typescript, .json].contains(language)
    }

    /// The colors written in the lines on screen.
    private func visibleColors() -> [ColorLiteral] {
        guard showsColors, let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return [] }
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        let lines = contents.lineRange(for: NSRange(location: start, length: max(0, min(end, contents.length) - start)))
        // A minified file would take too long.
        guard lines.length < 100_000 else { return [] }
        return ColorLiteral.find(in: contents.substring(with: lines)).map {
            var found = $0
            found.range.location += lines.location
            return found
        }
    }

    /// A bar of each color under its text. Clicking it opens the picker.
    func drawColors() {
        drawClassColors()
        for literal in visibleColors() {
            guard let bar = colorBar(literal.range) else { continue }
            NSColor(literal.color).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    /// A bar under each Tailwind class that names a color.
    private func drawClassColors() {
        guard let document = editor?.document, let tailwind = document.window?.tailwind(for: document), !tailwind.colors.isEmpty,
              let layout = textLayoutManager, let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return }
        let start = content.offset(from: content.documentRange.location, to: viewport.location)
        let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
        let lines = contents.lineRange(for: NSRange(location: start, length: max(0, min(end, contents.length) - start)))
        guard lines.length < 100_000 else { return }
        let text = contents.substring(with: lines)
        for word in text.split(whereSeparator: { " \n\t\"'`".contains($0) }) where word.contains("-") {
            guard let name = TailwindClasses.colorName(of: word, among: tailwind.names), let color = tailwind.colors[name] else { continue }
            let range = NSRange(word.startIndex..<word.endIndex, in: text)
            guard let bar = colorBar(NSRange(location: lines.location + range.location, length: range.length)) else { continue }
            NSColor(color).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }
    }

    private func colorBar(_ range: NSRange) -> NSRect? {
        guard let frame = frames(of: range).first else { return nil }
        return NSRect(x: frame.minX, y: frame.maxY - 3.5, width: frame.width, height: 3.5)
    }

    /// The color whose bar is under a point.
    func colorBar(at point: NSPoint) -> ColorLiteral? {
        visibleColors().first { colorBar($0.range)?.insetBy(dx: 0, dy: -2).contains(point) == true }
    }

    func color(at location: Int) -> ColorLiteral? {
        visibleColors().first { location >= $0.range.location && location <= NSMaxRange($0.range) }
    }

    func editColor(_ literal: ColorLiteral) {
        guard isEditable, let frame = frames(of: literal.range).first else { return }
        var range = literal.range
        var written = contents.substring(with: range)
        var others: [ColorLiteral.RGBA] = []
        for other in ColorLiteral.find(in: string) where !others.contains(other.color) && others.count < 24 { others.append(other.color) }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: ColorPickerView(
            color: literal.color, format: literal.format, others: others
        ) { [weak self] color, format in
            // Stops if the text was changed some other way.
            guard let self, NSMaxRange(range) <= contents.length, contents.substring(with: range) == written else { return }
            let text = ColorLiteral.write(color, as: format)
            guard text != written, shouldChangeText(in: range, replacementString: text) else { return }
            textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
            didChangeText()
            range.length = text.utf16.count
            written = text
        })
        popover.show(relativeTo: frame, of: self, preferredEdge: .maxY)
    }
}

extension NSColor {
    convenience init(_ color: ColorLiteral.RGBA) {
        self.init(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
}

extension Color {
    init(_ color: ColorLiteral.RGBA) {
        self.init(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
    }
}
