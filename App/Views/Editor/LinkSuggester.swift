import AppKit
import SwiftUI
import VaultKit

/// Obsidian's link and tag suggestions in the note editors, visual and source alike: typing `[[` lists files and
/// aliases, `[[Note#` the note's headings, `[[Note#^` its blocks, `[[##` and `[[^^` headings and blocks in every
/// note, and a word that starts with `#` the vault's tags. The editor keeps the keyboard. Up and Down move through
/// the rows, Return or Tab picks one, and Escape closes the list and keeps what was typed. As in Obsidian, a bare
/// `[[`, `[[#` or `[[^` starts with no row selected: Return does nothing until Up or Down moves onto a row, and Tab
/// goes to the editor.
///
/// It also runs the editor's `/` menu (see `SlashCommandSuggester`), which follows the text the same way.
@MainActor
final class LinkSuggester {
    private weak var textView: NSTextView?
    private let finder = LinkSuggestionFinder()
    private lazy var list = LinkSuggestionList { [weak self] index in self?.pick(index) }
    /// What the rows are found for. Nil while the list is closed.
    private(set) var context: LinkCompletionContext?
    private var search: Task<Void, Never>?
    /// Set while a pick changes the text, so the edits it makes don't open the list again.
    private var isPicking = false
    let slashMenu = SlashCommandSuggester()

    var vault: VaultModel? {
        get { finder.vault }
        set {
            finder.vault = newValue
            slashMenu.vault = newValue
        }
    }

    var notePath: String {
        get { finder.notePath }
        set { finder.notePath = newValue }
    }

    func attach(_ textView: NSTextView) {
        self.textView = textView
        finder.onCatalogUpdate = { [weak self] in self?.refresh() }
        list.onDismiss = { [weak self] in self?.closeList() }
        slashMenu.attach(textView)
    }

    // MARK: Following the text

    /// After an edit: opens, updates or closes the list for what's now before the caret.
    func textDidChange(isInCode: (Int) -> Bool, isInMath: (Int) -> Bool) {
        // A `/` in a formula is division.
        slashMenu.textDidChange(isInCode: { isInCode($0) || isInMath($0) })
        guard !isPicking else { return }
        update(isInCode: isInCode, opening: true)
    }

    /// After the caret moved: follows it while the list is open, and closes it once the caret leaves the link or tag.
    /// Moving the caret into a link doesn't open the list, as in Obsidian.
    func selectionDidChange(isInCode: (Int) -> Bool) {
        slashMenu.selectionDidChange()
        guard !isPicking, context != nil else { return }
        update(isInCode: isInCode, opening: false)
    }

    private func update(isInCode: (Int) -> Bool, opening: Bool) {
        guard let textView, !textView.hasMarkedText() else {
            closeList()
            return
        }
        let selection = textView.selectedRange()
        let found = selection.length == 0
            ? LinkCompletion.context(in: textView.string, caret: selection.location, isInCode: isInCode)
            : nil
        guard let found, opening || context != nil else {
            closeList()
            return
        }
        guard found != context else { return }
        context = found
        refresh()
    }

    /// Finds the rows for `context` again. The index is an actor and the vault's blocks take a moment, so the rows
    /// come back later, and the list drops rows found for a context that has changed since.
    private func refresh() {
        guard let context, let textView else { return }
        let text = textView.string
        let selectsFirstRow = selectsFirstRow
        search?.cancel()
        search = Task { [weak self] in
            guard let self, let rows = await self.finder.suggestions(for: context, noteText: text, caret: context.range.location),
                  !Task.isCancelled, self.context == context else { return }
            self.list.show(
                rows, for: context, selectsFirstRow: selectsFirstRow, in: self.textView?.window,
                scrollingWith: self.textView?.enclosingScrollView?.contentView
            ) { [weak self] in
                self?.anchor(for: context)
            }
        }
    }

    private var selectsFirstRow: Bool {
        guard let context, let textView else { return true }
        return LinkCompletion.editorListSelectsFirstRow(for: context, in: textView.string, caret: textView.selectedRange().location)
    }

    /// The caret's place at the start of the link or tag, on screen, or nil while it's scrolled out of view.
    private func anchor(for context: LinkCompletionContext) -> NSRect? {
        guard let textView, let window = textView.window else { return nil }
        let start = NSRange(location: context.range.location, length: 0)
        // `firstRect` is in screen coordinates either way, and asking the layout manager would drop a TextKit 2 view
        // to TextKit 1.
        let rect = textView.firstRect(forCharacterRange: start, actualRange: nil)
        let visible = window.convertToScreen(textView.convert(textView.visibleRect, to: nil))
        return visible.intersects(rect.insetBy(dx: 0, dy: -1)) ? rect : nil
    }

    /// Closes the list and the `/` menu. The text stays as typed.
    func close() {
        slashMenu.close()
        closeList()
    }

    /// Closes the list and forgets what it was for.
    private func closeList() {
        search?.cancel()
        search = nil
        context = nil
        finder.forgetNote()
        list.close()
    }

    // MARK: Keys

    /// Up, Down, Return, Tab and Escape while the list shows. Returns false for anything else, which the editor
    /// handles as usual.
    func handle(_ selector: Selector) -> Bool {
        if slashMenu.handle(selector) {
            return true
        }
        guard context != nil, list.isShowing, let key = LinkSuggestionList.Key(selector) else { return false }
        // With only a message on show, the keys that act on rows go to the editor.
        if list.suggestions.isEmpty, key.actsOnRows {
            // Nothing was found and no row starts selected, so Return does nothing, as in Obsidian.
            if key == .return, !selectsFirstRow {
                return true
            }
            closeList()
            return false
        }
        switch key {
        case .up: list.moveSelection(by: -1)
        case .down: list.moveSelection(by: 1)
        case .return:
            if let selection = list.selection {
                pick(selection)
            }
        case .tab:
            // With no row selected, Tab goes to the editor, as in Obsidian.
            guard let selection = list.selection else { return false }
            pick(selection)
        case .escape: closeList()
        }
        return true
    }

    // MARK: Picking

    /// Writes the link or tag for the row at `index` in place of what was typed. A block without an id gets one first:
    /// in the editor for the note being edited, so the id and the link are one step for Undo, or else in its file.
    func pick(_ index: Int) {
        // Rows found for an earlier query could belong to another kind of link than the one typed now.
        guard let context, list.context == context, list.suggestions.indices.contains(index), let textView, let vault,
              let settings = finder.settings else {
            NSSound.beep()
            return
        }
        let suggestion = list.suggestions[index]
        let formatter = LinkFormatter(resolver: vault.resolver, settings: settings)
        let text = textView.string
        var edits: [TextEdit] = []
        var blockID: String?

        if case .block(let block, let file) = suggestion.kind, block.id == nil {
            if isSamePath(file.path, notePath) {
                // The text may have changed since the blocks were listed.
                guard let current = NoteBlocks.locate(block, in: text) else {
                    NSSound.beep()
                    return
                }
                let id = current.id ?? NoteBlocks.newID(avoiding: NoteBlocks.ids(in: text))
                blockID = id
                if current.id == nil {
                    edits.append(NoteBlocks.edit(adding: id, to: current, in: text))
                }
            } else {
                do {
                    blockID = try NoteBlocks.addID(to: block, inNoteAt: file.url)
                    vault.didWriteFile()
                } catch NoteBlockError.notFound {
                    vault.errorMessage = "“\(file.name)” changed, and the block isn't there anymore."
                    closeList()
                    return
                } catch {
                    vault.errorMessage = "Couldn't add a block id to “\(file.name)”: \(error.localizedDescription)"
                    closeList()
                    return
                }
            }
        }

        edits.append(context.insertion(of: suggestion, in: text, formatter: formatter, notePath: notePath, blockID: blockID))
        edits.sort { $0.range.location < $1.range.location }
        isPicking = true
        let applied = textView.applyEdits(edits, to: text, actionName: context.isTag ? "Insert Tag" : "Insert Link")
        isPicking = false
        if !applied {
            NSSound.beep()
        }
        closeList()
    }
}

#if DEBUG
extension LinkSuggester {
    /// Whether the rows on show belong to what's typed now.
    var isUpToDate: Bool {
        context == nil || list.context == context
    }

    /// Development only: does what the pointer coming over row `index` does, for `EditorDriver`.
    func debugHover(over index: Int, moved: Bool) {
        list.debugHover(over: index, moved: moved)
    }

    /// Development only: the list as the panel shows it, for `EditorDriver`.
    var debugSummary: String {
        list.debugSummary(for: context)
    }
}
#endif
