import SwiftUI
import UniformTypeIdentifiers
import Workspace

/// The panes, side by side and above one another.
struct EditorArea: View {
    let model: WindowModel

    private static let spacing: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let bounds = CGRect(origin: .zero, size: geometry.size)
            let tree = model.zoomedPaneID.map(PaneTree.pane) ?? model.layout
            let layout = tree.layout(in: bounds, spacing: Self.spacing)
            // All panes are siblings, so splitting never rebuilds the ones
            // that are already there.
            ZStack(alignment: .topLeading) {
                ForEach(layout.panes, id: \.id) { place in
                    if let pane = model.panes[place.id] {
                        PaneView(model: model, pane: pane)
                            .frame(width: place.frame.width, height: place.frame.height)
                            .offset(x: place.frame.minX, y: place.frame.minY)
                    }
                }
                ForEach(layout.dividers, id: \.key) { divider in
                    DividerHandle(model: model, divider: divider)
                }
            }
            .coordinateSpace(.named(Self.space))
        }
        .background(Color(nsColor: SyntaxTheme.background))
        .onDrop(of: [.fileURL], delegate: ContentDrop(model: model))
    }

    fileprivate static let space = "panes"
}

private extension PaneTree.Divider {
    var key: [Int] { path + [index] }
}

/// A line between panes, a little wider to the pointer than to the eye.
private struct DividerHandle: View {
    let model: WindowModel
    let divider: PaneTree<Pane.ID>.Divider
    /// The share of the child before the divider when the drag began.
    @State private var startShare: Double?

    private var isWide: Bool { divider.axis == .horizontal }

    var body: some View {
        Rectangle()
            .fill(.separator)
            .frame(width: divider.frame.width, height: divider.frame.height)
            .overlay {
                Color.clear
                    .frame(width: isWide ? 9 : nil, height: isWide ? nil : 9)
                    .contentShape(.rect)
                    .pointerStyle(isWide ? .columnResize : .rowResize)
                    .onTapGesture(count: 2) { model.evenPanes(at: divider.path) }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .named(EditorArea.space))
                            .onChanged { value in
                                let fractions = model.layout.fractions(at: divider.path)
                                guard fractions.indices.contains(divider.index), divider.length > 0 else { return }
                                let start = startShare ?? fractions[divider.index]
                                startShare = start
                                let moved = isWide ? value.translation.width : value.translation.height
                                model.moveDivider(at: divider.path, index: divider.index, to: start + moved / divider.length)
                            }
                            .onEnded { _ in startShare = nil })
            }
            .offset(x: divider.frame.minX, y: divider.frame.minY)
    }
}

/// One pane: its tabs, and what the selected one shows.
private struct PaneView: View {
    let model: WindowModel
    let pane: Pane

    var body: some View {
        VStack(spacing: 0) {
            if !pane.tabs.isEmpty || model.paneCount > 1 { TabBar(model: model, pane: pane) }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { FrameReporter { [anchors = model.anchors, id = pane.id] in anchors.panes.setObject($0, forKey: id as NSUUID) } }
        .overlay(alignment: .topLeading) { DropHighlight(model: model, paneID: pane.id) }
        .clipped()
    }

    @ViewBuilder private var content: some View {
        switch pane.selected {
        case .file(let document):
            DocumentView(document: document, model: model)
                .id(document.id)
        case .mirror(let mirror):
            VStack(spacing: 0) {
                Breadcrumb(window: model, document: mirror.document)
                if mirror.document.showsRichText {
                    RichMarkdownView(model: model, document: mirror.document, rich: mirror.document.richMarkdown(mirror.id), id: mirror.id)
                } else {
                    TabContent(view: mirror.editor.view) { [weak model, id = mirror.id] in model?.tabDidAppear(id) }
                }
            }
            .id(mirror.id)
        case .terminal(let session):
            TabContent(view: session.view) { [weak model, id = session.id] in model?.tabDidAppear(id) }
                .padding(.leading, 8)
                .id(session.id)
        case .git(let git):
            GitTab(model: git) { [weak model] in model?.open($0) }
        case .preview(let preview):
            PreviewTab(window: model, model: preview)
                .id(preview.id)
        case .api(let api):
            APITab(window: model, model: api)
                .id(api.id)
        case .chat(let chat):
            ChatTab(window: model, model: chat)
                .id(chat.id)
        case .running(let running):
            RunningTab(window: model, model: running)
                .id(running.id)
        case nil:
            EmptyPane(model: model, pane: pane)
        }
    }
}

/// What an empty pane offers, with the keys that do the same.
private struct EmptyPane: View {
    let model: WindowModel
    let pane: Pane

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.folder != nil {
                row("Go to File", "doc.text.magnifyingglass", "⌘P") { model.openQuickly(with: "") }
            }
            row("New Terminal", "terminal", "⌘T") { model.newTerminal() }
            row("Agent Terminal", "sparkles", "⌃⌘T") { model.newAgentTerminal() }
            row("Chat with a Model", "bubble.left.and.bubble.right", "⌃⌘I") { model.openChat() }
            row("All Commands", "command", "⇧⌘P") { model.showCommandPalette() }
            if model.paneCount > 1 {
                row("Close Pane", "xmark", "⌘W") { model.close(pane) }
            }
        }
        .frame(width: 260)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ title: LocalizedStringKey, _ symbol: String, _ keys: String, action: @escaping () -> Void) -> some View {
        Button {
            // What opens belongs in the pane that was clicked.
            model.activate(pane)
            action()
        } label: {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Text(verbatim: keys).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
}

/// Shows where a dragged tab or file would land.
private struct DropHighlight: View {
    let model: WindowModel
    let paneID: Pane.ID

    var body: some View {
        if let target = model.drag?.target, target.paneID == paneID {
            GeometryReader { geometry in
                let size = geometry.size
                let frame: CGRect = switch target.place {
                case .center: CGRect(origin: .zero, size: size)
                case .edge(.left): CGRect(x: 0, y: 0, width: size.width / 2, height: size.height)
                case .edge(.right): CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height)
                case .edge(.top): CGRect(x: 0, y: 0, width: size.width, height: size.height / 2)
                case .edge(.bottom): CGRect(x: 0, y: size.height / 2, width: size.width, height: size.height / 2)
                case .tab: CGRect(x: max(0, target.insertionX - 1), y: 4, width: 2, height: 26)
                }
                let isLine = if case .tab = target.place { true } else { false }
                RoundedRectangle(cornerRadius: isLine ? 1 : 8)
                    .fill(Color.accentColor.opacity(isLine ? 1 : 0.18))
                    .strokeBorder(Color.accentColor.opacity(isLine ? 0 : 0.7))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
            .allowsHitTesting(false)
        }
    }
}

/// Hands out the AppKit view behind some SwiftUI content, to ask where it is.
struct FrameReporter: NSViewRepresentable {
    let report: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughView()
        report(view)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { report(view) }

    private final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct DocumentView: View {
    let document: Document
    let model: WindowModel

    var body: some View {
        switch document.state {
        case .loading:
            Color.clear
        case .ready:
            if let editor = document.editor {
                VStack(spacing: 0) {
                    Breadcrumb(window: model, document: document)
                        .task(id: document.changeCount) { await model.lint(document) }
                        .task { await model.loadTailwind(for: document) }
                    if document.showsRichText {
                        RichMarkdownView(model: model, document: document, rich: document.richMarkdown(document.id), id: document.id)
                            .id(document.id)
                    } else {
                        TabContent(view: (document.source ?? editor).view) { [weak model, id = document.id] in model?.tabDidAppear(id) }
                    }
                }
            }
        case .unsupported where UTType(filenameExtension: document.url.pathExtension)?.conforms(to: .image) == true:
            ImageFile(url: document.url)
        case .unsupported(let reason):
            ContentUnavailableView {
                Label("Can’t Open File", systemImage: "doc.questionmark")
            } description: {
                Text(verbatim: reason)
            } actions: {
                Button("Open in Default App") { NSWorkspace.shared.open(document.url) }
            }
        }
    }
}

/// A picture, shrunk to fit.
private struct ImageFile: View {
    let url: URL

    var body: some View {
        if let image = NSImage(contentsOf: url) {
            let pixels = image.representations.first.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
            VStack(spacing: 8) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                    .border(.separator)
                Text(verbatim: "\(Int(pixels.width)) × \(Int(pixels.height))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("Can’t Open File", systemImage: "photo")
        }
    }
}
