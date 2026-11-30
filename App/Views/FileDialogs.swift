import SwiftUI
import VaultKit

extension View {
    /// The questions a file operation can ask: whether to delete an item, where to move it, and whether to
    /// update the links a rename or move broke.
    func fileDialogs(_ vault: VaultModel) -> some View {
        modifier(FileDialogs(vault: vault))
    }
}

private struct FileDialogs: ViewModifier {
    @Bindable var vault: VaultModel
    @State private var stopsAsking = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                deletionTitle,
                isPresented: Binding(get: { vault.pendingDeletion != nil }, set: { if !$0 { vault.pendingDeletion = nil } }),
                titleVisibility: .visible,
                presenting: vault.pendingDeletion
            ) { deletion in
                Button("Delete", role: .destructive) {
                    vault.delete(deletion.item, stopsAsking: stopsAsking)
                }
                Button("Cancel", role: .cancel) {}
            } message: { deletion in
                Text(Self.deletionMessage(deletion))
            }
            .dialogSuppressionToggle("Don’t ask again", isSuppressed: $stopsAsking)
            .onChange(of: vault.pendingDeletion == nil) {
                stopsAsking = false
            }
            .sheet(item: $vault.movingItem) { item in
                MoveToSheet(item: item, vault: vault)
            }
            .alert(
                linkUpdateTitle,
                isPresented: Binding(get: { vault.pendingLinkUpdate != nil }, set: { if !$0 { vault.pendingLinkUpdate = nil } }),
                presenting: vault.pendingLinkUpdate
            ) { request in
                Button("Update") { vault.apply(request) }
                    .keyboardShortcut(.defaultAction)
                Button("Don’t Update", role: .cancel) {}
            } message: { request in
                Text("\(request.summary) \(request.linkCount == 1 ? "Updating changes 1 link so it still reaches the same file." : "Updating changes \(request.linkCount) links so they still reach the same files.")")
            }
    }

    private var deletionTitle: String {
        guard let deletion = vault.pendingDeletion else { return "" }
        return switch deletion.trashOption {
        case .system: "Move “\(deletion.item.name)” to the Trash?"
        case .local: "Move “\(deletion.item.name)” to the vault’s trash?"
        case .none: "Delete “\(deletion.item.name)” permanently?"
        }
    }

    private static func deletionMessage(_ deletion: PendingDeletion) -> String {
        let isFolder = deletion.item.kind == .folder
        return switch deletion.trashOption {
        case .system: isFolder ? "You can put the folder and everything in it back from the Trash." : "You can put it back from the Trash."
        case .local: isFolder ? "The folder and everything in it go to the .trash folder in the vault." : "It goes to the .trash folder in the vault."
        case .none: "The vault’s settings delete files for good, so you can’t undo this."
        }
    }

    private var linkUpdateTitle: String {
        guard let request = vault.pendingLinkUpdate else { return "" }
        return request.fileCount == 1 ? "Update links in 1 file?" : "Update links in \(request.fileCount) files?"
    }
}
