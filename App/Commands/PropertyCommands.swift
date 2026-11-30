import SwiftUI

extension FocusedValues {
    /// Set while the note's properties panel can show, in the editor or in reading view.
    @Entry var propertiesPanel: PropertiesPanelModel?
}

/// Edit › Add Property, with Obsidian's shortcut, ⌘;.
struct PropertyCommands: Commands {
    @FocusedValue(\.propertiesPanel) private var panel

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Add Property") { panel?.addProperty() }
                .keyboardShortcut(";")
                .disabled(panel == nil || panel?.properties.problem != nil)
        }
    }
}
