import SwiftUI

/// View › Toggle Fold, Fold All Headings and Lists and Unfold All, for the note on screen. They have no shortcut,
/// as in Obsidian.
struct FoldCommands: Commands {
    @FocusedValue(\.noteFolding) private var folding

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Section {
                // The editor and reading view each set all three, so a note that can fold enables them.
                Button("Toggle Fold") { folding?.toggleFold?() }
                    .disabled(folding == nil)
                Button("Fold All Headings and Lists") { folding?.foldAll?() }
                    .disabled(folding == nil)
                Button("Unfold All") { folding?.unfoldAll?() }
                    .disabled(folding == nil)
            }
        }
    }
}
