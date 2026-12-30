import AppKit
import LanguageClient
import Observation
import SwiftUI
import Syntax
import Workspace

/// The list of completions while typing.
final class CompletionController {
    private unowned let editor: CodeEditor
    private let panel = FloatingPanel()
    private let list = CompletionListModel()
    private var all = CompletionList()
    /// Where the word being completed starts.
    private var start = 0
    private var task: Task<Void, Never>?
    private var detailTask: Task<Void, Never>?

    init(editor: CodeEditor) {
        self.editor = editor
        list.onChoose = { [weak self] in self?.accept($0) }
    }

    var isVisible: Bool { panel.isVisible }

    private var textView: CodeTextView { editor.textView }
    private var caret: Int { textView.selectedRange().location }

    // MARK: Following the typing

    /// Called after something was typed by hand.
    func didType(_ text: String) {
        if completeModelfile() || completeClass() { return }
        guard let document = editor.document, let intelligence = document.intelligence, text.count == 1, let character = text.first else { return hide() }
        if character.isWordCharacter {
            // Digits don't start a name.
            let word = wordStart(before: caret)
            if isVisible, word == start || caret > start, !all.isIncomplete { update() } else if !firstIsDigit(word) { ask(trigger: nil) } else { hide() }
        } else if intelligence.completionTriggers(for: document).contains(character), !character.isWhitespace, character != "*" {
            hide()
            ask(trigger: character)
        } else {
            hide()
        }
    }

    func didDelete() {
        guard isVisible else { return }
        if completeModelfile() || completeClass() { return }
        if caret <= start && wordStart(before: caret) == caret { hide() } else if all.isIncomplete { ask(trigger: nil) } else { update() }
    }

    /// In a list of classes, Tailwind's are offered in place of the server's.
    private func completeClass() -> Bool {
        guard let document = editor.document, let classes = document.window?.tailwind(for: document)?.classes, !classes.isEmpty,
              [.html, .tsx, .javascript, .typescript].contains(document.language) else { return false }
        let text = textView.string as NSString
        let line = text.lineRange(for: NSRange(location: caret, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: caret - line.location))
        guard let offset = TailwindClasses.classStart(in: before) else { return false }
        start = line.location + offset
        let typed = text.substring(with: NSRange(location: start, length: caret - start))
        let found = typed.isEmpty ? [] : TailwindClasses.matches(typed, in: classes)
        task?.cancel()
        guard !found.isEmpty, found != [typed] else {
            hide()
            return true
        }
        all = CompletionList()
        list.items = found.map { CompletionItem(label: $0, kind: 14) }
        list.selection = 0
        list.typed = typed
        list.detail = nil
        guard let place = textView.rect(of: start) else { hide(); return true }
        panel.show(CompletionListView(model: list), at: place, in: textView)
        return true
    }

    /// Control-Space.
    func show() {
        if !completeModelfile(isByHand: true) { ask(trigger: nil, isByHand: true) }
    }

    /// Instructions, parameters and roles, from the editor itself.
    private func completeModelfile(isByHand: Bool = false) -> Bool {
        guard editor.document?.language == .modelfile else { return false }
        InstalledModels.shared.refreshIfOld()
        let found = Modelfile.completions(in: textView.string, at: caret, models: InstalledModels.shared.names)
        start = found.start
        let typed = (textView.string as NSString).substring(with: NSRange(location: start, length: caret - start))
        task?.cancel()
        // Only when asked for, on an empty word.
        // Right after an instruction that takes a known value, the list is worth seeing.
        let before = (textView.string as NSString).substring(to: start)
        let invites = before.hasSuffix(" ") && ["FROM", "PARAMETER", "MESSAGE"].contains(
            before.split(whereSeparator: \.isNewline).last?.trimmingCharacters(in: .whitespaces).uppercased() ?? "")
        guard !found.items.isEmpty, found.items.map(\.text) != [typed], !typed.isEmpty || isByHand || invites,
              let place = textView.rect(of: start) else {
            hide()
            return true
        }
        all = CompletionList()
        list.items = found.items.map { CompletionItem(label: $0.text, kind: 14, detail: $0.detail, snippet: $0.text) }
        list.selection = 0
        list.typed = typed
        list.detail = nil
        panel.show(CompletionListView(model: list), at: place, in: textView)
        return true
    }

    func hide() {
        task?.cancel()
        detailTask?.cancel()
        panel.hide()
        all = CompletionList()
        list.items = []
    }

    private func wordStart(before position: Int) -> Int {
        let text = textView.string as NSString
        var start = position
        while start > 0, let scalar = Unicode.Scalar(text.character(at: start - 1)), Character(scalar).isWordCharacter { start -= 1 }
        return start
    }

    private func firstIsDigit(_ position: Int) -> Bool {
        let text = textView.string as NSString
        return position < text.length && (48...57).contains(text.character(at: position))
    }

    private func ask(trigger: Character?, isByHand: Bool = false) {
        guard let document = editor.document, let intelligence = document.intelligence else { return }
        task?.cancel()
        let position = editor.position(caret), asked = caret
        task = Task { [weak self] in
            let answered = await intelligence.completions(document, at: position, trigger: trigger)
            guard let self, !Task.isCancelled else { return }
            let typed = (textView.string as NSString).substring(with: NSRange(location: wordStart(before: asked), length: asked - wordStart(before: asked)))
            let snippets = document.window?.snippets(for: document.language).filter { !typed.isEmpty && $0.prefix.hasPrefix(typed) } ?? []
            var found = answered ?? CompletionList()
            found.items += snippets.map { CompletionItem(label: $0.prefix, kind: 15, detail: $0.name, snippet: $0.body) }
            guard !found.items.isEmpty else { return }
            // The person may have typed on, or moved away.
            guard caret >= asked, wordStart(before: caret) <= asked else { return hide() }
            all = found
            start = found.items.first?.textEdit?.target.map { editor.location($0.start) } ?? wordStart(before: asked)
            update(isByHand: isByHand)
        }
    }

    private func update(isByHand: Bool = false) {
        guard caret >= start, textView.window != nil else { return hide() }
        let typed = (textView.string as NSString).substring(with: NSRange(location: start, length: caret - start))
        let items = CompletionFilter.rank(all.items, typed: typed)
        // Nothing left to complete.
        if items.isEmpty || (items.count == 1 && items[0].insertion.text == typed && !isByHand) {
            panel.hide()
            return
        }
        list.items = items
        list.selection = 0
        list.typed = typed
        list.detail = nil
        guard let place = textView.rect(of: start) else { return hide() }
        panel.show(CompletionListView(model: list), at: place, in: textView)
        loadDetail()
    }

    /// The signature and description of the selected one, after a moment.
    private func loadDetail() {
        detailTask?.cancel()
        guard let document = editor.document, let item = list.selected, item.raw != .null else { return }
        detailTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let full = await document.intelligence?.resolve(item, in: document),
                  let self, !Task.isCancelled, list.selected?.label == item.label, isVisible else { return }
            let detail = CompletionDetail(full)
            guard detail != list.detail else { return }
            list.detail = detail
            if let place = textView.rect(of: start) { panel.show(CompletionListView(model: list), at: place, in: textView) }
        }
    }

    // MARK: Keys

    /// Returns true if the list used the key.
    func handle(_ selector: Selector) -> Bool {
        guard isVisible else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): move(8)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): move(-8)
        case #selector(NSResponder.cancelOperation(_:)): hide()
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            guard let item = list.selected else { return false }
            // The whole word is there already: Return means a new line.
            if selector == #selector(NSResponder.insertNewline(_:)), item.insertion.text == list.typed { hide(); return false }
            accept(item)
        default: return false
        }
        return true
    }

    private func move(_ offset: Int) {
        list.selection = min(max(list.selection + offset, 0), list.items.count - 1)
        loadDetail()
    }

    private func accept(_ item: CompletionItem) {
        guard let document = editor.document else { return }
        let from = item.textEdit?.target.map { editor.location($0.start) } ?? start
        let (text, cursor) = item.insertion
        hide()
        editor.replace(NSRange(location: from, length: max(0, caret - from)), with: text, cursor: cursor)

        // Then whatever else it needs, usually an import at the top.
        let revision = editor.revision
        Task {
            var edits = item.additionalTextEdits
            if edits == nil, item.raw != .null { edits = await document.intelligence?.resolve(item, in: document)?.additionalTextEdits }
            guard let edits, !edits.isEmpty else { return }
            // The import's place refers to the text before the completion, which
            // only changed further down.
            if editor.revision == revision || edits.allSatisfy({ editor.location($0.range.end) <= from }) { editor.apply(edits) }
        }
    }
}

private extension Character {
    var isWordCharacter: Bool { isLetter || isNumber || self == "_" || self == "$" }
}

/// What's known about the selected completion.
struct CompletionDetail: Equatable {
    var signature: String?
    var documentation: String?

    init?(_ item: CompletionItem) {
        signature = item.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        documentation = item.documentation.map { MarkdownText.plain($0.text) }
        if signature?.isEmpty == true { signature = nil }
        if documentation?.isEmpty == true { documentation = nil }
        if signature == nil, documentation == nil { return nil }
    }
}

@Observable
final class CompletionListModel {
    var items: [CompletionItem] = []
    var selection = 0
    var typed = ""
    var detail: CompletionDetail?
    @ObservationIgnored var onChoose: ((CompletionItem) -> Void)?

    var selected: CompletionItem? { items.indices.contains(selection) ? items[selection] : nil }
}

private struct CompletionListView: View {
    let model: CompletionListModel
    private static let rowHeight: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(model.items.enumerated()), id: \.offset) { index, item in
                            CompletionRow(item: item, isSelected: index == model.selection)
                                .frame(height: Self.rowHeight)
                                .id(index)
                                .onTapGesture { model.onChoose?(item) }
                        }
                    }
                }
                .frame(height: CGFloat(min(model.items.count, 9)) * Self.rowHeight)
                .onChange(of: model.selection) { _, new in proxy.scrollTo(new) }
            }
            .padding(4)
            if let detail = model.detail {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    if let signature = detail.signature {
                        Text(verbatim: signature).font(.system(size: 11, design: .monospaced)).lineLimit(3)
                    }
                    if let documentation = detail.documentation {
                        Text(verbatim: documentation).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
        }
        .frame(width: 440)
    }
}

private struct CompletionRow: View {
    let item: CompletionItem
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 7) {
            SymbolIcon(completionKind: item.kind)
            Text(verbatim: item.label)
                .strikethrough(item.tags?.contains(1) == true)
                .layoutPriority(1)
            if let detail = item.labelDetails?.detail { Text(verbatim: detail).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            Text(verbatim: item.labelDetails?.description ?? "")
                .foregroundStyle(.secondary)
                .truncationMode(.head)
        }
        .font(.system(size: 12, design: .monospaced))
        .lineLimit(1)
        .padding(.horizontal, 6)
        .frame(maxHeight: .infinity)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.35)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
        .contentShape(.rect)
    }
}

/// A letter in a colored square for the kind of a symbol, as in Xcode.
struct SymbolIcon: View {
    private let letter: String
    private let color: Color

    /// Numbers from the protocol's list of completion kinds.
    init(completionKind kind: Int?) {
        (letter, color) = switch kind {
        case 2, 3, 4: ("f", .blue)
        case 5, 10: ("p", .teal)
        case 6: ("v", .teal)
        case 7, 22: ("C", .purple)
        case 8, 25: ("T", .purple)
        case 9, 17, 18, 19: ("M", .orange)
        case 13, 20: ("E", .orange)
        case 21, 12: ("c", .teal)
        case 14: ("k", .pink)
        default: ("·", .gray)
        }
    }

    /// Numbers from the protocol's list of symbol kinds, which differ.
    init(symbolKind kind: Int) {
        (letter, color) = switch kind {
        case 6, 9, 12: ("f", .blue)
        case 7, 8: ("p", .teal)
        case 13: ("v", .teal)
        case 14: ("c", .teal)
        case 5, 23: ("C", .purple)
        case 11, 26: ("T", .purple)
        case 10, 22: ("E", .orange)
        case 1, 2, 3, 4: ("M", .orange)
        default: ("·", .gray)
        }
    }

    var body: some View {
        Text(verbatim: letter)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 15, height: 15)
            .background(color.gradient, in: .rect(cornerRadius: 4))
            .accessibilityHidden(true)
    }
}

/// The models Ollama has on this Mac, for completing `FROM`.
final class InstalledModels {
    static let shared = InstalledModels()

    private(set) var names: [String] = []
    private var asked: ContinuousClock.Instant?

    /// Asks Ollama again if it was a while ago. The answer is for next time.
    func refreshIfOld() {
        if let asked, asked.duration(to: .now) < .seconds(30) { return }
        asked = .now
        Task {
            if let found = try? await ModelClient(server: .ollama).models() { names = found.map(\.name) }
        }
    }
}
