import SwiftUI
import VaultKit

/// Edit › Insert Template…, Insert Current Date and Insert Current Time, from Obsidian's Templates core plugin.
/// They show while the plugin is on and work in the editor, where there's a caret.
struct TemplateCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            if vault.templatesAreOn {
                Section {
                    Button("Insert Template…") { vault.isChoosingTemplate = true }
                        .disabled(!vault.canInsertInNote)
                    Button("Insert Current Date") { vault.insertCurrentDate() }
                        .disabled(!vault.canInsertInNote)
                    Button("Insert Current Time") { vault.insertCurrentTime() }
                        .disabled(!vault.canInsertInNote)
                }
            }
        }
    }
}
