import SwiftUI

/// View › Show Backlinks and the other side panes: each opens the inspector on that pane.
struct PaneCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            ForEach(InspectorPane.allCases) { pane in
                Button("Show \(pane.title)") { vault.show(pane) }
                    .keyboardShortcut(pane.shortcut, modifiers: [.command, .control])
                    .disabled(vault.root == nil)
            }
            Divider()
        }
    }
}

/// Edit › Move Section Up and Down, for the heading selected in the outline, which a drag can move too.
struct OutlineCommands: Commands {
    @FocusedValue(\.moveSectionUp) private var moveUp
    @FocusedValue(\.moveSectionDown) private var moveDown

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("Move Section Up") { moveUp?() }
                .keyboardShortcut(moveUp == nil ? nil : KeyboardShortcut(.upArrow, modifiers: [.command, .option]))
                .disabled(moveUp == nil)
            Button("Move Section Down") { moveDown?() }
                .keyboardShortcut(moveDown == nil ? nil : KeyboardShortcut(.downArrow, modifiers: [.command, .option]))
                .disabled(moveDown == nil)
        }
    }
}
