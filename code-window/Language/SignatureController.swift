import AppKit
import LanguageClient
import SwiftUI
import Syntax

/// Shows the parameters of the call being typed, above the line.
final class SignatureController {
    private unowned let editor: CodeEditor
    private let panel = FloatingPanel()
    private var task: Task<Void, Never>?
    /// The line the call is being typed on.
    private var line: Int?

    init(editor: CodeEditor) { self.editor = editor }

    var isVisible: Bool { panel.isVisible }

    /// A bracket or comma opens it, and then it follows the typing.
    func didType(_ text: String) {
        if "(,".contains(text) || isVisible { update() }
    }

    func didDelete() {
        if isVisible { update() }
    }

    func hide() {
        task?.cancel()
        line = nil
        panel.hide()
    }

    private func update() {
        task?.cancel()
        task = Task { [weak self] in
            guard let self, let document = editor.document else { return }
            let location = editor.textView.selectedRange().location
            let signature = await document.intelligence?.signature(document, at: editor.position(location))
            guard !Task.isCancelled, editor.textView.selectedRange().location == location else { return }
            let current = editor.lines.line(at: location)
            guard let signature, line == nil || line == current, let place = editor.textView.rect(of: location) else { return hide() }
            line = current
            panel.show(SignatureView(signature: signature), at: place, in: editor.textView, prefersAbove: true)
        }
    }
}

private struct SignatureView: View {
    let signature: Signature

    var body: some View {
        Text(label)
            .font(.system(size: EditorSettings.shared.fontSize - 1, design: .monospaced))
            .lineLimit(4)
            .frame(maxWidth: 520, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
    }

    /// The parameter being typed stands out.
    private var label: AttributedString {
        var label = AttributedString(signature.label)
        if let range = signature.activeRange, let found = Range(range, in: label) {
            label[found].font = .system(size: EditorSettings.shared.fontSize - 1, weight: .bold, design: .monospaced)
            label[found].foregroundColor = .accentColor
        }
        return label
    }
}
