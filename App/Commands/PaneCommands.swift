import SwiftUI
import VaultKit

/// View › Show Backlinks and the other side panes, each of which opens the inspector on that pane, and the options
/// the Tags and All properties panes keep in their own menus.
struct PaneCommands: Commands {
    let vault: VaultModel
    @AppStorage(TagsPane.orderKey) private var tagOrder = PaneSortOrder.frequency
    @AppStorage(TagsPane.showsNestedKey) private var showsNestedTags = true
    @AppStorage(AllPropertiesPane.orderKey) private var propertyOrder = PaneSortOrder.frequency
    @FocusedValue(\.expandAllTags) private var expandAllTags
    @FocusedValue(\.collapseAllTags) private var collapseAllTags

    var body: some Commands {
        CommandGroup(before: .sidebar) {
            ForEach(InspectorPane.allCases) { pane in
                Button("Show \(pane.title)") { vault.show(pane) }
                    .keyboardShortcut(pane.shortcut, modifiers: [.command, .control])
                    .disabled(vault.root == nil)
            }
            Menu("Tags Pane") {
                PaneSortPicker(order: $tagOrder)
                Toggle("Show Nested Tags", isOn: $showsNestedTags)
                Divider()
                Button("Expand All") { expandAllTags?() }
                    .disabled(expandAllTags == nil)
                Button("Collapse All") { collapseAllTags?() }
                    .disabled(collapseAllTags == nil)
            }
            Menu("All Properties Pane") {
                PaneSortPicker(order: $propertyOrder)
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
