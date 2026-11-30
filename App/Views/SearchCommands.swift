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

/// Edit › Find › Search in Vault, Obsidian's shortcut for its search pane.
struct SearchCommands: Commands {
    @FocusedValue(\.searchInVault) private var searchInVault

    var body: some Commands {
        CommandGroup(before: .textEditing) {
            Menu("Find") {
                Button("Search in Vault") { searchInVault?() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(searchInVault == nil)
            }
        }
    }
}
