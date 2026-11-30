import AppKit
import VaultKit

/// A request to scroll the sidebar to a row. `serial` tells two requests for the same row apart.
struct SidebarReveal: Equatable {
    let path: String
    /// Brings the sidebar back if it's hidden, and the file tree back from search results or a filter.
    let showsSidebar: Bool
    /// Puts the row in the middle of the list. Otherwise the list scrolls only as far as the row needs, and not
    /// at all when it shows already.
    let centersRow: Bool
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
    // MARK: New files

    /// The folder a folder row's commands act in: the folder itself, or the folder that holds a file.
    func folder(of item: VaultItem) -> String {
        item.kind == .folder ? item.path : item.path.split(separator: "/").dropLast().joined(separator: "/")
    }

    /// Where File › New Folder, New Canvas and New Base create the item: the open file's folder, as Obsidian's
    /// Create new canvas and Create new base do, or the folder selected in the sidebar. `""` for the vault folder.
    var selectedFolder: String {
        selectedItem.map(folder(of:)) ?? ""
    }

    /// Creates `Untitled.md` in the folder at `folder`, `""` for the vault folder, opens it for editing and starts
    /// renaming it under the title.
    func createNote(inFolder folder: String) {
        guard let root else { return }
        let url: URL
        do {
            url = try NoteStore.createUntitledNote(in: folder.isEmpty ? root : root.appending(path: folder))
        } catch {
            errorMessage = "Couldn't create the note: \(error.localizedDescription)"
            return
        }
        mode = .editing
        openNewFile(atPath: folder.isEmpty ? url.lastPathComponent : "\(folder)/\(url.lastPathComponent)")
    }

    /// Creates an empty `Untitled.canvas` in `folder`, by default `selectedFolder`, and opens it.
    func createCanvas(inFolder folder: String? = nil) {
        guard let root else { return }
        let folder = folder ?? selectedFolder
        do {
            let path = try FileOperations.createFile(named: "Untitled.canvas", contents: Data(CanvasFile().text.utf8), in: folder, inVault: root)
            openNewFile(atPath: path)
        } catch {
            errorMessage = "Couldn't create the canvas: \(error.localizedDescription)"
        }
    }

    /// Creates `Untitled.base` in `folder`, by default `selectedFolder`, and opens it.
    func createBase(inFolder folder: String? = nil) {
        guard let root else { return }
        let folder = folder ?? selectedFolder
        do {
            let url = try BaseFile.createUntitled(in: folder.isEmpty ? root : root.appending(path: folder))
            openNewFile(atPath: folder.isEmpty ? url.lastPathComponent : "\(folder)/\(url.lastPathComponent)")
        } catch {
            errorMessage = "Couldn't create the base: \(error.localizedDescription)"
        }
    }

    /// Opens a file just created and asks for its name, as Obsidian puts the caret in a new note's title.
    private func openNewFile(atPath path: String) {
        reloadTree()
        guard let item = tree.item(atPath: path) else { return }
        reveal(item)
        focusAfterTitleRename = item.path
        isRenamingTitle = true
    }

    // MARK: File actions

    /// Copies `item` next to itself as `Name 1`, as Obsidian's Duplicate does. A file's copy opens, and a folder's
    /// shows in the sidebar.
    func duplicate(_ item: VaultItem) {
        guard let root else { return }
        // The copy gets what's been typed in the open file so far.
        openNote?.saveIfNeeded()
        openCanvas?.document.saveIfNeeded()
        saveBaseSource()
        let path: String
        do {
            path = try FileOperations.duplicate(item, inVault: root)
        } catch {
            errorMessage = "Couldn't duplicate “\(item.name)”: \(error.localizedDescription)"
            return
        }
        reloadTree()
        guard let copy = tree.item(atPath: path) else { return }
        if copy.kind == .folder {
            revealInSidebar(copy, showingSidebar: true)
        } else {
            reveal(copy)
        }
    }

    /// Copies `item`'s path from the vault folder, like `Áreas/Saúde/Treino.md`, or from the system root.
    func copyPath(of item: VaultItem, fromSystemRoot: Bool) {
        var path = fromSystemRoot ? item.url.standardizedFileURL.path(percentEncoded: false) : item.path
        if path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(path, forType: .string)
    }

    func showInFinder(_ item: VaultItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func openInDefaultApp(_ item: VaultItem) {
        if !NSWorkspace.shared.open(item.url) {
            errorMessage = "No app on this Mac can open “\(item.url.lastPathComponent)”."
        }
    }

    /// Fills the sidebar's search with a term that finds the files in `folder`, and room to type more.
    func searchInFolder(_ folder: VaultItem) {
        searchRequest = SearchQuery.folderTerm(folder.path) + " "
    }

    // MARK: Explorer

    var isFilteringExplorer: Bool {
        !explorerFilter.allSatisfy(\.isWhitespace)
    }

    /// Whether the sidebar shows the folder at `path` open. While the filter has text, every folder does unless
    /// it was closed since.
    func showsFolderOpen(_ path: String) -> Bool {
        isFilteringExplorer ? !foldersClosedWhileFiltering.contains(path) : expandedFolders.contains(path)
    }

    func setFolder(_ path: String, open: Bool) {
        if isFilteringExplorer {
            if open { foldersClosedWhileFiltering.remove(path) } else { foldersClosedWhileFiltering.insert(path) }
        } else {
            if open { expandedFolders.insert(path) } else { expandedFolders.remove(path) }
        }
    }

    /// Opens every folder in the tree the sidebar shows. While filtering, that's the filtered tree, and the
    /// folders open without it stay as they were.
    func expandAllFolders() {
        if isFilteringExplorer {
            foldersClosedWhileFiltering = []
        } else {
            expandedFolders = Set(tree.folderPaths)
        }
    }

    func collapseAllFolders() {
        if isFilteringExplorer {
            foldersClosedWhileFiltering = Set(FileExplorer.filtered(explorerTree, matching: explorerFilter).folderPaths)
        } else {
            expandedFolders = []
        }
    }

    /// Whether any folder in the tree the sidebar shows is open, for Collapse All Folders.
    var canCollapseFolders: Bool {
        if isFilteringExplorer {
            FileExplorer.filtered(explorerTree, matching: explorerFilter).folderPaths.contains { !foldersClosedWhileFiltering.contains($0) }
        } else {
            !expandedFolders.isEmpty
        }
    }

    /// Opens the folders around `item` and scrolls the sidebar to its row. `showingSidebar` also brings back a
    /// hidden sidebar and the file tree from search, clears a filter that hides the row and centers it, for the
    /// Reveal commands. Auto-reveal leaves it off, so a click or an arrow key in the tree doesn't scroll it.
    func revealInSidebar(_ item: VaultItem, showingSidebar: Bool = true) {
        expandFolders(above: item.path)
        if showingSidebar, FileExplorer.filtered(explorerTree, matching: explorerFilter).item(atPath: item.path) == nil {
            explorerFilter = ""
        }
        sidebarReveal = SidebarReveal(
            path: item.path, showsSidebar: showingSidebar, centersRow: showingSidebar, serial: (sidebarReveal?.serial ?? 0) + 1
        )
    }

    /// View › Reveal in Sidebar, for the file open in the window.
    func revealActiveFile() {
        guard let item = selectedItem else { return }
        revealInSidebar(item)
    }
}
