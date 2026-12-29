import LanguageClient
import SwiftUI
import Syntax

/// Where the cursor is: the folders, the file and what it's inside of.
struct Breadcrumb: View {
    let window: WindowModel
    let document: Document

    var body: some View {
        let parts = window.relativePath(of: document.url).split(separator: "/").map(String.init)
        let chain = Self.chain(document.symbols, line: document.cursor.line - 1)
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { separator }
                    Button(part) { window.reveal(parts.prefix(index + 1).joined(separator: "/")) }
                }
                ForEach(chain) { symbol in
                    separator
                    Menu {
                        // Its neighbors, to move sideways.
                        ForEach(document.symbols.filter { $0.depth == symbol.depth && $0.container == symbol.container }) { other in
                            Button(other.name) { window.go(to: other, in: document) }
                        }
                    } label: {
                        Text(verbatim: symbol.name)
                    } primaryAction: {
                        window.go(to: symbol, in: document)
                    }
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
        }
        .scrollIndicators(.never)
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(height: 22)
        .background(Color(nsColor: SyntaxTheme.background))
        .task(id: document.changeCount) { await window.loadSymbols(of: document) }
    }

    private var separator: some View {
        Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    /// The symbols around a line, the outermost first.
    static func chain(_ symbols: [Symbol], line: Int) -> [Symbol] {
        var chain: [Symbol] = []
        for symbol in symbols {
            guard let extent = symbol.extent, extent.start.line <= line, line <= extent.end.line, symbol.depth == chain.count else { continue }
            chain.append(symbol)
        }
        return chain
    }
}

/// The file's symbols as a list, in the sidebar.
struct OutlinePanel: View {
    let window: WindowModel
    let document: Document
    @State private var filter = ""

    var body: some View {
        let current = Breadcrumb.chain(document.symbols, line: document.cursor.line - 1).last?.id
        let found = document.symbols.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
        VStack(spacing: 0) {
            TextField("Filter", text: $filter)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            if found.isEmpty {
                ContentUnavailableView("No Symbols", systemImage: "list.bullet.indent")
                    .controlSize(.small)
                    .frame(maxHeight: .infinity)
            } else {
                List(found) { symbol in
                    Button { window.go(to: symbol, in: document) } label: {
                        HStack(spacing: 6) {
                            SymbolIcon(symbolKind: symbol.kind)
                            Text(verbatim: symbol.name)
                                .fontWeight(symbol.id == current ? .semibold : .regular)
                                .lineLimit(1)
                        }
                        .padding(.leading, CGFloat(symbol.depth) * 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.sidebar)
                .environment(\.sidebarRowSize, .small)
            }
        }
        .task(id: document.changeCount) { await window.loadSymbols(of: document) }
    }
}
