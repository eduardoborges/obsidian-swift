import SwiftUI

/// Shows the sidebar and puts the caret in its search field.
struct SearchInVaultAction: Equatable {
    let perform: () -> Void

    func callAsFunction() {
        perform()
    }

    // Every value does the same thing, so the menu bar has nothing to update when a new one arrives.
    static func == (lhs: Self, rhs: Self) -> Bool {
        true
    }
}

extension FocusedValues {
    /// Set while a vault is open in the focused window.
    @Entry var searchInVault: SearchInVaultAction?
}

/// Edit › Find › Search in Vault, Obsidian's shortcut for its search pane, under the note editor's own Find commands.
struct SearchCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.searchInVault) private var searchInVault
    @FocusedValue(\.pdfViewer) private var pdf

    var body: some Commands {
        CommandGroup(before: .textEditing) {
            Menu("Find") {
                EditorFindButtons(target: vault.isShowingQuickOpen || pdf != nil ? nil : findTarget, vault: vault)
                Divider()
                Button("Search in Vault") { searchInVault?() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(searchInVault == nil)
            }
        }
    }

    /// The open note's editor or reading view, or a base's source, which shows in the editor.
    private var findTarget: FindTarget? {
        if vault.openNote != nil {
            return vault.mode == .editing ? .editor : .readingView
        }
        return vault.openBase != nil && vault.showsBaseSource ? .editor : nil
    }
}
