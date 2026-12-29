import SwiftUI
import WebKit
import Workspace

/// A preview tab: a component with its props below it, or a page.
struct PreviewTab: View {
    let window: WindowModel
    @Bindable var model: PreviewModel

    var body: some View {
        VStack(spacing: 0) {
            if model.file == nil { pageBar } else { componentBar }
            Divider()
            if model.needsBundler {
                ContentUnavailableView {
                    Label("Previews need esbuild", systemImage: "shippingbox")
                } actions: {
                    Button("Install esbuild") { model.installBundler() }
                }
            } else if model.file != nil, model.showsProps {
                VSplitView {
                    canvas.frame(minHeight: 120, maxHeight: .infinity)
                    controls.frame(minHeight: 80, idealHeight: 200)
                }
            } else {
                canvas
            }
        }
    }

    // MARK: Component

    private var componentBar: some View {
        HStack(spacing: 8) {
            Picker("Shown As", selection: Binding { model.target.isPage } set: { model.setIsPage($0) }) {
                Text("Component").tag(false)
                Text("Page").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if let file = model.file {
                Button(file.lastPathComponent) { window.open(file) }
                    .buttonStyle(.link)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if model.isBuilding { ProgressView().controlSize(.small) }
            if !model.sets.isEmpty {
                Toggle(isOn: $model.comparesSets) { Label("Compare Sets", systemImage: "square.grid.2x2") }
                    .toggleStyle(.button)
                    .labelStyle(.iconOnly)
                    .help("Show the saved sets side by side")
            }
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
            Toggle(isOn: $model.showsProps) { Label("Props", systemImage: "slider.horizontal.3") }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .help("Show or hide the props")
            Button("Build Again", systemImage: "arrow.clockwise") { model.rebuild() }
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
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
                .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                if model.props.isEmpty {
                    Text(model.note ?? String(localized: "No props"))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.props) { PropRow(model: model, prop: $0) }
            } header: {
                HStack {
                    Text("Props")
                    Spacer()
                    if !model.sets.isEmpty {
                        Menu("Sets") {
                            ForEach(model.sets.indices, id: \.self) { index in
                                Button(model.label(of: index)) { model.useSet(index) }
                            }
                            Menu("Remove") {
                                ForEach(model.sets.indices, id: \.self) { index in
                                    Button(model.label(of: index)) { model.removeSet(index) }
                                }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    Button("Save Set") { model.saveSet() }
                        .buttonStyle(.borderless)
                        .disabled(model.props.isEmpty)
                    Button("Reset") { model.resetProps() }
                        .buttonStyle(.borderless)
                        .disabled(model.props.isEmpty)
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
        .listStyle(.inset)
        .controlSize(.small)
    }

    // MARK: Page

    private var pageBar: some View {
        HStack(spacing: 8) {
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
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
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
        case .function, .json:
            EmptyView()
        }
    }
}
