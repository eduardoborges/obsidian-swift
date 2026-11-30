import AppKit
import VaultKit

/// A request to scroll the sidebar to a row. `serial` tells two requests for the same row apart.
struct SidebarReveal: Equatable {
    let path: String
    /// Brings the sidebar back if it's hidden, and the file tree back from search results or a filter.
    let showsSidebar: Bool
    let serial: Int
}

extension ExplorerSortOrder {
    /// As the sort menu names it.
    var title: String {
        switch self {
        case .alphabetical: "File Name (A to Z)"
        case .alphabeticalReverse: "File Name (Z to A)"
        case .byModifiedTime: "Modified Time (New to Old)"
        case .byModifiedTimeReverse: "Modified Time (Old to New)"
        case .byCreatedTime: "Created Time (New to Old)"
        case .byCreatedTimeReverse: "Created Time (Old to New)"
        }
    }

    var sortsByDate: Bool {
        self != .alphabetical && self != .alphabeticalReverse
    }
}

extension VaultModel {
    // MARK: Explorer

    func expandAllFolders() {
        expandedFolders = Set(tree.folderPaths)
    }

    func collapseAllFolders() {
        expandedFolders = []
    }

    /// Opens the folders around `item` and scrolls the sidebar to its row. `showingSidebar` also brings back a
    /// hidden sidebar and the file tree from search, and clears a filter that hides the row.
    func revealInSidebar(_ item: VaultItem, showingSidebar: Bool = true) {
        expandFolders(above: item.path)
        if showingSidebar, FileExplorer.filtered(explorerTree, matching: explorerFilter).item(atPath: item.path) == nil {
            explorerFilter = ""
        }
        sidebarReveal = SidebarReveal(path: item.path, showsSidebar: showingSidebar, serial: (sidebarReveal?.serial ?? 0) + 1)
    }

    /// View › Reveal in Sidebar, for the file open in the window.
    func revealActiveFile() {
        guard let item = selectedItem else { return }
        revealInSidebar(item)
    }
}
