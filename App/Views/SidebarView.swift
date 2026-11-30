import SwiftUI
import UniformTypeIdentifiers
import VaultKit

struct SidebarView: View {
    @Bindable var vault: VaultModel
    let search: String

    var body: some View {
        if search.allSatisfy(\.isWhitespace) {
            List(selection: $vault.selection) {
                if let root = vault.root {
                    Section {
                        FolderContents(items: vault.tree, vault: vault)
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
            .focusedValue(\.fileListHasFocus, true)
        } else {
            SearchResultsView(vault: vault, text: search)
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
                DisclosureGroup(isExpanded: isExpanded(item)) {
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
            } else {
                ItemRow(item: item, renaming: vault)
                    .draggable(vault.drag(item))
                    .tag(item.path)
            }
        }
    }

    private func isExpanded(_ folder: VaultItem) -> Binding<Bool> {
        Binding {
            vault.expandedFolders.contains(folder.path)
        } set: { isExpanded in
            if isExpanded {
                vault.expandedFolders.insert(folder.path)
            } else {
                vault.expandedFolders.remove(folder.path)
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
