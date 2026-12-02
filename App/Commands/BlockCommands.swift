import AppKit
import SwiftUI

/// Edit › Move Line Up (⇧⌘↑), Move Line Down (⇧⌘↓) and Duplicate Line (⌘D), Notion's block shortcuts, for the note
/// editor that has the keyboard, including a canvas text card's. The shortcuts exist only while it does: in a note
/// editor they replace the text view's select to start and end of document, and anywhere else ⌘D stays with the
/// canvas's Duplicate.
struct BlockCommands: Commands {
    let vault: VaultModel

    var body: some Commands {
        CommandGroup(after: .pasteboard) {
            Section {
                item("Move Line Up", #selector(MarkdownTextView.moveLinesUp(_:)), KeyboardShortcut(.upArrow, modifiers: [.command, .shift]))
                item("Move Line Down", #selector(MarkdownTextView.moveLinesDown(_:)), KeyboardShortcut(.downArrow, modifiers: [.command, .shift]))
                item("Duplicate Line", #selector(MarkdownTextView.duplicateLines(_:)), KeyboardShortcut("d"))
            }
        }
    }

    private var isEnabled: Bool {
        NoteEditorFocus.shared.hasKeyboard && !vault.isShowingQuickOpen
    }

    private func item(_ title: String, _ action: Selector, _ shortcut: KeyboardShortcut) -> some View {
        Button(title) {
            // Sent straight to the editor, which keeps the keyboard even while its window isn't key.
            guard let editor = NoteEditorFocus.shared.editor, NSApp.sendAction(action, to: editor, from: nil) else {
                NSSound.beep()
                return
            }
        }
        .keyboardShortcut(isEnabled ? shortcut : nil)
        .disabled(!isEnabled)
    }
}
