import AppKit
import SwiftUI
import Workspace

/// Under the editor: a line to type Bash, Python or Node into, and the output.
struct RunPanel: View {
    let window: WindowModel
    @Bindable var model: RunModel
    @State private var heightAtDragStart: Double?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            header
            OutputView(text: model.failure ?? model.output) { window.open($0, from: model.script?.directory) }
            Divider()
            HStack(alignment: .top, spacing: 8) {
                Text(verbatim: model.isRunning ? "›" : model.language == .bash ? "$" : ">>>")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                CommandField(
                    text: $model.input, focusRequest: model.focusRequest,
                    onSubmit: { window.runTypedCode() },
                    onHistory: { model.recall(earlier: $0) },
                    onEscape: { window.closeRunPanel() })
                .overlay(alignment: .topLeading) {
                    if model.input.isEmpty {
                        Text(placeholder)
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(height: model.height)
        .background(Color(nsColor: SyntaxTheme.background))
        .overlay(alignment: .top) { resizeHandle }
    }

    private var placeholder: LocalizedStringKey {
        model.isRunning ? "Type input for the program, then Return" : "Return runs it, ⇧Return adds a line"
    }

    private var header: some View {
        HStack(spacing: 10) {
            Picker("Language", selection: $model.language) {
                ForEach(Script.Language.allCases, id: \.self) { Text(verbatim: $0.displayName) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            status
            Text(verbatim: model.script?.title ?? "")
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)

            if model.isRunning {
                Button("Stop", systemImage: "stop.fill") { model.stop() }
                    .help("Stop (⌃⌘.)")
            } else {
                Button("Run Again", systemImage: "arrow.clockwise") { model.runAgain() }
                    .help("Run Again")
                    .disabled(model.script == nil)
            }
            Button("Copy for Claude", systemImage: "doc.on.clipboard") {
                if let report = model.report { window.copy(report) }
            }
            .help("Copy the command and its output for Claude")
            .disabled(model.output.isEmpty)
            Button("Clear", systemImage: "trash") { model.clear() }
                .help("Clear Output")
                .disabled(model.output.isEmpty)
            Button("Close", systemImage: "xmark") { window.closeRunPanel() }
                .help("Close")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 32)
    }

    @ViewBuilder private var status: some View {
        if model.isRunning {
            ProgressView().controlSize(.mini)
        } else if let code = model.exitStatus {
            HStack(spacing: 4) {
                Image(systemName: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(code == 0 ? .green : .red)
                if code != 0 { Text("Exit \(code)") }
                if let duration = model.duration {
                    Text(duration, format: .units(allowed: [.seconds, .milliseconds], width: .narrow, maximumUnitCount: 1))
                        .foregroundStyle(.secondary)
                }
            }
        } else if model.failure != nil {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }

    /// The top edge drags the panel taller or shorter.
    private var resizeHandle: some View {
        Color.clear
            .frame(height: 7)
            .contentShape(.rect)
            .pointerStyle(.rowResize)
            .gesture(
                DragGesture(coordinateSpace: .global)
                    .onChanged { drag in
                        let start = heightAtDragStart ?? model.height
                        heightAtDragStart = start
                        model.height = min(max(start - drag.translation.height, 120), 700)
                    }
                    .onEnded { _ in heightAtDragStart = nil })
    }
}

/// What the program printed. Follows the end unless you scroll up.
private struct OutputView: NSViewRepresentable {
    let text: String
    /// Called for a click on something like `a.py:3`.
    let openReference: (FileReference) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(openReference) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var openReference: (FileReference) -> Void

        init(_ openReference: @escaping (FileReference) -> Void) { self.openReference = openReference }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at index: Int) -> Bool {
            guard let found = FileReference.find(in: textView.string).first(where: { NSLocationInRange(index, $0.range) })
            else { return false }
            openReference(found)
            return true
        }
    }

    /// Makes places in files clickable, from a position on.
    private static func addLinks(to storage: NSTextStorage, from start: Int) {
        let string = storage.string as NSString
        let line = string.lineRange(for: NSRange(location: min(start, string.length), length: 0)).location
        for reference in FileReference.find(in: string.substring(from: line)) {
            let range = NSRange(location: reference.range.location + line, length: reference.range.length)
            storage.addAttribute(.link, value: "reference", range: range)
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.drawsBackground = false
            textView.usesFindBar = true
            textView.textContainerInset = NSSize(width: 7, height: 4)
            textView.delegate = context.coordinator
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.openReference = openReference
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        let visible = scrollView.contentView.bounds
        let isAtEnd = visible.maxY >= textView.frame.height - 20
        let attributes: [NSAttributedString.Key: Any] = [.font: EditorSettings.shared.font, .foregroundColor: SyntaxTheme.text]
        // Output mostly grows, so only the new part is added.
        let old = textView.string
        if !old.isEmpty, text.hasPrefix(old) {
            textView.textStorage?.append(NSAttributedString(string: String(text.dropFirst(old.count)), attributes: attributes))
        } else {
            textView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        if let storage = textView.textStorage {
            Self.addLinks(to: storage, from: text.hasPrefix(old) ? (old as NSString).length : 0)
        }
        if isAtEnd { textView.scrollToEndOfDocument(nil) }
    }
}

/// A small code field. The system's text field would swap quotes and dashes.
private struct CommandField: NSViewRepresentable {
    @Binding var text: String
    let focusRequest: Int
    let onSubmit: () -> Void
    /// True for an earlier command.
    let onHistory: (Bool) -> Void
    let onEscape: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        if let textView = scrollView.documentView as? NSTextView {
            textView.delegate = context.coordinator
            textView.drawsBackground = false
            textView.isRichText = false
            textView.allowsUndo = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
            textView.setAccessibilityLabel(String(localized: "Command"))
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.field = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        textView.font = EditorSettings.shared.font
        textView.textColor = SyntaxTheme.text
        if textView.string != text {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        if context.coordinator.focused != focusRequest {
            context.coordinator.focused = focusRequest
            // Once it's in the window.
            Task { textView.window?.makeFirstResponder(textView) }
        }
    }

    /// Grows with the lines, up to five.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        let line = NSLayoutManager().defaultLineHeight(for: EditorSettings.shared.font)
        let lines = min(text.count(where: \.isNewline) + 1, 5)
        return CGSize(width: proposal.width ?? 200, height: (line * CGFloat(lines)).rounded(.up))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var field: CommandField
        var focused = 0

        init(_ field: CommandField) { self.field = field }

        func textDidChange(_ notification: Notification) {
            if let textView = notification.object as? NSTextView { field.text = textView.string }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let text = textView.string as NSString, caret = textView.selectedRange().location
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    field.onSubmit()
                }
            case #selector(NSResponder.moveUp(_:)) where !text.substring(to: caret).contains("\n"):
                field.onHistory(true)
            case #selector(NSResponder.moveDown(_:)) where !text.substring(from: caret).contains("\n"):
                field.onHistory(false)
            case #selector(NSResponder.cancelOperation(_:)):
                field.onEscape()
            default:
                return false
            }
            return true
        }
    }
}
