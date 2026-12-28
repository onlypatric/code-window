import Observation
import SwiftUI

/// The lists the sidebar can show.
enum SidebarSection: String, CaseIterable, Identifiable {
    case files, search, sourceControl, problems

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .files: "Files"
        case .search: "Search"
        case .sourceControl: "Source Control"
        case .problems: "Problems"
        }
    }

    var symbol: String {
        switch self {
        case .files: "folder"
        case .search: "magnifyingglass"
        case .sourceControl: "arrow.triangle.branch"
        case .problems: "exclamationmark.triangle"
        }
    }

    /// Shown while the section has nothing in it.
    var emptyMessage: LocalizedStringResource {
        switch self {
        case .files: "No Folder Open"
        case .search: "Nothing to Search"
        case .sourceControl: "No Repository"
        case .problems: "No Problems"
        }
    }

    /// The number key that shows this section, with Control and Command.
    var shortcut: KeyEquivalent {
        switch self {
        case .files: "1"
        case .search: "2"
        case .sourceControl: "3"
        case .problems: "4"
        }
    }
}

/// What one window shows. Each window has its own.
@Observable
final class WindowModel {
    var sidebarSection = SidebarSection.files
    var columnVisibility = NavigationSplitViewVisibility.automatic
    var isTerminalVisible = false

    /// Switches the sidebar to a section, opening the sidebar if it's hidden.
    func show(_ section: SidebarSection) {
        sidebarSection = section
        columnVisibility = .all
    }
}
