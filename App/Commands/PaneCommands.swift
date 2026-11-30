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
