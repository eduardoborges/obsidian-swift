import SwiftUI

/// View › Toggle Fold, Fold All Headings and Lists and Unfold All, for the note on screen. They have no shortcut,
/// as in Obsidian.
struct FoldCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.noteFolding) private var folding

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Section {
                // Reading view has no caret to go by. The commands come from whichever view shows the note, so
                // what enables them is the mode, which the menu sees change.
                Button("Toggle Fold") { folding?.toggleAtCaret?() }
                    .disabled(folding == nil || vault.mode != .editing)
                Button("Fold All Headings and Lists") { folding?.foldAll?() }
                    .disabled(folding == nil)
                Button("Unfold All") { folding?.unfoldAll?() }
                    .disabled(folding == nil)
            }
        }
    }
}
