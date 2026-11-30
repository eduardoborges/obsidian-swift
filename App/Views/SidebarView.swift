import SwiftUI
import UniformTypeIdentifiers
import VaultKit

struct SidebarView: View {
    @Bindable var vault: VaultModel
    let search: String
    /// Folders closed by hand while the filter has text. Every folder starts open then, or its matches would hide.
    @State private var closedWhileFiltering: Set<String> = []

    var body: some View {
        if search.allSatisfy(\.isWhitespace) {
            let isFiltering = !vault.explorerFilter.allSatisfy(\.isWhitespace)
            let items = isFiltering ? FileExplorer.filtered(vault.explorerTree, matching: vault.explorerFilter) : vault.explorerTree
            ScrollViewReader { proxy in
                List(selection: $vault.selection) {
                    if let root = vault.root {
                        Section {
                            FolderContents(items: items, vault: vault, expansion: expansion(filtering: isFiltering))
                        } header: {
                            // Dropping a row on the vault's name moves it to the vault folder.
                            Text(root.lastPathComponent)
                                .dropDestination(for: URL.self) { urls, _ in
                                    vault.moveDropped(urls, toFolder: "")
                                }
                        }
                    }
                }
                // A right click on a row acts on that row, selected or not.
                .contextMenu(forSelectionType: String.self) { paths in
                    if let path = paths.first, let item = vault.tree.item(atPath: path) {
                        FileItemMenu(item: item, vault: vault)
                    } else {
                        Button("New Folder") { vault.createFolder(in: "") }
                    }
                }
                .overlay {
                    if isFiltering, items.isEmpty {
                        ContentUnavailableView(
                            "No Matching Files", systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("No file or folder name holds “\(vault.explorerFilter)”.")
                        )
                    }
                }
                .onChange(of: vault.sidebarReveal) {
                    guard let reveal = vault.sidebarReveal else { return }
                    Task {
                        // The folders around the row open first, and the row exists only once they have.
                        try? await Task.sleep(for: .milliseconds(100))
                        withAnimation { proxy.scrollTo(reveal.path, anchor: .center) }
                    }
                }
            }
            .focusedValue(\.fileListHasFocus, true)
            .safeAreaInset(edge: .bottom) {
                if vault.root != nil {
                    ExplorerBar(vault: vault)
                }
            }
            .onChange(of: vault.explorerFilter) {
                closedWhileFiltering = []
            }
        } else {
            SearchResultsView(vault: vault, text: search)
        }
    }

    /// Which folders show open: the ones the vault keeps open, or while filtering, all but the ones closed then.
    private func expansion(filtering: Bool) -> FolderExpansion {
        if filtering {
            FolderExpansion { !closedWhileFiltering.contains($0) } set: { path, isExpanded in
                if isExpanded { closedWhileFiltering.remove(path) } else { closedWhileFiltering.insert(path) }
            }
        } else {
            FolderExpansion { vault.expandedFolders.contains($0) } set: { path, isExpanded in
                if isExpanded { vault.expandedFolders.insert(path) } else { vault.expandedFolders.remove(path) }
            }
        }
    }
}

/// Whether each folder in the tree shows open, and what opening or closing one changes.
private struct FolderExpansion {
    let isExpanded: (String) -> Bool
    let set: (String, Bool) -> Void

    init(isExpanded: @escaping (String) -> Bool, set: @escaping (String, Bool) -> Void) {
        self.isExpanded = isExpanded
        self.set = set
    }

    func binding(for path: String) -> Binding<Bool> {
        Binding { isExpanded(path) } set: { set(path, $0) }
    }
}

/// The bar under the file tree: a field that narrows the tree to the names that hold its text, keeping the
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
                    .accessibilityLabel("Filter files by name")
                    .help("Show only the files and folders whose names hold this text (⌥⌘J)")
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
    let expansion: FolderExpansion
    /// The folder a drag hovers over.
    @State private var dropTarget: String?

    var body: some View {
        ForEach(items) { item in
            if let children = item.children {
                DisclosureGroup(isExpanded: expansion.binding(for: item.path)) {
                    FolderContents(items: children, vault: vault, expansion: expansion)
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

/// What a right click on a sidebar row offers for its file or folder.
struct FileItemMenu: View {
    let item: VaultItem
    let vault: VaultModel

    var body: some View {
        Button("Rename") { vault.renamingPath = item.path }
        Button("Move To…") { vault.movingItem = item }
            .disabled(!vault.canMove(item))
        if item.kind != .folder {
            Button("Copy Obsidian URL") { vault.copyObsidianURL(for: item) }
        }
        Divider()
        Button("New Folder") {
            vault.createFolder(in: item.kind == .folder ? item.path : item.path.split(separator: "/").dropLast().joined(separator: "/"))
        }
        Divider()
        Button("Delete", role: .destructive) { vault.requestDelete(item) }
    }
}

extension FocusedValues {
    /// Set while the sidebar's file list has the keyboard.
    @Entry var fileListHasFocus: Bool?
}
