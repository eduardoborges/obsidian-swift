import SwiftUI
import VaultKit

extension FocusedValues {
    /// Set while the note's properties panel can show, in the editor or in reading view.
    @Entry var propertiesPanel: PropertiesPanelModel?
}

/// Edit › Add Property, with Obsidian's shortcut, ⌘;, then the commands the menu on a property's name has, for
/// the property whose field has the keyboard.
struct PropertyCommands: Commands {
    @FocusedValue(\.propertiesPanel) private var panel

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Add Property") { panel?.addProperty() }
                .keyboardShortcut(";")
                .disabled(panel == nil || panel?.properties.problem != nil)
            Button("Rename Property…") {
                panel?.renaming = panel?.focusedKey
            }
            .disabled(focusedProperty == nil)
            Button("Remove Property") { panel?.removeFocusedProperty() }
                .disabled(focusedProperty == nil)
            Picker("Property Type", selection: typeOfFocusedProperty) {
                ForEach(PropertyType.choices, id: \.self) { type in
                    Text(type.title).tag(type)
                }
            }
            .disabled(focusedProperty.map { PropertyType.fixed(forKey: $0.key) != nil } ?? true)
        }
    }

    private var focusedProperty: FrontmatterProperty? {
        guard let panel, let key = panel.focusedKey else { return nil }
        return panel.properties[key]
    }

    private var typeOfFocusedProperty: Binding<PropertyType> {
        Binding(
            get: { focusedProperty.flatMap { property in panel?.type(of: property) } ?? .text },
            set: { type in
                if let panel, let key = panel.focusedKey {
                    panel.setType(type, of: key)
                }
            }
        )
    }
}
