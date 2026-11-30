import SwiftUI

/// View › Toggle Fold, Fold All Headings and Lists and Unfold All, for the note on screen. They have no shortcut,
/// as in Obsidian.
struct FoldCommands: Commands {
    @FocusedValue(\.noteFolding) private var folding

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Section {
                Button("Toggle Fold") { folding?.toggleAtCaret?() }
                    .disabled(folding?.toggleAtCaret == nil)
                Button("Fold All Headings and Lists") { folding?.foldAll?() }
                    .disabled(folding?.foldAll == nil)
                Button("Unfold All") { folding?.unfoldAll?() }
                    .disabled(folding?.unfoldAll == nil)
            }
        }
    }
}
