import AppKit
import SwiftUI
import VaultKit

/// The Format menu's Markdown commands, as in Obsidian's editor menu, and Edit › Delete Line. They go down the
/// responder chain to the note editor that has the keyboard, in either view of the text. Their shortcuts exist only
/// while a note or a canvas text card is being edited, so ⌘B or ⌘K never take a key from the board or a PDF.
struct FormatCommands: Commands {
    let vault: VaultModel
    @FocusedValue(\.canvasViewer) private var canvas

    var body: some Commands {
        CommandGroup(after: .textFormatting) {
            Section {
                item("Bold", #selector(MarkdownTextView.formatBold(_:)), shortcut: "b")
                item("Italic", #selector(MarkdownTextView.formatItalic(_:)), shortcut: "i")
                item("Strikethrough", #selector(MarkdownTextView.formatStrikethrough(_:)))
                item("Highlight", #selector(MarkdownTextView.formatHighlight(_:)))
                item("Code", #selector(MarkdownTextView.formatCode(_:)))
            }
            Section {
                item("Insert Link", #selector(MarkdownTextView.insertMarkdownLink(_:)), shortcut: "k")
            }
            Section {
                Menu("Heading") {
                    ForEach(1...6, id: \.self) { level in
                        item("Heading \(level)", #selector(MarkdownTextView.formatHeading(_:)), tag: level)
                    }
                    Divider()
                    item("Body", #selector(MarkdownTextView.formatHeading(_:)), tag: 0)
                }
                item("Bullet List", #selector(MarkdownTextView.formatBulletList(_:)))
                item("Numbered List", #selector(MarkdownTextView.formatNumberedList(_:)))
                item("Toggle Checklist", #selector(MarkdownTextView.toggleChecklist(_:)), shortcut: "l")
                // The same command on Notion's shortcut for checking a to-do, since a menu item holds one shortcut.
                item("Toggle Checkbox Status", #selector(MarkdownTextView.toggleChecklist(_:)), shortcut: KeyboardShortcut(.return, modifiers: .command))
                item("Quote", #selector(MarkdownTextView.formatQuote(_:)))
            }
            Section {
                item("Insert Callout", #selector(MarkdownTextView.insertCallout(_:)))
                Menu("Callout Type") {
                    ForEach(Array(CalloutType.menu.enumerated()), id: \.offset) { index, type in
                        item(type.capitalized, #selector(MarkdownTextView.setCalloutType(_:)), tag: index)
                    }
                }
                item("Insert Horizontal Rule", #selector(MarkdownTextView.insertHorizontalRule(_:)))
            }
        }
        CommandGroup(after: .pasteboard) {
            item("Delete Line", #selector(MarkdownTextView.deleteLine(_:)), shortcut: KeyboardShortcut("k", modifiers: [.command, .shift]))
        }
    }

    /// A note is open in the editor, as Markdown or in the visual editor, or a canvas text card is being edited.
    private var canFormat: Bool {
        (vault.openNote != nil && vault.mode == .editing || canvas?.isEditingCard == true) && !vault.isShowingQuickOpen
    }

    private func item(_ title: String, _ action: Selector, shortcut key: KeyEquivalent? = nil, tag: Int = 0) -> some View {
        item(title, action, shortcut: key.map { KeyboardShortcut($0) }, tag: tag)
    }

    private func item(_ title: String, _ action: Selector, shortcut: KeyboardShortcut?, tag: Int = 0) -> some View {
        Button(title) { Self.send(action, tag: tag) }
            .keyboardShortcut(canFormat ? shortcut : nil)
            .disabled(!canFormat)
    }

    /// The menu item stands in as the sender, since some commands read its tag.
    static func send(_ action: Selector, tag: Int = 0) {
        let sender = NSMenuItem()
        sender.tag = tag
        if !NSApp.sendAction(action, to: nil, from: sender) {
            NSSound.beep()
        }
    }
}
