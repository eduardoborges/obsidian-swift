import AppKit
import SwiftUI

/// Edit › Paste and Match Style, which pastes the text on the pasteboard without converting HTML, as in Obsidian.
/// Its ⇧⌘V exists only while a note is being edited.
struct PasteCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Button("Paste and Match Style") { FormatCommands.send(#selector(NSTextView.pasteAsPlainText(_:))) }
                .keyboardShortcut(isEditingNote ? KeyboardShortcut("v", modifiers: [.command, .shift]) : nil)
                .disabled(!isEditingNote)
        }
    }

    private var isEditingNote: Bool {
        vault.openNote != nil && vault.mode == .editing && !vault.isShowingQuickOpen
    }
}
