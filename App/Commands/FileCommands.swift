import AppKit
import SwiftUI
import VaultKit

/// File › New Note in Folder, New Folder, New Canvas and New Base, then Rename, Move To…, Duplicate, Search in
/// Folder, Copy Path, Copy Obsidian URL and Delete for the item selected in the sidebar, so a folder's context menu
/// has a keyboard path too. The New commands create the item in the open file's folder, or in the folder selected
/// in the sidebar. F2 renames, as in Obsidian and Windows: in the open note's inline title, or in the sidebar row
/// while the file list has the keyboard (see `renameSelection`). Delete takes ⌘⌫, the Finder's Move to Trash, only
/// while the file list has the keyboard: the editor and text fields use it to delete to the start of the line. With
/// several rows picked and the file list holding the keyboard, Move To… and Delete take them all, and the commands
/// for one item are off. Anywhere else they act on the open file, as Obsidian's File commands act on the active one.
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
                Button("Rename") { vault.renameSelection(inSidebar: listHasFocus == true) }
                    .keyboardShortcut(Self.f2, modifiers: [])
                    .disabled(hasNoSingleItem)
                Button("Move To…") { vault.moveRequest = MoveRequest(items: targets) }
                    .disabled(hasNoSelection || !vault.canMove(targets))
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
                Button("Delete") { vault.requestDelete(targets) }
                    .keyboardShortcut(listHasFocus == true && vault.renamingPath == nil ? KeyboardShortcut(.delete, modifiers: .command) : nil)
                    .disabled(hasNoSelection)
            }
        }
    }

    /// What Move To… and Delete act on: the picked rows while the file list has the keyboard, and the open file
    /// otherwise, so rows picked earlier and now out of sight never get deleted by mistake.
    private var targets: [VaultItem] {
        listHasFocus == true ? vault.pickedItems : vault.selectedItem.map { [$0] } ?? []
    }

    /// The quick switcher covers the sidebar, so its selection can't be acted on, as for the Go commands.
    private var hasNoSelection: Bool {
        targets.isEmpty || vault.isShowingQuickOpen
    }

    /// Whether the commands for a single item are off: nothing is selected, or several rows are picked in the list
    /// that has the keyboard.
    private var hasNoSingleItem: Bool {
        vault.selectedItem == nil || (listHasFocus == true && vault.picksSeveralRows) || vault.isShowingQuickOpen
    }

    private static let f2 = KeyEquivalent(Character(Unicode.Scalar(NSF2FunctionKey)!))
}
