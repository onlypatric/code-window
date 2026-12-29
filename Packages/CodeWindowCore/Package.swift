// swift-tools-version: 6.2
import PackageDescription

let treeSitter = "https://github.com/tree-sitter/"

/// The parts of Code Window without a user interface. Each area is its own
/// target; see docs/architecture.md.
let package = Package(
    name: "CodeWindowCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "Workspace", targets: ["Workspace"]),
        .library(name: "Syntax", targets: ["Syntax"]),
        .library(name: "GitClient", targets: ["GitClient"]),
        .library(name: "LanguageClient", targets: ["LanguageClient"]),
    ],
    dependencies: [
        .package(url: treeSitter + "swift-tree-sitter", exact: "0.10.0"),
        // The grammars are pinned: the queries in Syntax/Queries must match them.
        // JavaScript, CSS and Python stay on 0.23 because their 0.25 manifests
        // leave out the scanner when used as a dependency, which fails to link.
        .package(url: treeSitter + "tree-sitter-javascript", exact: "0.23.1"),
        .package(url: treeSitter + "tree-sitter-typescript", exact: "0.23.2"),
        .package(url: treeSitter + "tree-sitter-html", exact: "0.23.2"),
        .package(url: treeSitter + "tree-sitter-css", exact: "0.23.1"),
        .package(url: treeSitter + "tree-sitter-json", exact: "0.24.8"),
        .package(url: treeSitter + "tree-sitter-python", exact: "0.23.6"),
        .package(url: treeSitter + "tree-sitter-bash", exact: "0.25.1"),
        .package(url: "https://github.com/tree-sitter-grammars/tree-sitter-markdown", exact: "0.5.4"),
    ],
    targets: [
        .target(name: "Workspace", resources: [.copy("Resources/preview.mjs"), .copy("Resources/markdown.html")]),
        .target(name: "GitClient"),
        .target(name: "LanguageClient"),
        .testTarget(name: "LanguageClientTests", dependencies: ["LanguageClient"]),
        .testTarget(name: "GitClientTests", dependencies: ["GitClient", "Syntax"]),
        .testTarget(name: "WorkspaceTests", dependencies: ["Workspace"]),
        .target(
            name: "Syntax",
            dependencies: [
                .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
                .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
                .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript"),
                .product(name: "TreeSitterHTML", package: "tree-sitter-html"),
                .product(name: "TreeSitterCSS", package: "tree-sitter-css"),
                .product(name: "TreeSitterJSON", package: "tree-sitter-json"),
                .product(name: "TreeSitterPython", package: "tree-sitter-python"),
                .product(name: "TreeSitterBash", package: "tree-sitter-bash"),
                .product(name: "TreeSitterMarkdown", package: "tree-sitter-markdown"),
            ],
            resources: [.copy("Queries")]
        ),
        .testTarget(name: "SyntaxTests", dependencies: ["Syntax"]),
    ]
)
