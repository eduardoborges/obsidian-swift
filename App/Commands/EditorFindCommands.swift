import AppKit
import SwiftUI

/// Edit › Find's commands for the note being edited, which open the editor's find bar and step through its matches.
/// Use Selection for Find has no shortcut, since ⌘E switches to reading view. While a PDF has the keyboard, its own
/// Find takes ⌘F and ⌘G, so these have no shortcuts then.
struct EditorFindButtons: View {
    let isEnabled: Bool

    var body: some View {
        item("Find…", .showFindInterface, KeyboardShortcut("f"))
        item("Find and Replace…", .showReplaceInterface, KeyboardShortcut("f", modifiers: [.command, .option]))
        item("Find Next", .nextMatch, KeyboardShortcut("g"))
        item("Find Previous", .previousMatch, KeyboardShortcut("g", modifiers: [.command, .shift]))
        item("Use Selection for Find", .setSearchString, nil)
    }

    private func item(_ title: String, _ action: NSTextFinder.Action, _ shortcut: KeyboardShortcut?) -> some View {
        Button(title) { Self.perform(action) }
            .keyboardShortcut(isEnabled ? shortcut : nil)
            .disabled(!isEnabled)
    }

    /// Sends the action to the editor with the keyboard, or to the note's editor when the keyboard is in the sidebar
    /// or a field, as Obsidian's ⌘F searches the open note from anywhere in the window.
    static func perform(_ action: NSTextFinder.Action) {
        // The text view reads the action from the sender's tag.
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        if let editor = NSApp.keyWindow?.firstResponder as? MarkdownTextView {
            editor.performTextFinderAction(sender)
            return
        }
        guard let editor = MarkdownTextView.lastFocused, let window = editor.window, window === NSApp.keyWindow else {
            NSSound.beep()
            return
        }
        window.makeFirstResponder(editor)
        editor.performTextFinderAction(sender)
    }
}
