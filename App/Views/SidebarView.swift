import SwiftUI
import UniformTypeIdentifiers
import VaultKit

struct SidebarView: View {
    @Bindable var vault: VaultModel
    let search: String
    /// The rows the tree shows selected, which follow `vault.pickedRows` a turn later. A rename or move of the
    /// folder around the open note changes the rows and the selection together, and given both at once the list leaves
    /// a copy of the old row drawn over the new one.
    @State private var shownSelection: Set<String> = []

    var body: some View {
        if search.allSatisfy(\.isWhitespace) {
            let isFiltering = vault.isFilteringExplorer
            let items = isFiltering ? FileExplorer.filtered(vault.explorerTree, matching: vault.explorerFilter) : vault.explorerTree
            ScrollViewReader { proxy in
                List(selection: Binding(get: { shownSelection }, set: pick)) {
                    if let root = vault.root {
                        Section {
                            FolderContents(items: items, vault: vault)
                        } header: {
                            // Dropping a row on the vault's name moves it to the vault folder.
                            Text(root.lastPathComponent)
                                .dropDestination(for: URL.self) { urls, _ in
                                    vault.moveDropped(urls, toFolder: "")
                                }
                        }
                    }
                }
                // A right click on a row acts on that row, or on all the picked rows when it's one of them.
                .contextMenu(forSelectionType: String.self) { paths in
                    let items = vault.pickedItems.filter { paths.contains($0.path) }
                    if paths.count > 1 {
                        PickedItemsMenu(items: items, vault: vault)
                    } else if let path = paths.first, let item = vault.tree.item(atPath: path) {
                        FileItemMenu(item: item, vault: vault)
                    } else {
                        NewFileMenuItems(folder: "", vault: vault)
                    }
                }
                // Esc lets go of the rows picked together, as in Obsidian.
                .onExitCommand { vault.explorerSelection = [] }
                .overlay {
                    if isFiltering, items.isEmpty {
                        ContentUnavailableView(
                            "No Matching Files", systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("Nothing in the vault matches “\(vault.explorerFilter)”.")
                        )
                    }
                }
                .onChange(of: vault.pickedRows, initial: true) {
                    showPickedRows()
                }
                .onChange(of: vault.sidebarReveal) {
                    guard let reveal = vault.sidebarReveal else { return }
                    Task {
                        // The folders around the row open first, and the row exists only once they have.
                        try? await Task.sleep(for: .milliseconds(100))
                        // A newer request, as when an arrow key is held down, takes over.
                        guard vault.sidebarReveal == reveal else { return }
                        withAnimation { proxy.scrollTo(reveal.path, anchor: reveal.centersRow ? .center : nil) }
                    }
                }
            }
            .focusedValue(\.fileListHasFocus, true)
            .safeAreaInset(edge: .bottom) {
                if vault.root != nil {
                    ExplorerBar(vault: vault)
                }
            }
        } else {
            SearchResultsView(vault: vault, text: search)
        }
    }

    /// Takes the rows a click or a key picked in the list.
    private func pick(_ rows: Set<String>) {
        // When a folder closes over picked rows, the list drops them on its own. That isn't a click, so nothing opens.
        let hidden = shownSelection.subtracting(rows)
        let isHiding = rows.isSubset(of: shownSelection) && !hidden.isEmpty && vault.shownRows(hidden).isEmpty
        shownSelection = rows
        guard !isHiding else { return }
        let event = NSApp.currentEvent
        let isClick = event?.type == .leftMouseDown || event?.type == .leftMouseUp
        let isOptionClick = isClick && event?.modifierFlags.contains(.option) == true
        vault.pickRows(rows, toggling: isOptionClick && rows.count == 1)
        // A ⌘-click on the only picked row leaves none, and the open file's row shows picked again.
        showPickedRows()
    }

    /// The list doesn't take a selection that changes while it reports one, as when a ⌥-click adds a row to the
    /// picked ones, so the rows go to it on the next turn.
    private func showPickedRows() {
        Task { shownSelection = vault.pickedRows }
    }
}

/// The bar under the file tree: a field that narrows the tree to the paths that hold its text, keeping the
/// folders around them, and a menu with the sort order and the explorer's options.
private struct ExplorerBar: View {
    @Bindable var vault: VaultModel
    @FocusState private var isFilterFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Filter", text: $vault.explorerFilter)
                    .textFieldStyle(.plain)
                    .focused($isFilterFocused)
                    .accessibilityLabel("Filter files by path")
                    .help("Show only the files and folders whose path holds this text, or put - in front to hide them (⌥⌘J)")
                    .onExitCommand { vault.explorerFilter = "" }
                if !vault.explorerFilter.isEmpty {
                    Button("Clear Filter", systemImage: "xmark.circle.fill") { vault.explorerFilter = "" }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Clear the filter")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .glassEffect(in: .capsule)
            Menu {
                ExplorerOptionsMenuItems(vault: vault)
            } label: {
                Label("Sort and View Options", systemImage: "arrow.up.arrow.down")
                    .labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize()
            .help("Sort files, open or close every folder, and follow the open file")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        // View › Filter Files can bring the sidebar back first, so the bar may only just have appeared.
        .task(id: vault.isFocusingExplorerFilter) {
            guard vault.isFocusingExplorerFilter else { return }
            try? await Task.sleep(for: .milliseconds(50))
            isFilterFocused = true
            vault.isFocusingExplorerFilter = false
        }
    }
}

/// One level of the file tree. Folders recurse into another `FolderContents`. Rows drag as their file, and
/// folders take the rows dropped on them.
private struct FolderContents: View {
    let items: [VaultItem]
    @Bindable var vault: VaultModel
    /// The folder a drag hovers over.
    @State private var dropTarget: String?

    var body: some View {
        ForEach(items) { item in
            if let children = item.children {
                DisclosureGroup(isExpanded: Binding { vault.showsFolderOpen(item.path) } set: { vault.setFolder(item.path, open: $0) }) {
                    FolderContents(items: children, vault: vault)
                } label: {
                    ItemRow(item: item, renaming: vault)
                        .draggable(vault.drag(item))
                        .dropDestination(for: URL.self) { urls, _ in
                            vault.moveDropped(urls, toFolder: item.path)
                        } isTargeted: { isTargeted in
                            dropTarget = isTargeted ? item.path : (dropTarget == item.path ? nil : dropTarget)
                        }
                        .background {
                            if dropTarget == item.path {
                                RoundedRectangle(cornerRadius: 5).fill(.tint.opacity(0.25)).padding(-3)
                            }
                        }
                }
                .tag(item.path)
                .id(item.path)
            } else {
                ItemRow(item: item, renaming: vault)
                    .draggable(vault.drag(item))
                    .tag(item.path)
                    .id(item.path)
            }
        }
    }
}

struct ItemRow: View {
    let item: VaultItem
    var showsFolder = false
    /// The vault whose `renamingPath` turns the name into a field, for the file tree.
    var renaming: VaultModel?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                if let vault = renaming, vault.renamingPath == item.path {
                    RenameField(item: item, vault: vault)
                } else {
                    Text(emoji?.rest ?? item.name)
                        .lineLimit(1)
                }
                if showsFolder, let folder {
                    Text(folder)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } icon: {
            if let emoji {
                Text(emoji.emoji)
            } else {
                Image(systemName: item.symbolName)
            }
        }
    }

    /// A folder named `🏠 Pessoal` shows the emoji in place of the folder icon.
    private var emoji: (emoji: String, rest: String)? {
        item.kind == .folder ? EmojiPrefix.split(item.name) : nil
    }

    private var folder: String? {
        let components = item.path.split(separator: "/").dropLast()
        return components.isEmpty ? nil : components.joined(separator: " › ")
    }
}

extension VaultItem {
    /// The SF Symbol for the item's kind, with a photo for images.
    var symbolName: String {
        switch kind {
        case .folder: "folder"
        case .note: "doc.text"
        case .base: "tablecells"
        case .canvas: "rectangle.3.group"
        case .attachment: UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true ? "photo" : "doc"
        }
    }
}

/// A row's name being edited in place, as after F2. Return or a click elsewhere renames the item, and Escape
/// leaves it as it was.
private struct RenameField: View {
    let item: VaultItem
    let vault: VaultModel
    @State private var name: String
    @FocusState private var isFocused: Bool

    init(item: VaultItem, vault: VaultModel) {
        self.item = item
        self.vault = vault
        _name = State(initialValue: FileOperations.editableName(of: item))
    }

    var body: some View {
        TextField("Name", text: $name)
            .textFieldStyle(.roundedBorder)
            .focused($isFocused)
            .accessibilityLabel("New name for \(item.name)")
            .help("Press Return to rename, or Escape to keep the name")
            .onSubmit(commit)
            .onExitCommand { vault.renamingPath = nil }
            .onChange(of: isFocused) {
                if !isFocused { commit() }
            }
            .task {
                // The field joins the window a moment after the row redraws, and only then can it take the keyboard.
                try? await Task.sleep(for: .milliseconds(50))
                isFocused = true
            }
    }

    private func commit() {
        guard vault.renamingPath == item.path else { return }
        vault.renamingPath = nil
        guard name != FileOperations.editableName(of: item) else { return }
        Task { await vault.rename(item, to: name) }
    }
}

extension FocusedValues {
    /// Set while the sidebar's file list has the keyboard.
    @Entry var fileListHasFocus: Bool?
}
