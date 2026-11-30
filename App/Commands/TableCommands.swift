import AppKit
import SwiftUI
import VaultKit

/// Format › Insert Table, for the note in the visual editor, and Format › Table, the actions of a table cell's context
/// menu for the cell being edited.
struct TableCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.selectedEmbed) private var selectedEmbed

    var body: some Commands {
        CommandGroup(after: .textFormatting) {
            Section {
                Button("Insert Table") {
                    // Only the visual editor, when it has the keyboard, has a caret to put the table at.
                    if !NSApp.sendAction(#selector(LiveTextView.insertTable(_:)), to: nil, from: nil) {
                        NSSound.beep()
                    }
                }
                .disabled(!canInsertTable)
                Menu("Table") {
                    let cell = selectedEmbed?.table
                    ForEach(Array(TableAction.groups.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Divider()
                        }
                        ForEach(group, id: \.self) { action in
                            if let alignment = action.alignment {
                                Toggle(action.title, isOn: Binding(
                                    get: { cell?.alignment == alignment },
                                    set: { _ in cell?.perform(action) }
                                ))
                                .disabled(cell?.isEnabled(action) != true)
                            } else {
                                Button(action.title) { cell?.perform(action) }
                                    .disabled(cell?.isEnabled(action) != true)
                            }
                        }
                    }
                }
                .disabled(selectedEmbed?.table == nil)
            }
        }
    }

    private var canInsertTable: Bool {
        vault.openNote != nil && vault.mode == .editing && !vault.showsMarkdownSource && !vault.isShowingQuickOpen
    }
}
