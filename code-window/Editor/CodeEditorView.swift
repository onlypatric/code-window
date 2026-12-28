import AppKit
import SwiftUI
import Syntax

/// The line numbers beside the scrolling text.
final class CodeEditorView: NSView {
    let scrollView = NSScrollView()
    let gutter = GutterView()
    var onScroll: (() -> Void)?

    private var gutterWidth: CGFloat = 40
    private let textView: CodeTextView
    /// The room needed for the longest line, in characters.
    private var columns = 0

    init(textView: CodeTextView) {
        self.textView = textView
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.backgroundColor = SyntaxTheme.background
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true
        textView.postsFrameChangedNotifications = true
        addSubview(gutter)
        addSubview(scrollView)

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification,
                           object: scrollView.contentView)
        center.addObserver(self, selector: #selector(didScroll), name: NSView.frameDidChangeNotification,
                           object: textView)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }

    @objc private func didScroll() {
        gutter.needsDisplay = true
        onScroll?()
    }

    func updateGutterWidth(lineCount: Int) {
        let digits = max(3, String(lineCount).count)
        let width = ceil(CGFloat(digits) * GutterView.digitWidth + GutterView.padding * 2)
        guard width != gutterWidth else { return }
        gutterWidth = width
        needsLayout = true
    }

    /// Makes room for a line this long. The width only grows, so it doesn't
    /// jump while typing.
    func makeRoom(forColumns newColumns: Int) {
        guard newColumns > columns else { return }
        // Some extra, so typing at the end of a line rarely needs more.
        columns = newColumns + 40
        needsLayout = true
    }

    override func layout() {
        super.layout()
        gutter.frame = NSRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        scrollView.frame = NSRect(x: gutterWidth, y: 0, width: bounds.width - gutterWidth, height: bounds.height)

        let visible = scrollView.contentSize
        let character = (" " as NSString).size(withAttributes: [.font: EditorSettings.shared.font]).width
        let width = max(visible.width, ceil(CGFloat(columns) * character))
        textView.minSize = NSSize(width: 0, height: visible.height)
        if textView.frame.width != width || textView.frame.height < visible.height {
            textView.setFrameSize(NSSize(width: width, height: max(textView.frame.height, visible.height)))
        }
    }
}

/// Draws the numbers of the visible lines.
final class GutterView: NSView {
    static let padding: CGFloat = 10
    weak var editor: CodeEditor?

    static var font: NSFont {
        .monospacedDigitSystemFont(ofSize: max(8, EditorSettings.shared.fontSize - 2), weight: .regular)
    }
    static var digitWidth: CGFloat { ("0" as NSString).size(withAttributes: [.font: font]).width }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        // VoiceOver gets the line from the text itself.
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func draw(_ dirtyRect: NSRect) {
        SyntaxTheme.background.setFill()
        dirtyRect.fill()
        guard let editor, let manager = editor.textView.textLayoutManager else { return }
        let textView = editor.textView
        let visible = textView.visibleRect
        let currentLine = editor.lines.line(at: textView.selectedRange().location)

        func draw(line: Int, in frame: NSRect) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Self.font,
                .foregroundColor: line == currentLine ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            ]
            let number = String(line + 1) as NSString
            let size = number.size(withAttributes: attributes)
            let y = convert(NSPoint(x: 0, y: frame.midY + textView.textContainerOrigin.y), from: textView).y
            number.draw(at: NSPoint(x: bounds.width - Self.padding - size.width, y: y - size.height / 2),
                        withAttributes: attributes)
        }

        let start = manager.textLayoutFragment(for: NSPoint(x: 0, y: max(0, visible.minY)))?.rangeInElement.location
        manager.enumerateTextLayoutFragments(
            from: start ?? manager.documentRange.location, options: [.ensuresLayout]
        ) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.minY <= visible.maxY else { return false }
            let location = manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location)
            let line = editor.lines.line(at: location)
            if let first = fragment.textLineFragments.first {
                draw(line: line, in: first.typographicBounds.offsetBy(dx: 0, dy: frame.minY))
            }
            // The empty line after a final line break has no fragment of its own.
            if fragment.textLineFragments.count > 1, let last = fragment.textLineFragments.last,
               last.characterRange.length == 0, line + 1 < editor.lines.count {
                draw(line: line + 1, in: last.typographicBounds.offsetBy(dx: 0, dy: frame.minY))
            }
            return true
        }
    }
}

/// Shows a document's editor in SwiftUI. The document owns the editor, so
/// this wraps it in a fresh container each time it appears.
struct CodeEditorHost: NSViewRepresentable {
    let document: Document
    let editor: CodeEditor

    func makeNSView(context: Context) -> NSView {
        let container = Container()
        container.document = document
        let view = editor.view
        view.removeFromSuperview()
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) {}

    private final class Container: NSView {
        weak var document: Document?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, document?.wantsFocus == true else { return }
            // After SwiftUI has finished placing the new view.
            Task { [weak document] in document?.focusEditor() }
        }
    }
}
