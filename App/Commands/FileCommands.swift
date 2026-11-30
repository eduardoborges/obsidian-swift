import AppKit
import SwiftUI

/// File › New Folder, Rename, Move To… and Delete, for the item selected in the sidebar. F2 renames, as in Obsidian and
/// Windows. Delete takes ⌘⌫, the Finder's Move to Trash, only while the file list has the keyboard: the editor
/// and text fields use it to delete to the start of the line.
struct FileCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.fileListHasFocus) private var listHasFocus

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Section {
                Button("New Folder") { vault.createFolder() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(vault.root == nil)
                Button("Rename") { vault.renameSelection() }
                    .keyboardShortcut(Self.f2, modifiers: [])
                    .disabled(vault.selectedItem == nil)
                Button("Move To…") { vault.movingItem = vault.selectedItem }
                    .disabled(vault.selectedItem == nil)
                Button("Delete") {
                    if let item = vault.selectedItem { vault.requestDelete(item) }
                }
                .keyboardShortcut(listHasFocus == true && vault.renamingPath == nil ? KeyboardShortcut(.delete, modifiers: .command) : nil)
                .disabled(vault.selectedItem == nil)
            }
        }
    }

    private static let f2 = KeyEquivalent(Character(Unicode.Scalar(NSF2FunctionKey)!))
}
