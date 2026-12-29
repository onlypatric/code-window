import SwiftUI
import WebKit
import Workspace

/// A component or a page beside the code.
struct PreviewPanel: View {
    let window: WindowModel
    @Bindable var model: PreviewModel

    var body: some View {
        VStack(spacing: 0) {
            Picker("Show", selection: $model.mode) {
                Text("Component").tag(PreviewModel.Mode.component)
                Text("Page").tag(PreviewModel.Mode.page)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            switch model.mode {
            case .component: component
            case .page: page
            }
        }
        .onChange(of: window.selectedDocument?.url) { _, url in model.follow(url) }
        .onChange(of: model.mode) { _, _ in model.follow(window.selectedDocument?.url) }
        .onAppear { model.follow(window.selectedDocument?.url) }
    }

    // MARK: Component

    @ViewBuilder private var component: some View {
        if model.file == nil {
            ContentUnavailableView("No Component", systemImage: "square.on.square.dashed",
                                   description: Text("Open a .tsx or .jsx file to see it here."))
                .frame(maxHeight: .infinity)
        } else {
            header
            if model.needsBundler {
                ContentUnavailableView {
                    Label("Previews need esbuild", systemImage: "shippingbox")
                } description: {
                    Text("A small bundler, downloaded once into the app’s folder.")
                } actions: {
                    Button("Install esbuild") { model.installBundler() }
                }
                .frame(maxHeight: .infinity)
            } else {
                VSplitView {
                    canvas
                        .frame(minHeight: 120, maxHeight: .infinity)
                    controls
                        .frame(minHeight: 80, idealHeight: 220)
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Picker("Component", selection: $model.selected) {
                ForEach(model.names, id: \.self) { name in
                    Text(verbatim: name == "default" ? (model.file?.deletingPathExtension().lastPathComponent ?? name) : name).tag(name)
                }
            }
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
            if model.isBuilding { ProgressView().controlSize(.small) }
            Menu {
                Picker("Width", selection: $model.width) {
                    Text("Fit").tag(CGFloat?.none)
                    Text("Phone, 375").tag(CGFloat?.some(375))
                    Text("Tablet, 768").tag(CGFloat?.some(768))
                    Text("Desktop, 1280").tag(CGFloat?.some(1280))
                }
                Picker("Appearance", selection: $model.isDark) {
                    Text("Same as Mac").tag(Bool?.none)
                    Text("Light").tag(Bool?.some(false))
                    Text("Dark").tag(Bool?.some(true))
                }
            } label: {
                Label("Size and Appearance", systemImage: "iphone")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            Toggle(isOn: $model.isPinned) { Label("Pin", systemImage: model.isPinned ? "pin.fill" : "pin") }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .help("Keep showing this component while you open other files")
            Button("Build Again", systemImage: "arrow.clockwise") { model.rebuild() }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            if !model.errors.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(model.errors.enumerated()), id: \.offset) { _, error in
                            Button {
                                if let file = error.file { window.open(FileReference(path: file, line: error.line ?? 1), from: nil) }
                            } label: {
                                Text(verbatim: error.text + (error.file.map { "\n\(($0 as NSString).lastPathComponent):\(error.line ?? 1)" } ?? ""))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .font(.callout.monospaced())
                    .foregroundStyle(.red)
                    .padding(10)
                }
            } else {
                GeometryReader { space in
                    if let width = model.width {
                        ScrollView(.horizontal) {
                            WebContent(view: model.webView)
                                .frame(width: width, height: space.size.height)
                                .border(.separator)
                                .frame(minWidth: space.size.width)
                        }
                    } else {
                        WebContent(view: model.webView)
                    }
                }
            }
            if let error = model.runtimeError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
        }
    }

    private var controls: some View {
        List {
            Section {
                if model.selectedProps.isEmpty {
                    Text(model.note ?? String(localized: "No props"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.selectedProps) { PropRow(model: model, prop: $0).id("\(model.selected).\($0.name)") }
            } header: {
                HStack {
                    Text("Props")
                    Spacer()
                    Button("Reset") { model.resetProps() }
                        .buttonStyle(.borderless)
                        .disabled(model.selectedProps.isEmpty)
                }
            }
            if !model.log.isEmpty {
                Section {
                    ForEach(Array(model.log.enumerated().reversed()), id: \.offset) { _, line in
                        Text(verbatim: line).font(.caption.monospaced()).textSelection(.enabled)
                    }
                } header: {
                    HStack {
                        Text("Calls and Messages")
                        Spacer()
                        Button("Clear") { model.clearLog() }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .controlSize(.small)
    }

    // MARK: Page

    private var page: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                TextField("localhost:3000", text: $model.address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.load(model.address) }
                Button("Reload", systemImage: "arrow.clockwise") { model.webView.reload() }
                Button("Open in Browser", systemImage: "safari") {
                    if let url = model.webView.url { NSWorkspace.shared.open(url) }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .controlSize(.small)
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            HStack(spacing: 6) {
                ForEach(["localhost:3000", "localhost:5173"], id: \.self) { address in
                    Button(address) { model.load(address) }
                }
                if let url = window.selectedDocument?.url, url.pathExtension.lowercased() == "html" {
                    Button(url.lastPathComponent) { model.load(url.plainPath) }
                }
            }
            .buttonStyle(.link)
            .font(.caption)
            .padding(.bottom, 6)
            WebContent(view: model.webView)
        }
    }
}

/// The model's own web view, which survives the panel being redrawn.
private struct WebContent: NSViewRepresentable {
    let view: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        attach(to: container)
        return container
    }

    func updateNSView(_ container: NSView, context: Context) { attach(to: container) }

    private func attach(to container: NSView) {
        guard view.superview !== container else { return }
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
    }
}

/// The control for one prop, chosen by its type.
private struct PropRow: View {
    let model: PreviewModel
    let prop: ComponentPreview.Prop
    @State private var draft = ""
    @FocusState private var isEditing: Bool

    private var isSet: Bool { model.value(of: prop) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: prop.name).fontWeight(prop.optional ? .regular : .semibold)
                    .help(prop.type)
                Spacer(minLength: 4)
                control
                if prop.optional, isSet, prop.kind != .function {
                    Button("Leave Out", systemImage: "xmark.circle.fill") { model.set(prop, to: nil) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tertiary)
                }
            }
            if prop.kind == .json {
                TextEditor(text: $draft)
                    .font(.caption.monospaced())
                    .frame(height: 64)
                    .focused($isEditing)
                    .border(draft.isEmpty || ComponentPreview.isValid(draft) ? Color.clear : .red)
                    .onChange(of: draft) { if isEditing, ComponentPreview.isValid(draft) || draft.isEmpty { model.set(prop, to: draft.isEmpty ? nil : draft) } }
            }
        }
        .onAppear { draft = text }
        .onChange(of: model.value(of: prop)) { if !isEditing { draft = text } }
    }

    /// The value as it's typed: without quotes for words.
    private var text: String {
        guard let value = model.value(of: prop) else { return "" }
        guard prop.kind == .string || prop.kind == .node,
              let decoded = try? JSONDecoder().decode(String.self, from: Data(value.utf8)) else { return value }
        return decoded
    }

    @ViewBuilder private var control: some View {
        switch prop.kind {
        case .string, .node, .number:
            TextField(prop.kind == .number ? "0" : "", text: $draft)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 170)
                .focused($isEditing)
                .onChange(of: draft) {
                    guard isEditing else { return }
                    if prop.kind == .number {
                        model.set(prop, to: Double(draft) == nil ? nil : draft)
                    } else {
                        model.set(prop, to: draft.isEmpty && prop.optional ? nil : ComponentPreview.json(draft))
                    }
                }
        case .boolean:
            Toggle("", isOn: Binding { model.value(of: prop) == "true" } set: { model.set(prop, to: $0 ? "true" : "false") })
                .labelsHidden()
                .toggleStyle(.switch)
        case .choice:
            Picker("", selection: Binding { model.value(of: prop) ?? "" } set: { model.set(prop, to: $0.isEmpty ? nil : $0) }) {
                if prop.optional { Text("Default").tag("") }
                ForEach(prop.choices ?? [], id: \.self) { choice in
                    Text(verbatim: choice.json.trimmingCharacters(in: CharacterSet(charactersIn: "\""))).tag(choice.json)
                }
            }
            .labelsHidden()
            .fixedSize()
        case .function:
            Text("Calls are listed below").foregroundStyle(.tertiary)
        case .json:
            EmptyView()
        }
    }
}
