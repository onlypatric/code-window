import Foundation
import SwiftTreeSitter
import TreeSitterTSX
import TreeSitterTypeScript

/// What a JavaScript or TypeScript file offers to others, and what it takes
/// from them.
public enum ExportScanner {
    public struct Export: Sendable, Equatable {
        public let name: String
        /// Counted from 1.
        public let line: Int
    }

    public struct Module: Sendable, Equatable {
        /// Named exports. The default one is left out: tools often want it.
        public var exports: [Export] = []
        /// The names taken from each module, as written. `*` means all of them.
        public var uses: [String: Set<String>] = [:]
    }

    public static func scan(_ text: String, fileName: String) -> Module {
        let typed = ["ts", "mts", "cts"].contains((fileName as NSString).pathExtension.lowercased())
        let parser = Parser()
        let language = Language(typed ? tree_sitter_typescript() : tree_sitter_tsx())
        var module = Module()
        guard (try? parser.setLanguage(language)) != nil, let tree = parser.parse(text), let root = tree.rootNode else { return module }
        let string = text as NSString

        func children(_ node: Node) -> [Node] { (0..<node.childCount).compactMap { node.child(at: $0) } }
        func written(_ node: Node?) -> String { node.map { string.substring(with: $0.range) } ?? "" }
        func unquoted(_ node: Node) -> String { String(written(node).dropFirst().dropLast()) }
        func use(_ source: String, _ name: String) { module.uses[source, default: []].insert(name) }
        func export(_ node: Node?) {
            guard let node else { return }
            module.exports.append(Export(name: written(node), line: Int(node.pointRange.lowerBound.row) + 1))
        }

        // `import()` and `require` can be anywhere, and take everything.
        func dynamic(_ node: Node) {
            if node.nodeType == "call_expression", let function = node.child(byFieldName: "function"),
               function.nodeType == "import" || written(function) == "require",
               let argument = node.child(byFieldName: "arguments")?.namedChild(at: 0), argument.nodeType == "string" {
                use(unquoted(argument), "*")
            }
            children(node).forEach(dynamic)
        }
        if text.contains("import(") || text.contains("require(") { dynamic(root) }

        for statement in children(root) {
            let source = statement.child(byFieldName: "source").map(unquoted)
            switch statement.nodeType {
            case "import_statement":
                guard let source else { continue }
                for clause in children(statement) where clause.nodeType == "import_clause" {
                    for part in children(clause) {
                        switch part.nodeType {
                        case "identifier": use(source, "default")
                        case "namespace_import": use(source, "*")
                        case "named_imports":
                            for specifier in children(part) where specifier.nodeType == "import_specifier" {
                                use(source, written(specifier.child(byFieldName: "name")))
                            }
                        default: break
                        }
                    }
                }
            case "export_statement":
                let parts = children(statement)
                if parts.contains(where: { $0.nodeType == "default" }) { continue }
                if let declaration = statement.child(byFieldName: "declaration") {
                    if let name = declaration.child(byFieldName: "name") {
                        export(name)
                    } else {
                        for declarator in children(declaration) where declarator.nodeType == "variable_declarator" {
                            if let name = declarator.child(byFieldName: "name"), name.nodeType == "identifier" { export(name) }
                        }
                    }
                } else if let clause = parts.first(where: { $0.nodeType == "export_clause" }) {
                    for specifier in children(clause) where specifier.nodeType == "export_specifier" {
                        let name = specifier.child(byFieldName: "name")
                        if let source { use(source, written(name)) }
                        let shown = specifier.child(byFieldName: "alias") ?? name
                        if written(shown) != "default" { export(shown) }
                    }
                } else if let source {
                    // `export * from`
                    use(source, "*")
                }
            default: break
            }
        }
        return module
    }
}
