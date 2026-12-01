import AppKit
import SwiftUI

/// File › New Note in Folder, New Folder, New Canvas and New Base, then Rename, Move To…, Duplicate, Search in
/// Folder, Copy Path, Copy Obsidian URL and Delete for the item selected in the sidebar, so a folder's context menu
/// has a keyboard path too. The New commands create the item in the open file's folder, or in the folder selected
/// in the sidebar. F2 renames, as in Obsidian and Windows. Delete takes ⌘⌫, the Finder's Move to Trash, only while
/// the file list has the keyboard: the editor and text fields use it to delete to the start of the line. With
/// several rows picked, Move To… and Delete take them all, and the commands for one item are off.
struct FileCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.fileListHasFocus) private var listHasFocus

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Section {
                Button("New Note in Folder") { vault.createNote(inFolder: vault.selectedFolder) }
                    .disabled(vault.root == nil || vault.isShowingQuickOpen)
                Button("New Folder") { vault.createFolder() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(vault.root == nil || vault.isShowingQuickOpen)
                Button("New Canvas") { vault.createCanvas() }
                    .disabled(vault.root == nil || vault.isShowingQuickOpen)
                Button("New Base") { vault.createBase() }
                    .disabled(vault.root == nil || vault.isShowingQuickOpen)
            }
            Section {
                Button("Rename") { vault.renameSelection() }
                    .keyboardShortcut(Self.f2, modifiers: [])
                    .disabled(hasNoSingleItem)
                Button("Move To…") { vault.moveRequest = MoveRequest(items: vault.pickedItems) }
                    .disabled(hasNoSelection || !vault.canMove(vault.pickedItems))
                Button("Duplicate") {
                    if let item = vault.selectedItem { vault.duplicate(item) }
                }
                .disabled(hasNoSingleItem)
                Button("Search in Folder") {
                    if let item = vault.selectedItem { vault.searchInFolder(item) }
                }
                .disabled(hasNoSingleItem || vault.selectedItem?.kind != .folder)
                Menu("Copy Path") {
                    Button("From Vault Folder") {
                        if let item = vault.selectedItem { vault.copyPath(of: item, fromSystemRoot: false) }
                    }
                    Button("From System Root") {
                        if let item = vault.selectedItem { vault.copyPath(of: item, fromSystemRoot: true) }
                    }
                }
                .disabled(hasNoSingleItem)
                Button("Copy Obsidian URL") {
                    if let item = vault.selectedItem { vault.copyObsidianURL(for: item) }
                }
                .disabled(hasNoSingleItem || vault.selectedItem?.kind == .folder)
                Button("Delete") { vault.requestDelete(vault.pickedItems) }
                    .keyboardShortcut(listHasFocus == true && vault.renamingPath == nil ? KeyboardShortcut(.delete, modifiers: .command) : nil)
                    .disabled(hasNoSelection)
            }
        }
    }

    /// The quick switcher covers the sidebar, so its selection can't be acted on, as for the Go commands.
    private var hasNoSelection: Bool {
        vault.pickedItems.isEmpty || vault.isShowingQuickOpen
    }

    /// Whether the commands for a single item are off: nothing is selected, or several rows are picked.
    private var hasNoSingleItem: Bool {
        vault.selectedItem == nil || vault.picksSeveralRows || vault.isShowingQuickOpen
    }

    private static let f2 = KeyEquivalent(Character(Unicode.Scalar(NSF2FunctionKey)!))
}
