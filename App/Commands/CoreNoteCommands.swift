import SwiftUI
import VaultKit

/// File › Open Today's Daily Note and New Unique Note, shown while their core plugins are on in the vault's
/// `core-plugins.json`, as Obsidian shows their commands.
struct CoreNoteCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Section {
                if vault.config.corePlugins.isEnabled(CorePlugins.dailyNotes) {
                    Button("Open Today's Daily Note") { vault.openDailyNote() }
                        .disabled(isUnavailable)
                }
                if vault.config.corePlugins.isEnabled(CorePlugins.uniqueNotes) {
                    Button("New Unique Note") { vault.createUniqueNote() }
                        .disabled(isUnavailable)
                }
            }
        }
    }

    private var isUnavailable: Bool {
        vault.root == nil || vault.isShowingQuickOpen
    }
}
