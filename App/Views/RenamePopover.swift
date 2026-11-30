import SwiftUI
import VaultKit

/// Renames the open file from the window's title, through the title's menu. The name is checked as you type,
/// so a name the vault can't take says why before anything changes.
struct RenamePopover: View {
    let item: VaultItem
    let vault: VaultModel
    @State private var name: String
    /// Set once the rename is on its way, since Return reaches both the field and the Rename button.
    @State private var hasCommitted = false
    @FocusState private var isFocused: Bool

    init(item: VaultItem, vault: VaultModel) {
        self.item = item
        self.vault = vault
        _name = State(initialValue: FileOperations.editableName(of: item))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(item.kind == .folder ? "Rename Folder" : "Rename")
                .font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .focused($isFocused)
                .accessibilityLabel("New name for \(item.name)")
                .onSubmit(commit)
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .symbolRenderingMode(.multicolor)
                    .frame(width: 280, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { vault.isRenamingTitle = false }
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(problem != nil)
            }
        }
        .padding(16)
        .onAppear { isFocused = true }
    }

    /// Why the typed name can't be used, if it can't.
    private var problem: String? {
        let path: String
        do {
            path = try FileOperations.path(of: item, renamedTo: name)
        } catch {
            return error.localizedDescription
        }
        guard let root = vault.root, path.lowercased() != item.path.lowercased(),
              FileManager.default.fileExists(atPath: root.appending(path: path).path(percentEncoded: false)) else { return nil }
        return FileOperationError.nameTaken(path.split(separator: "/").last.map(String.init) ?? path).localizedDescription
    }

    private func commit() {
        guard !hasCommitted, problem == nil else { return }
        hasCommitted = true
        vault.isRenamingTitle = false
        Task { await vault.rename(item, to: name) }
    }
}
