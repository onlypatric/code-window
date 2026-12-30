import AppKit
import Workspace
import Syntax

/// The line numbers beside the scrolling text.
final class CodeEditorView: NSView {
    let scrollView = NSScrollView()
    let gutter = GutterView()
    let overview = OverviewView()
    let sticky = StickyView()
    var wraps = false { didSet { if wraps != oldValue { needsLayout = true } } }
    var onScroll: (() -> Void)?
    var onLayout: (() -> Void)?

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
        // Above the text, beside the scroll bar.
        addSubview(overview)
        sticky.isHidden = true
        addSubview(sticky)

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
        let width = wraps ? visible.width : max(visible.width, ceil(CGFloat(columns) * character))
        scrollView.hasHorizontalScroller = !wraps
        textView.minSize = NSSize(width: 0, height: visible.height)
        if textView.frame.width != width || textView.frame.height < visible.height {
            textView.setFrameSize(NSSize(width: width, height: max(textView.frame.height, visible.height)))
        }
        overview.frame = NSRect(x: bounds.width - OverviewView.width, y: 0, width: OverviewView.width, height: bounds.height)
        sticky.gutterWidth = gutterWidth
        sticky.frame.size.width = bounds.width - OverviewView.width - 10
        sticky.update()
        onLayout?()
    }

    /// Draws the line numbers and marks again.
    func marksDidChange() {
        gutter.needsDisplay = true
        overview.needsDisplay = true
    }
}

/// Where in the whole file the problems and changes are.
final class OverviewView: NSView {
    static let width: CGFloat = 5
    weak var editor: CodeEditor?

    override var isFlipped: Bool { true }
    /// Clicks go to the scroll bar underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor, let document = editor.document else { return }
        let count = max(editor.lines.count, 1)
        // A short file doesn't fill the view, and its marks shouldn't either.
        let height = min(bounds.height, CGFloat(count) * EditorSettings.shared.fontSize * 1.4)
        func mark(_ line: Int, _ color: NSColor) {
            color.setFill()
            NSRect(x: 0, y: min(height - 2, height * CGFloat(line) / CGFloat(count)), width: bounds.width, height: max(2, height / CGFloat(count))).fill()
        }
        for (line, kind) in document.changes.lines { mark(line, kind == .added ? .systemGreen : .systemBlue) }
        for line in document.changes.removedBefore { mark(line, .systemRed) }
        if let window = document.window, window.sidebarSection == .search {
            let path = window.relativePath(of: document.url)
            for match in window.search.results.files.first(where: { $0.path == path })?.matches ?? [] { mark(match.line - 1, .systemOrange) }
        }
        // Errors are drawn last, so they're never hidden.
        for problem in document.problems.sorted(by: { $0.severity.rawValue > $1.severity.rawValue }) where problem.severity != .hint {
            mark(editor.lines.line(at: problem.range.location), problem.severity == .error ? .systemRed : problem.severity == .warning ? .systemYellow : .systemGreen)
        }
    }
}

/// Draws the numbers of the visible lines.
final class GutterView: NSView {
    static let padding: CGFloat = 14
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

    /// A change bar shows what was there; beside a block, the arrow folds it.
    override func mouseDown(with event: NSEvent) {
        guard let editor, let manager = editor.textView.textLayoutManager else { return }
        let point = convert(event.locationInWindow, from: nil)
        let textView = editor.textView
        let inText = textView.convert(point, from: self)
        guard let fragment = manager.textLayoutFragment(for: NSPoint(x: 0, y: inText.y - textView.textContainerOrigin.y)) else { return }
        let line = editor.lines.line(at: manager.offset(from: manager.documentRange.location, to: fragment.rangeInElement.location))
        let changes = editor.document?.changes ?? LineChanges()
        let isChanged = changes.lines[line] != nil || changes.removedBefore.contains(line) || changes.removedBefore.contains(line + 1)
        let canFold = editor.isFolded(line: line) || editor.foldEnd(ofLine: line) != nil
        if canFold, point.x > bounds.width - Self.padding, !isChanged || point.x < bounds.width - 5 {
            editor.toggleFold(line: line)
        } else if isChanged {
            editor.showChange(atLine: line, from: NSRect(x: 0, y: point.y - 2, width: bounds.width, height: 4), in: self)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        SyntaxTheme.background.setFill()
        dirtyRect.fill()
        guard let editor, let manager = editor.textView.textLayoutManager else { return }
        let textView = editor.textView
        let visible = textView.visibleRect
        let currentLine = editor.lines.line(at: textView.selectedRange().location)

        // The worst problem of each line gets a dot.
        var severities: [Int: Problem.Severity] = [:]
        for problem in editor.document?.problems ?? [] where problem.severity != .hint {
            let line = editor.lines.line(at: problem.range.location)
            if severities[line].map({ problem.severity.rawValue < $0.rawValue }) ?? true { severities[line] = problem.severity }
        }

        let changes = editor.document?.changes ?? LineChanges()

        func draw(line: Int, in frame: NSRect) {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: Self.font,
                .foregroundColor: line == currentLine ? NSColor.labelColor : NSColor.tertiaryLabelColor,
            ]
            let number = String(line + 1) as NSString
            let size = number.size(withAttributes: attributes)
            let severity = severities[line]
            let y = convert(NSPoint(x: 0, y: frame.midY + textView.textContainerOrigin.y), from: textView).y
            number.draw(at: NSPoint(x: bounds.width - Self.padding - size.width, y: y - size.height / 2),
                        withAttributes: attributes)
            if editor.isFolded(line: line) || editor.foldEnd(ofLine: line) != nil {
                let mark = (editor.isFolded(line: line) ? "›" : "⌄") as NSString
                mark.draw(at: NSPoint(x: bounds.width - 12, y: y - size.height / 2 - (editor.isFolded(line: line) ? 1 : 4)), withAttributes: [
                    .font: Self.font, .foregroundColor: editor.isFolded(line: line) ? NSColor.labelColor : .quaternaryLabelColor,
                ])
            }
            // A bar beside each changed line, and a wedge where lines are gone.
            let top = convert(NSPoint(x: 0, y: frame.minY + textView.textContainerOrigin.y), from: textView).y
            if let kind = changes.lines[line] {
                (kind == .added ? NSColor.systemGreen : .systemBlue).setFill()
                NSRect(x: bounds.width - 4, y: top, width: 3, height: frame.height).fill()
            }
            for (before, edge) in [(line, top), (line + 1, top + frame.height)] where changes.removedBefore.contains(before) {
                if before > line, before < editor.lines.count { continue }
                NSColor.systemRed.setFill()
                let wedge = NSBezierPath()
                wedge.move(to: NSPoint(x: bounds.width - 7, y: edge - 3))
                wedge.line(to: NSPoint(x: bounds.width - 1, y: edge))
                wedge.line(to: NSPoint(x: bounds.width - 7, y: edge + 3))
                wedge.fill()
            }
            if let severity {
                (severity == .error ? NSColor.systemRed : severity == .warning ? .systemYellow : .systemGreen).setFill()
                NSBezierPath(ovalIn: NSRect(x: 3, y: y - 2.5, width: 5, height: 5)).fill()
            }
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
