import AppKit
import SwiftUI
import VaultKit

/// Format › Insert Table, for the note or canvas text card in the visual editor, and Format › Table, the actions of a
/// table cell's context menu for the cell being edited. Its Edit Cell starts editing in the grid from a selected table
/// or from the caret in a table's Markdown, so the keyboard alone reaches the cells and their actions.
struct TableCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.selectedEmbed) private var selectedEmbed
    @FocusedValue(\.canvasViewer) private var canvas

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
                    Button("Edit Cell") { selectedEmbed?.editCell?() }
                        .disabled(selectedEmbed?.editCell == nil)
                    Divider()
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
                .disabled(selectedEmbed?.table == nil && selectedEmbed?.editCell == nil)
            }
        }
    }

    private var canInsertTable: Bool {
        (vault.openNote != nil && vault.mode == .editing || canvas?.isEditingCard == true) && !vault.showsMarkdownSource
            && !vault.isShowingQuickOpen
    }
}
