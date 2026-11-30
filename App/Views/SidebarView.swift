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
                    Section(root.lastPathComponent) {
                        FolderContents(items: vault.tree, vault: vault)
                    }
                }
            }
        } else {
            SearchResultsView(vault: vault, text: search)
        }
    }
}

/// One level of the file tree. Folders recurse into another `FolderContents`.
private struct FolderContents: View {
    let items: [VaultItem]
    @Bindable var vault: VaultModel

    var body: some View {
        ForEach(items) { item in
            if let children = item.children {
                DisclosureGroup(isExpanded: isExpanded(item)) {
                    FolderContents(items: children, vault: vault)
                } label: {
                    ItemRow(item: item)
                }
                .tag(item.path)
            } else {
                ItemRow(item: item)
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

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(emoji?.rest ?? item.name)
                    .lineLimit(1)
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
