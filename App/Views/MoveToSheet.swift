import SwiftUI
import VaultKit

/// Move To…: picks the folder a file or folder goes to. Typing narrows the list, the arrow keys pick a folder,
/// and Return or a double click moves the item there.
struct MoveToSheet: View {
    let item: VaultItem
    let vault: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selection: String?
    /// Set once the item is on its way, since Return reaches both the search field and the Move button.
    @State private var hasMoved = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Move “\(item.name)” to a folder")
                .font(.headline)
            TextField("Search Folders", text: $search, prompt: Text("Search folders"))
                .textFieldStyle(.roundedBorder)
                .focused($isSearchFocused)
                .accessibilityLabel("Search folders")
                .onKeyPress(.downArrow) { step(1) }
                .onKeyPress(.upArrow) { step(-1) }
                .onSubmit(moveItem)
            List(folders, id: \.self, selection: $selection) { folder in
                FolderLabel(folder: folder, vault: vault)
                    .tag(folder)
            }
            .contextMenu(forSelectionType: String.self) { _ in
            } primaryAction: { folders in
                selection = folders.first
                moveItem()
            }
            .overlay {
                if !vault.canMove(item) {
                    ContentUnavailableView(
                        "No Other Folders", systemImage: "folder",
                        description: Text("Create a folder to move “\(item.name)” into.")
                    )
                } else if folders.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move") { moveItem() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 440, height: 460)
        .onAppear {
            selection = folders.first
            isSearchFocused = true
        }
        .onChange(of: search) {
            selection = folders.first
        }
    }

    /// The folders the item can go to that match the search, ignoring case and accents, in tree order.
    private var folders: [String] {
        let destinations = vault.destinations(for: item)
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return destinations }
        return destinations.filter { folder in
            let shown = folder.isEmpty ? vault.root?.lastPathComponent ?? "" : folder
            return shown.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    private func step(_ offset: Int) -> KeyPress.Result {
        let folders = folders
        guard !folders.isEmpty else { return .handled }
        let current = selection.flatMap(folders.firstIndex(of:)) ?? -offset
        selection = folders[min(max(current + offset, 0), folders.count - 1)]
        return .handled
    }

    private func moveItem() {
        guard !hasMoved, let folder = selection else { return }
        hasMoved = true
        dismiss()
        Task { await vault.move(item, toFolder: folder) }
    }
}

/// A folder in the Move To… list: its name, with the folders above it under the name. The vault folder shows the
/// vault's name.
private struct FolderLabel: View {
    let folder: String
    let vault: VaultModel

    var body: some View {
        if folder.isEmpty {
            Label(vault.root?.lastPathComponent ?? "Vault", systemImage: "books.vertical")
                .accessibilityLabel("The vault folder")
        } else if let item = vault.tree.item(atPath: folder) {
            ItemRow(item: item, showsFolder: true)
        }
    }
}
