// swift-tools-version: 6.2
import PackageDescription

/// The parts of Code Window without a user interface. Each area is its own
/// target; see docs/architecture.md.
let package = Package(
    name: "CodeWindowCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "Workspace", targets: ["Workspace"]),
    ],
    targets: [
        .target(name: "Workspace"),
        .testTarget(name: "WorkspaceTests", dependencies: ["Workspace"]),
    ]
)
