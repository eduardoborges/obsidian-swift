import AppKit
import VaultKit

/// The text view of both note editors, with Obsidian's formatting commands. The Format menu sends them down the
/// responder chain, so they reach the editor that has the keyboard. A view inside the editor, like a property's field
/// or a table cell, passes them up to it, and the editor turns them down since it doesn't have the keyboard itself.
class MarkdownTextView: NSTextView {
    /// Set while a command or a paired keystroke makes its edits, which the editor's typing rules leave alone.
    private(set) var isPerformingCommand = false
    /// The vault's Auto pair settings, for brackets and Markdown symbols typed here.
    var pairing = EditingRules.Pairing.off
    /// Asked before a typed character pairs or wraps, so the editor's own rule for that keystroke can go first.
    var allowsPairing: (String) -> Bool = { _ in true }
    /// The editor that had the keyboard last, which Edit › Find reaches from the sidebar too.
    static weak var lastFocused: MarkdownTextView?
    var onResignFirstResponder: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            Self.lastFocused = self
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            onResignFirstResponder?()
        }
        return resigned
    }

    // MARK: Typing

    /// Handles typing. A paste arrives another way, and a composed accent arrives with marked text.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        if replacementRange.location == NSNotFound, !hasMarkedText(),
           let typed = (string as? String) ?? (string as? NSAttributedString)?.string, typed.count == 1,
           allowsPairing(typed),
           let change = EditingRules.typing(typed, in: self.string, selection: selectedRange(), pairing: pairing) {
            applyTyping(change)
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func deleteBackward(_ sender: Any?) {
        let caret = selectedRange()
        if caret.length == 0, !hasMarkedText(), let change = EditingRules.deletePair(in: string, at: caret.location, pairing: pairing) {
            applyTyping(change)
            return
        }
        super.deleteBackward(sender)
    }

    /// Makes a keystroke's edits like typing does, with the caret in place before the editor hears of the change, so
    /// the link suggestions see `[[` with the caret inside.
    private func applyTyping(_ change: TextChange) {
        isPerformingCommand = true
        defer { isPerformingCommand = false }
        // The last edit first, so the ranges before it still hold.
        for (index, edit) in change.edits.enumerated().reversed() {
            guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
            textStorage?.replaceCharacters(in: edit.range, with: edit.replacement)
            if index == 0 {
                setSelectedRange(change.selection)
            }
            didChangeText()
        }
        if change.edits.isEmpty {
            setSelectedRange(change.selection)
        }
    }

    // MARK: Inline styles

    @objc func formatBold(_ sender: Any?) {
        toggle(.bold, actionName: "Bold")
    }

    @objc func formatItalic(_ sender: Any?) {
        toggle(.italic, actionName: "Italic")
    }

    @objc func formatStrikethrough(_ sender: Any?) {
        toggle(.strikethrough, actionName: "Strikethrough")
    }

    @objc func formatHighlight(_ sender: Any?) {
        toggle(.highlight, actionName: "Highlight")
    }

    @objc func formatCode(_ sender: Any?) {
        toggle(.code, actionName: "Code")
    }

    @objc func insertMarkdownLink(_ sender: Any?) {
        perform("Insert Link") { MarkdownFormatting.insertLink(in: $0, selection: $1) }
    }

    // MARK: Lines

    /// The sender's tag is the level, from 1 to 6, and 0 is Body.
    @objc func formatHeading(_ sender: Any?) {
        let level = (sender as? NSMenuItem)?.tag ?? 0
        let style: MarkdownFormatting.LineStyle = level == 0 ? .body : .heading(level)
        perform(level == 0 ? "Body" : "Heading \(level)") { MarkdownFormatting.toggle(style, in: $0, selection: $1) }
    }

    @objc func formatBulletList(_ sender: Any?) {
        perform("Bullet List") { MarkdownFormatting.toggle(.bulletList, in: $0, selection: $1) }
    }

    @objc func formatNumberedList(_ sender: Any?) {
        perform("Numbered List") { MarkdownFormatting.toggle(.numberedList, in: $0, selection: $1) }
    }

    @objc func formatQuote(_ sender: Any?) {
        perform("Quote") { MarkdownFormatting.toggle(.quote, in: $0, selection: $1) }
    }

    @objc func toggleChecklist(_ sender: Any?) {
        perform("Toggle Checklist") { MarkdownFormatting.toggleChecklist(in: $0, selection: $1) }
    }

    @objc func insertCallout(_ sender: Any?) {
        perform("Insert Callout") { MarkdownFormatting.insertCallout(in: $0, selection: $1) }
    }

    @objc func insertHorizontalRule(_ sender: Any?) {
        perform("Insert Horizontal Rule") { MarkdownFormatting.insertRule(in: $0, selection: $1) }
    }

    @objc func deleteLine(_ sender: Any?) {
        perform("Delete Line") { MarkdownFormatting.deleteLines(in: $0, selection: $1) }
    }

    private func toggle(_ style: MarkdownFormatting.InlineStyle, actionName: String) {
        perform(actionName) { MarkdownFormatting.toggle(style, in: $0, selection: $1) }
    }

    /// Makes the change as one Undo step and selects what it says. Beeps when this view doesn't have the keyboard,
    /// or the command has nothing to act on.
    private func perform(_ actionName: String, _ change: (String, NSRange) -> TextChange?) {
        guard window?.firstResponder === self, isEditable, !hasMarkedText(),
              let change = change(string, selectedRange()) else {
            NSSound.beep()
            return
        }
        if !change.edits.isEmpty {
            guard applyCommandEdits(change.edits, actionName: actionName) else {
                NSSound.beep()
                return
            }
        }
        setSelectedRange(change.selection)
        scrollRangeToVisible(change.selection)
    }

    private func applyCommandEdits(_ edits: [TextEdit], actionName: String) -> Bool {
        isPerformingCommand = true
        defer { isPerformingCommand = false }
        return applyEdits(edits, to: string, actionName: actionName)
    }

    // MARK: Copy and Cut

    /// With nothing selected, Copy takes the caret's line, as in Obsidian.
    override func copy(_ sender: Any?) {
        guard selectedRange().length == 0, !string.isEmpty else {
            super.copy(sender)
            return
        }
        guard let line = caretLine else {
            NSSound.beep()
            return
        }
        writeToPasteboard(line)
    }

    /// With nothing selected, Cut takes the caret's line, as in Obsidian.
    override func cut(_ sender: Any?) {
        guard selectedRange().length == 0, !string.isEmpty, !hasMarkedText() else {
            super.cut(sender)
            return
        }
        guard let line = caretLine else {
            NSSound.beep()
            return
        }
        writeToPasteboard(line)
        if applyCommandEdits([TextEdit(range: line, replacement: "")], actionName: "Cut") {
            setSelectedRange(NSRange(location: line.location, length: 0))
        }
    }

    /// The caret's line with its break, or nil on the empty line after the note's last break, where Copy would
    /// empty the pasteboard.
    private var caretLine: NSRange? {
        let line = MarkdownFormatting.lineRange(at: selectedRange().location, in: string)
        return line.length > 0 ? line : nil
    }

    private func writeToPasteboard(_ range: NSRange) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString((string as NSString).substring(with: range), forType: .string)
    }

    /// The text view turns Copy and Cut off without a selection, which would keep the line commands from running.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        lineCommandIsEnabled(item.action) ?? super.validateUserInterfaceItem(item)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        lineCommandIsEnabled(menuItem.action) ?? super.validateMenuItem(menuItem)
    }

    private func lineCommandIsEnabled(_ action: Selector?) -> Bool? {
        guard selectedRange().length == 0 else { return nil }
        switch action {
        case #selector(copy(_:)): return caretLine != nil
        case #selector(cut(_:)): return caretLine != nil && isEditable
        default: return nil
        }
    }
}
