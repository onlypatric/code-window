import AppKit
import LanguageClient
import SwiftUI
import Syntax

/// Shows what's under the pointer: problems, types and documentation.
final class HoverController {
    private unowned let editor: CodeEditor
    private let panel = FloatingPanel()
    private var task: Task<Void, Never>?
    /// The text the shown information is about.
    private var shownRange: NSRange?

    init(editor: CodeEditor) { self.editor = editor }

    func hide() {
        task?.cancel()
        shownRange = nil
        panel.hide()
    }

    /// Called with the character under the pointer, or nil if there's none.
    func pointerMoved(to location: Int?) {
        guard let location else { return hideUnlessPointerIsInPanel() }
        if let shownRange, NSLocationInRange(location, shownRange) { return }
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await self?.show(at: location)
        }
        if shownRange != nil { hideUnlessPointerIsInPanel() }
    }

    private func hideUnlessPointerIsInPanel() {
        task?.cancel()
        guard panel.isVisible else { return }
        // Time to move into the panel, to read or select there.
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            while panel.isVisible, panel.frame.insetBy(dx: -6, dy: -6).contains(NSEvent.mouseLocation) {
                try? await Task.sleep(for: .milliseconds(150))
                if Task.isCancelled { return }
            }
            hide()
        }
    }

    func show(at location: Int) async {
        guard let document = editor.document, !editor.completions.isVisible else { return }
        let problems = document.problems.filter { NSLocationInRange(location, $0.range) || $0.range.location == location }
        let hover = await document.intelligence?.hover(document, at: editor.position(location))
        guard !Task.isCancelled else { return }
        let text = hover?.contents.text ?? ""
        guard !problems.isEmpty || !text.isEmpty else { return hide() }
        let range = hover?.range.map { editor.range($0) } ?? problems.first?.range ?? NSRange(location: location, length: 1)
        guard let place = editor.textView.rect(of: range.location) else { return }
        shownRange = range
        let blocks = await MarkdownText.blocks(text)
        guard !Task.isCancelled else { return }
        panel.show(HoverView(problems: problems, blocks: blocks), at: place, in: editor.textView, prefersAbove: true)
    }
}

private struct HoverView: View {
    let problems: [Problem]
    let blocks: [MarkdownText.Block]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(problems) { problem in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        ProblemIcon(severity: problem.severity)
                        Text(verbatim: problem.message)
                        Text(verbatim: problem.source).foregroundStyle(.tertiary)
                    }
                }
                if !problems.isEmpty, !blocks.isEmpty { Divider() }
                ForEach(blocks) { block in Text(block.text) }
            }
            .font(.system(size: 12))
            .textSelection(.enabled)
            .frame(maxWidth: 540, alignment: .leading)
            .padding(10)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 280)
        .fixedSize(horizontal: true, vertical: true)
    }
}

struct ProblemIcon: View {
    let severity: Problem.Severity

    var body: some View {
        switch severity {
        case .error: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).accessibilityLabel("Error")
        case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityLabel("Warning")
        case .suggestion: Image(systemName: "lightbulb.fill").foregroundStyle(.green).accessibilityLabel("Suggestion")
        case .hint: Image(systemName: "info.circle").foregroundStyle(.secondary).accessibilityLabel("Hint")
        }
    }
}

/// The small part of Markdown that servers use, with highlighted code.
enum MarkdownText {
    struct Block: Identifiable, Equatable {
        let id: Int
        let text: AttributedString
    }

    private enum Piece { case code(String, language: String), prose(String) }

    static func blocks(_ markdown: String) async -> [Block] {
        var blocks: [Block] = []
        for piece in pieces(markdown) {
            let text: AttributedString
            switch piece {
            case .code(let code, let language): text = await highlighted(code, language: language)
            case .prose(let prose):
                text = (try? AttributedString(markdown: prose, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(prose)
            }
            if !text.characters.isEmpty { blocks.append(Block(id: blocks.count, text: text)) }
        }
        return blocks
    }

    /// Only the words, for a line or two under the completions.
    static func plain(_ markdown: String) -> String {
        pieces(markdown).map { piece in
            switch piece {
            case .code(let code, _): code
            case .prose(let prose):
                (try? AttributedString(markdown: prose, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    .map { String($0.characters) } ?? prose
            }
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func pieces(_ markdown: String) -> [Piece] {
        var pieces: [Piece] = [], prose: [Substring] = [], code: [Substring]?, language = ""
        func finishProse() {
            // Pictures would show up as long lines of data.
            let text = prose.filter { !$0.contains("](data:") && $0 != "---" }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { pieces.append(.prose(text)) }
            prose = []
        }
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("```") {
                if let lines = code {
                    pieces.append(.code(lines.joined(separator: "\n"), language: language))
                    code = nil
                } else {
                    finishProse()
                    code = []
                    language = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                }
            } else if code != nil { code?.append(line) } else { prose.append(line) }
        }
        if let code { prose += code }
        finishProse()
        return pieces
    }

    private static func highlighted(_ code: String, language: String) async -> AttributedString {
        let text = NSMutableAttributedString(string: code, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular), .foregroundColor: SyntaxTheme.text,
        ])
        let known: SourceLanguage? = switch language {
        case "typescript", "ts", "tsx", "typescriptreact": .tsx
        case "javascript", "js": .javascript
        case "python", "py": .python
        default: SourceLanguage(rawValue: language)
        }
        if let known, let highlighter = await Highlighter(language: known, text: code) {
            for token in await highlighter.tokens(in: NSRange(location: 0, length: text.length)) {
                text.addAttribute(.foregroundColor, value: SyntaxTheme.color(for: token.kind), range: token.range)
            }
        }
        return (try? AttributedString(text, including: \.appKit)) ?? AttributedString(code)
    }
}
