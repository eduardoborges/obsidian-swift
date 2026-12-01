import SwiftUI
import VaultKit

/// The commands that create something in a folder, as a folder's context menu lists them in Obsidian.
struct NewFileMenuItems: View {
    /// A vault path, `""` for the vault folder.
    let folder: String
    let vault: VaultModel

    var body: some View {
        Button("New Note") { vault.createNote(inFolder: folder) }
        Button("New Folder") { vault.createFolder(in: folder) }
        Button("New Canvas") { vault.createCanvas(inFolder: folder) }
        Button("New Base") { vault.createBase(inFolder: folder) }
    }
}

/// Copy Path, from the vault folder or from the system root, as in Obsidian.
struct CopyPathMenu: View {
    let item: VaultItem
    let vault: VaultModel

    var body: some View {
        Menu("Copy Path") {
            Button("From Vault Folder") { vault.copyPath(of: item, fromSystemRoot: false) }
            Button("From System Root") { vault.copyPath(of: item, fromSystemRoot: true) }
        }
    }
}

/// What a right click on a sidebar row offers for its file or folder, in the order of Obsidian's menus.
struct FileItemMenu: View {
    let item: VaultItem
    let vault: VaultModel

    var body: some View {
        if item.kind == .folder {
            NewFileMenuItems(folder: item.path, vault: vault)
            Divider()
        }
        Button("Duplicate") { vault.duplicate(item) }
        Button("Move To…") { vault.moveRequest = MoveRequest(items: [item]) }
            .disabled(!vault.canMove(item))
        if item.kind == .folder {
            Button("Search in Folder") { vault.searchInFolder(item) }
        }
        Divider()
        CopyPathMenu(item: item, vault: vault)
        if item.kind != .folder {
            Button("Copy Obsidian URL") { vault.copyObsidianURL(for: item) }
            Button("Open in Default App") { vault.openInDefaultApp(item) }
        }
        Button("Show in Finder") { vault.showInFinder(item) }
        Divider()
        Button("Rename") { vault.renamingPath = item.path }
        Button("Delete", role: .destructive) { vault.requestDelete(item) }
    }
}

/// What a right click on one of several picked rows offers for all of them, as Obsidian's file explorer does: a new
/// folder to hold them, Move To… and Delete. There's no bulk rename, as in Obsidian.
struct PickedItemsMenu: View {
    let items: [VaultItem]
    let vault: VaultModel

    var body: some View {
        let grouped = FileOperations.outermost(items).count
        Button("New Folder with Selection (\(grouped) \(grouped == 1 ? "Item" : "Items"))") {
            Task { await vault.createFolder(holding: items) }
        }
        Button("Move \(items.count) Items To…") { vault.moveRequest = MoveRequest(items: items) }
            .disabled(!vault.canMove(items))
        Divider()
        Button("Delete", role: .destructive) { vault.requestDelete(items) }
    }
}

/// The toolbar's More menu: what can be done with the file open in the window.
struct OpenFileMenu: View {
    let vault: VaultModel

    var body: some View {
        Menu {
            if let item = vault.selectedItem, item.kind != .folder {
                Button("Rename…") { vault.isRenamingTitle = true }
                Button("Move To…") { vault.moveRequest = MoveRequest(items: [item]) }
                    .disabled(!vault.canMove(item))
                Button("Duplicate") { vault.duplicate(item) }
                Divider()
                CopyPathMenu(item: item, vault: vault)
                Button("Copy Obsidian URL") { vault.copyObsidianURL(for: item) }
                Divider()
                Button("Reveal in Sidebar") { vault.revealInSidebar(item) }
                Button("Show in Finder") { vault.showInFinder(item) }
                Button("Open in Default App") { vault.openInDefaultApp(item) }
                Divider()
                Button("Delete", role: .destructive) { vault.requestDelete(item) }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .menuIndicator(.hidden)
        .help("More actions for the open file")
        .accessibilityLabel("More actions for the open file")
        .disabled(vault.selectedItem.map { $0.kind == .folder } ?? true || vault.isShowingQuickOpen)
    }
}

/// The file explorer's options: the sort order, opening and closing every folder, and following the open file.
struct ExplorerOptionsMenuItems: View {
    @Bindable var vault: VaultModel

    var body: some View {
        Picker("Sort By", selection: $vault.sortOrder) {
            ForEach(ExplorerSortOrder.allCases, id: \.self) { order in
                Text(order.title).tag(order)
            }
        }
        .pickerStyle(.inline)
        Divider()
        Button("Expand All Folders") { vault.expandAllFolders() }
        Button("Collapse All Folders") { vault.collapseAllFolders() }
            .disabled(!vault.canCollapseFolders)
        Divider()
        Button("Reveal in Sidebar") { vault.revealActiveFile() }
            .disabled(vault.selectedItem == nil)
        Toggle("Auto-Reveal Open File", isOn: $vault.autoRevealsActiveFile)
    }
}
