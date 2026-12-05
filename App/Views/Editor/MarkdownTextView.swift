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
    /// The vault's Convert pasted HTML to Markdown setting, which Paste follows.
    var convertsPastedHTML = false
    /// The selection that the composition in progress replaced, so the character it commits can pair with it or wrap
    /// it. Nil when no composition is in progress, or when it replaced some other range.
    private var compositionReplaced: String?
    /// The editor that had the keyboard last, which Edit › Find reaches from the sidebar too.
    static weak var lastFocused: MarkdownTextView?
    var onResignFirstResponder: (() -> Void)?
    /// False for a base's YAML, which isn't a note: the line commands leave it alone, and a pasted web address goes in
    /// as plain text.
    var isNoteEditor = true
    /// The editor's analysis of the note, while it's caught up with the text.
    var currentAnalysis: () -> LivePreviewTracker? = { nil }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            Self.lastFocused = self
            if isNoteEditor {
                NoteEditorFocus.shared.editorTookKeyboard(self)
            }
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            NoteEditorFocus.shared.editorLostKeyboard(self)
            onResignFirstResponder?()
        }
        return resigned
    }

    /// A view removed from its window while it has the keyboard never gets `resignFirstResponder`.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            NoteEditorFocus.shared.editorLostKeyboard(self)
            lastUndoManager = undoManager
        }
        super.viewWillMove(toWindow: newWindow)
    }

    /// The Undo stack this text view had in its window, for `removeUndoSteps` once it's out of the window.
    private weak var lastUndoManager: UndoManager?

    // MARK: Typing

    /// What the keystroke being handled types, while it makes its edits. Nil for any other edit: a deletion, a paste,
    /// a drop, Undo or Redo.
    private(set) var keystroke: String?

    /// Makes `edits` count as the keystroke that typed `typed`, for an edit the editor puts off until the keystroke is
    /// over.
    func asKeystroke(_ typed: String?, _ edits: () -> Void) {
        let outer = keystroke
        keystroke = typed
        defer { keystroke = outer }
        edits()
    }

    /// Handles typing. A paste arrives another way. A dead key's character or a composed accent arrives as marked
    /// text first.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        let outer = keystroke
        keystroke = typed
        defer { keystroke = outer }
        if hasMarkedText() {
            let replaced = compositionReplaced
            compositionReplaced = nil
            if let replaced, commitPaired(typed, replacing: replaced, replacementRange: replacementRange) {
                return
            }
        } else if replacementRange.location == NSNotFound, typed.count == 1, allowsPairing(typed),
                  let change = EditingRules.typing(typed, in: self.string, selection: selectedRange(), pairing: pairing) {
            applyTyping(change)
            return
        }
        super.insertText(string, replacementRange: replacementRange)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        if !hasMarkedText() {
            let selection = self.selectedRange()
            compositionReplaced = replacementRange.location == NSNotFound ? (self.string as NSString).substring(with: selection) : nil
        }
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        if !hasMarkedText() {
            compositionReplaced = nil
        }
    }

    override func unmarkText() {
        super.unmarkText()
        compositionReplaced = nil
    }

    /// Commits a dead key's quote or backtick the way typing it would pair or wrap, measured against the text and
    /// selection from before the composition. A dead key followed by a key it doesn't combine with commits both
    /// characters at once, as in `"t`, and they go in as if typed one after the other.
    private func commitPaired(_ typed: String, replacing replaced: String, replacementRange: NSRange) -> Bool {
        let marked = markedRange()
        guard replacementRange.location == NSNotFound || replacementRange == marked else { return false }
        let markedText = (string as NSString).substring(with: marked)
        let includesNextKey = typed.count == 2 && markedText.count == 1 && typed.first == markedText.first
        guard typed.count == 1 || includesNextKey, let key = typed.first.map(String.init), allowsPairing(key),
              let change = EditingRules.committing(key, over: marked, replacing: replaced, in: string, pairing: pairing) else {
            return false
        }
        // Ends the composition first, so the editor treats the edit as typing and not as marked text.
        unmarkText()
        applyTyping(change)
        if includesNextKey {
            insertText(String(typed.dropFirst()), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        return true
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
    func applyTyping(_ change: TextChange) {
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

    func applyCommandEdits(_ edits: [TextEdit], actionName: String, selecting selection: NSRange? = nil) -> Bool {
        isPerformingCommand = true
        defer { isPerformingCommand = false }
        return applyEdits(edits, to: string, actionName: actionName, selecting: selection.map { [$0] })
    }

    // MARK: Paste

    override func paste(_ sender: Any?) {
        paste(from: .general)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        pasteAsPlainText(from: .general)
    }

    /// Edit › Paste from any pasteboard, so the debug driver can paste without touching the clipboard.
    @objc(pasteFromPasteboard:) dynamic func paste(from pasteboard: NSPasteboard) {
        let analysis = pasteAnalysis()
        pasteText(pasteKind(on: pasteboard, analysis: analysis), from: pasteboard, analysis: analysis)
    }

    /// What a paste checks the note against: the editor's analysis, or a fresh one while that lags behind the text, as
    /// it does while an accent is being typed.
    func pasteAnalysis() -> LivePreviewTracker {
        let text = string as NSString
        if let analysis = currentAnalysis(), analysis.length == text.length {
            return analysis
        }
        return LivePreviewTracker(text)
    }

    /// What Paste adds from `pasteboard` over the selection, with any HTML on it converted when the setting is on,
    /// except inside a link, an embed, code or the properties (see `AttachmentImporter.paste(_:over:in:analysis:)`).
    func pasteKind(on pasteboard: NSPasteboard, analysis: LivePreviewTracker) -> AttachmentImporter.Paste? {
        let kind = AttachmentInserter.paste(from: pasteboard, convertingHTML: convertsPastedHTML)
        return AttachmentImporter.paste(kind, over: selectedRange(), in: string, analysis: analysis)
    }

    /// Pastes the text from `pasteboard` that `kind` stands for. A web address pasted over selected text links that
    /// text, even when the browser added HTML. Otherwise HTML that `pasteKind` converted goes in as Markdown, and
    /// anything else goes in as the text view's own Paste puts it.
    func pasteText(_ kind: AttachmentImporter.Paste?, from pasteboard: NSPasteboard, analysis: LivePreviewTracker) {
        if let link = pastedLink(kind, from: pasteboard, analysis: analysis) {
            insertPasted(link)
        } else if case .markdown(let markdown) = kind {
            insertPasted(markdown)
        } else if readSelection(from: pasteboard) {
            undoManager?.setActionName("Paste")
        }
    }

    /// The link to put in place of the selection, when the pasteboard holds a web address and nothing that pastes as a
    /// file or picture (see `LinkPaste`).
    private func pastedLink(_ kind: AttachmentImporter.Paste?, from pasteboard: NSPasteboard, analysis: LivePreviewTracker) -> String? {
        switch kind {
        case .files?, .picture?: return nil
        default: break
        }
        guard isNoteEditor, let pasted = pasteboard.string(forType: .string) ?? Self.webAddress(on: pasteboard) else { return nil }
        return LinkPaste.link(pasting: pasted, in: string, selection: selectedRange(), analysis: analysis)
    }

    /// Puts `text` in for the selection as one Undo step, with the caret after it.
    private func insertPasted(_ text: String) {
        if hasMarkedText() {
            unmarkText()
        }
        let range = selectedRange()
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: text) else { return }
        textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: typingAttributes))
        didChangeText()
        undoManager?.setActionName("Paste")
        let caret = NSRange(location: range.location + (text as NSString).length, length: 0)
        setSelectedRange(caret)
        scrollRangeToVisible(caret)
    }

    /// Paste and Match Style from any pasteboard. Like the text view's own, it reads only the text.
    @objc(pasteAsPlainTextFromPasteboard:) func pasteAsPlainText(from pasteboard: NSPasteboard) {
        if let type = pasteboard.availableType(from: [.string]), readSelection(from: pasteboard, type: type) {
            undoManager?.setActionName("Paste")
        }
    }

    // MARK: Drag and drop

    /// Set for a base's YAML, which takes dropped text as it comes.
    var dropsPlainText = false

    /// The text types a drop reads, each under its modern and its older pasteboard name, since the text view picks a
    /// drag's type among the older names. Rich text is read as HTML, which is how Obsidian gets it on a Mac.
    static let textDragTypes: [NSPasteboard.PasteboardType] = [
        .string, .init("NSStringPboardType"), .URL, .init("Apple URL pasteboard type"), .html, .init("Apple HTML pasteboard type"),
        .rtf, .init("NeXT Rich Text Format v1.0 pasteboard type"), markdownType,
    ]
    static let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")

    static func holdsFileURLs(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    /// Where something dropped at `point`, in this view's coordinates, goes. Nil where nothing can go.
    func dropIndex(at point: NSPoint) -> Int? {
        let index = characterIndexForInsertion(at: point)
        return index == NSNotFound ? nil : min(index, (string as NSString).length)
    }

    /// The tables drawn as grids. Dropped text under one goes on a line of its own.
    var drawnTables: [LivePreview.TableSpan] { [] }

    /// The folds the editor has folded, which the line moves carry and jump over whole.
    var foldedLines: [FoldRanges.Fold] { [] }

    /// The folds the editor keeps without hiding their lines, which the line moves keep or unfold.
    var keptFolds: [FoldRanges.Fold] { [] }

    /// Takes this text view's steps off the window's Undo stack, where they'd act on it after it's gone, as after
    /// a switch to reading view.
    func removeUndoSteps() {
        guard let undoManager = undoManager ?? lastUndoManager else { return }
        breakUndoCoalescing()
        undoManager.removeAllActions(withTarget: self)
        if let textStorage {
            undoManager.removeAllActions(withTarget: textStorage)
        }
    }

    /// Folds `folds` again as they are, after a line move or a copy put their lines in a new place, or Undo or Redo of
    /// one brought back the text they were folded in.
    func restoreFolds(_ folds: [FoldRanges.Fold]) {}

    /// Text goes in where it's dropped (see `dropText`). Drags of files are left to the text view.
    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        guard !Self.holdsFileURLs(dragInfo.draggingPasteboard) else { return super.dragOperation(for: dragInfo, type: type) }
        return textDrop(for: dragInfo)?.operation ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard !Self.holdsFileURLs(sender.draggingPasteboard) else { return super.performDragOperation(sender) }
        return dropText(sender, asPlainText: NSEvent.modifierFlags.contains(.shift))
    }

    /// When a drag ends in a move, the text view deletes the text it dragged. A drop here already moved it in the same
    /// Undo step, and a drop anywhere else copies it, as in Obsidian.
    override func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        super.draggingSession(session, endedAt: screenPoint, operation: operation.isEmpty ? [] : .copy)
    }

    /// What dropping the drag's text would do: the operation, where the text goes and the selected ranges it moves.
    private struct TextDropPlan {
        let operation: NSDragOperation
        let index: Int
        let moved: [NSRange]
    }

    /// Nil where the drag's text can't go. Text dragged from this view moves, unless Option narrows the drag to Copy. A
    /// drop on the moved text would change nothing, so it's refused and the drag slides back. Text from another app or
    /// another text view is copied. Drags from the app's other views, such as a kanban card, carry the app's own
    /// markers and are refused.
    private func textDrop(for info: NSDraggingInfo) -> TextDropPlan? {
        let pasteboard = info.draggingPasteboard
        guard isEditable, pasteboard.availableType(from: Self.textDragTypes) != nil,
              let index = dropIndex(at: convert(info.draggingLocation, from: nil)) else { return nil }
        let allowed = info.draggingSourceOperationMask
        switch info.draggingSource {
        case let source as NSTextView where source === self:
            // A link dragged from here carries its address rather than the selection.
            guard let moved = draggedRanges(on: pasteboard), let text = pasteboard.string(forType: .string) else { return nil }
            // The text view's own drag allows Copy and Generic, and Option leaves only Copy.
            if allowed.contains(.generic) {
                guard TextDrop.edit(inserting: text, at: index, moving: moved, in: string as NSString) != nil else { return nil }
                return TextDropPlan(operation: .generic, index: index, moved: moved)
            }
            return allowed.contains(.copy) ? TextDropPlan(operation: .copy, index: index, moved: []) : nil
        case nil, is NSTextView:
            let operation = [NSDragOperation.copy, .generic].first { allowed.contains($0) }
            return operation.map { TextDropPlan(operation: $0, index: index, moved: []) }
        default:
            return nil
        }
    }

    /// The selection, when the drag holds its text, as the text view's own drag of it does.
    private func draggedRanges(on pasteboard: NSPasteboard) -> [NSRange]? {
        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        let text = string as NSString
        guard !ranges.isEmpty, pasteboard.string(forType: .string) == ranges.map(text.substring(with:)).joined() else { return nil }
        return ranges
    }

    /// Puts the drag's text where it was dropped, as one Undo step, and gives this view the keyboard. Text dragged
    /// within the view moves. Anything else goes in as `TextDrop.content` reads it: Markdown, HTML as Markdown while
    /// the setting is on, a web address as a link, or the plain text. `asPlainText` takes the plain text whatever else
    /// the drag holds. Returns false when nothing went in.
    func dropText(_ info: NSDraggingInfo, asPlainText: Bool) -> Bool {
        guard let plan = textDrop(for: info) else { return false }
        let pasteboard = info.draggingPasteboard
        let content = TextDrop.content(
            plainText: pasteboard.string(forType: .string), markdown: pasteboard.string(forType: Self.markdownType),
            html: Self.html(on: pasteboard), url: Self.webAddress(on: pasteboard),
            convertsHTML: convertsPastedHTML, asPlainText: asPlainText || dropsPlainText
        )
        guard let content, !hasMarkedText(),
              let drop = TextDrop.edit(inserting: content.string, at: plan.index, moving: plan.moved, in: string as NSString, tables: drawnTables)
        else { return false }
        window?.makeFirstResponder(self)
        // Plain text stays selected, as CodeMirror leaves it, and Markdown leaves the caret after it, like a paste.
        let selection = if case .text = content { drop.dropped } else { NSRange(location: NSMaxRange(drop.dropped), length: 0) }
        isPerformingCommand = true
        defer { isPerformingCommand = false }
        guard applyEdits(drop.edits, to: string, actionName: plan.moved.isEmpty ? "Drop" : "Move", selecting: [selection]) else { return false }
        scrollRangeToVisible(selection)
        return true
    }

    /// The drag's HTML, or else its rich text as HTML. Chromium hands a drop to Obsidian this way on a Mac.
    static func html(on pasteboard: NSPasteboard) -> String? {
        if let html = pasteboard.string(forType: .html) {
            return html
        }
        guard let rtf = pasteboard.data(forType: .rtf), let text = NSAttributedString(rtf: rtf, documentAttributes: nil),
              let data = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
        else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The web address a browser's link drag carries. A file's address makes it a file drag.
    static func webAddress(on pasteboard: NSPasteboard) -> String? {
        guard let address = pasteboard.string(forType: .URL), URL(string: address)?.isFileURL != true else { return nil }
        return address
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
        lineCommandIsEnabled(item.action) ?? pasteIsEnabled(item.action) ?? super.validateUserInterfaceItem(item)
    }

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        lineCommandIsEnabled(menuItem.action) ?? pasteIsEnabled(menuItem.action) ?? super.validateMenuItem(menuItem)
    }

    /// The text view turns Paste off for HTML that comes without plain text, which this editor can convert.
    private func pasteIsEnabled(_ action: Selector?) -> Bool? {
        guard action == #selector(paste(_:)), isEditable, convertsPastedHTML,
              NSPasteboard.general.availableType(from: [.html]) != nil else { return nil }
        return true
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
