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

    /// Sends the action to the editor with the keyboard in `window`, or to the note's editor there when the keyboard is
    /// in the sidebar or a field, as Obsidian's ⌘F searches the open note from anywhere in the window.
    static func perform(_ action: NSTextFinder.Action, in window: NSWindow? = NSApp.keyWindow) {
        // The text view reads the action from the sender's tag.
        let sender = NSMenuItem()
        sender.tag = action.rawValue
        let firstResponder = window?.firstResponder
        if let editor = firstResponder as? MarkdownTextView ?? editor(withBarHolding: firstResponder) {
            editor.performTextFinderAction(sender)
            return
        }
        guard let editor = MarkdownTextView.lastFocused, let window, editor.window === window else {
            NSSound.beep()
            return
        }
        window.makeFirstResponder(editor)
        editor.performTextFinderAction(sender)
    }

    /// The editor whose find bar holds `responder`, as the bar's search and replace fields do while typed in. Find
    /// Next from there leaves the keyboard in the field, so typing goes on refining the search. A view inside the
    /// note's text, like a property's field, isn't in the bar.
    private static func editor(withBarHolding responder: NSResponder?) -> MarkdownTextView? {
        guard let view = responder as? NSView else { return nil }
        var ancestor = view.superview
        while let current = ancestor {
            if let scrollView = current as? NSScrollView, let editor = scrollView.documentView as? MarkdownTextView {
                return view.isDescendant(of: editor) ? nil : editor
            }
            ancestor = current.superview
        }
        return nil
    }
}
