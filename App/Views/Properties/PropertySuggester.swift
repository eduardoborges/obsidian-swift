import AppKit
import SwiftUI
import VaultKit

/// A property's field that the suggestions follow.
struct PropertySuggestionField {
    enum Kind {
        /// A text value, or the field that adds an item to a list, which suggests links once it starts with `[[`.
        case links
        /// The field that adds a tag to the tags property, which suggests the vault's tags.
        case tags
    }

    let key: String
    let kind: Kind
    /// A view behind the field. It places the list and tells whether the window's field editor is editing this field.
    weak var anchor: NSView?
    /// The tags the property holds already, which the list leaves out.
    var items: [String] = []
    /// Takes what Return or a click picks: a text value as the value, a list or the tags property as a new item.
    let accept: (String) -> Void
}

/// Obsidian's link and tag suggestions in the properties panel. A text value, or the field that adds an item to a
/// list, lists what a link can point to once it starts with `[[`: files, aliases, and with `#` or `^` headings and
/// blocks. The field that adds a tag lists the vault's tags. Return or a click picks a row: a text value becomes the
/// link, and a list or the tags property gets it as a new item. After a bare `[[` or a block link (`[[^`), no row is
/// selected until Up or Down moves onto one, so Return does nothing there, as in Obsidian. Tab writes the row into the field and keeps the list
/// open, so `#` or `^` can go on to a heading or a block, and Escape closes the list and keeps what was typed. As in
/// Obsidian, a property gets a wikilink whatever the Files and links settings say.
@MainActor
final class PropertySuggester {
    private let finder = LinkSuggestionFinder()
    private lazy var list = LinkSuggestionList { [weak self] index in self?.pick(index) }
    /// The note whose properties these are. When one of its own blocks needs an id, the id goes in through the note's
    /// editor.
    weak var note: NoteSession?
    /// The field typed in. Nil while the list is closed.
    private var field: PropertySuggestionField?
    /// What the rows are found for.
    private(set) var context: LinkCompletionContext?
    /// The field's text the context was read from.
    private var text = ""
    private var search: Task<Void, Never>?
    /// The value a pick just wrote, which the field shows next and shouldn't open the list again for.
    private var picked: (key: String, text: String)?

    init(vault: VaultModel, notePath: String) {
        finder.vault = vault
        finder.notePath = notePath
        finder.countsNoteTags = true
        finder.onCatalogUpdate = { [weak self] in self?.refresh() }
        list.onDismiss = { [weak self] in self?.close() }
    }

    /// The note the links are written from, which a rename moves.
    var notePath: String {
        get { finder.notePath }
        set { finder.notePath = newValue }
    }

    // MARK: Following the field

    /// After the text of `field` changed: opens, updates or closes the list for what it holds now.
    func textDidChange(_ text: String, in field: PropertySuggestionField) {
        if self.field?.key != field.key {
            close()
        }
        if let picked, picked.key == field.key, picked.text == text {
            return
        }
        picked = nil
        let editor = fieldEditor(of: field)
        guard editor?.hasMarkedText() != true else {
            close()
            return
        }
        // The field editor holds the caret, once it shows the same text as the field.
        let caret = editor.flatMap { $0.string == text ? $0.selectedRange().location : nil } ?? (text as NSString).length
        let found = switch field.kind {
        case .links: LinkCompletion.propertyLinkContext(in: text, caret: caret)
        case .tags: LinkCompletion.propertyTagContext(in: text)
        }
        guard let found else {
            close()
            return
        }
        self.field = field
        self.text = text
        guard found != context else { return }
        context = found
        refresh()
    }

    /// The field of `key` lost the keyboard or went away.
    func fieldDidEnd(_ key: String) {
        if field?.key == key {
            close()
        }
    }

    private func refresh() {
        guard let context, let field else { return }
        let selectsFirstRow = selectsFirstRow
        let noteText = note?.text ?? ""
        let taken = Set(field.items.map { ($0.hasPrefix("#") ? String($0.dropFirst()) : $0).lowercased() })
        search?.cancel()
        search = Task { [weak self] in
            guard let self, let rows = await self.finder.suggestions(for: context, noteText: noteText, caret: nil, leavingOut: taken),
                  !Task.isCancelled, self.context == context else { return }
            let anchor = field.anchor
            self.list.show(
                rows, for: context, selectsFirstRow: selectsFirstRow, in: anchor?.window,
                scrollingWith: anchor?.enclosingScrollView?.contentView
            ) {
                Self.rect(of: anchor)
            }
        }
    }

    private var selectsFirstRow: Bool {
        field?.kind == .tags || LinkCompletion.propertyLinkListSelectsFirstRow(for: text)
    }

    /// The field on screen, which the list goes under, or nil once it's scrolled out of view.
    private static func rect(of anchor: NSView?) -> NSRect? {
        guard let anchor, let window = anchor.window else { return nil }
        let frame = anchor.convert(anchor.bounds, to: nil)
        if let clipView = anchor.enclosingScrollView?.contentView, !clipView.convert(clipView.bounds, to: nil).intersects(frame) {
            return nil
        }
        return window.convertToScreen(frame)
    }

    /// The window's field editor while it edits `field`. A window has one field editor for all its fields.
    private func fieldEditor(of field: PropertySuggestionField) -> NSTextView? {
        guard let anchor = field.anchor, let editor = anchor.window?.firstResponder as? NSTextView, editor.isFieldEditor,
              let control = editor.delegate as? NSView else { return nil }
        return control.convert(control.bounds, to: nil).intersects(anchor.convert(anchor.bounds, to: nil)) ? editor : nil
    }

    /// Closes the list and forgets what it was for. The field keeps what was typed.
    func close() {
        search?.cancel()
        search = nil
        context = nil
        field = nil
        text = ""
        finder.forgetNote()
        list.close()
    }

    // MARK: Keys

    /// Up, Down, Return, Tab and Escape while the list shows for the field of `key`. Returns false for a key the
    /// field handles as usual.
    func handle(_ press: LinkSuggestionList.Key, inFieldOf key: String) -> Bool {
        guard let field, field.key == key, let context, list.isShowing else { return false }
        // The input method takes the keys while it composes.
        if fieldEditor(of: field)?.hasMarkedText() == true {
            return false
        }
        if list.suggestions.isEmpty, press.actsOnRows {
            // No row can be selected here, so Return does nothing even with nothing found, as in Obsidian.
            if press == .return, !selectsFirstRow {
                return true
            }
            let typed = text
            close()
            // Return with nothing found keeps the typed link and closes it, as Obsidian does.
            guard press == .return, !context.isTag else { return false }
            accept(LinkCompletion.closingPropertyLink(typed), in: field)
            return true
        }
        switch press {
        case .up: list.moveSelection(by: -1)
        case .down: list.moveSelection(by: 1)
        case .return:
            // With no row selected, Return does nothing, as in Obsidian.
            if let selection = list.selection {
                pick(selection)
            }
        case .tab:
            // The field moves on, as it does without the list.
            guard let selection = list.selection else { return false }
            complete(selection)
        case .escape: close()
        }
        return true
    }

    /// Shift-Return keeps what was typed instead of the row and closes a link left open, as in Obsidian.
    func acceptTyped(inFieldOf key: String) -> Bool {
        guard let field, field.key == key, context != nil, list.isShowing else { return false }
        let typed = text
        close()
        accept(field.kind == .links ? LinkCompletion.closingPropertyLink(typed) : typed, in: field)
        return true
    }

    // MARK: Picking

    /// Gives the field the link or tag of row `index`, as Return does.
    func pick(_ index: Int) {
        guard let field, let value = value(at: index) else {
            NSSound.beep()
            return
        }
        close()
        accept(value, in: field)
    }

    private func accept(_ value: String, in field: PropertySuggestionField) {
        picked = (field.key, value)
        field.accept(value)
    }

    /// Writes the link or tag of row `index` into the field, as Tab does. The caret goes before a link's `]]`, so
    /// `#`, `^` or `|` can follow, and the list stays open for what the field holds now.
    private func complete(_ index: Int) {
        guard let field, let context, let editor = fieldEditor(of: field), let value = value(at: index) else {
            NSSound.beep()
            return
        }
        let completed = context.isTag && text.hasPrefix("#") ? "#" + value : value
        let length = (completed as NSString).length
        let caret = !context.isTag && completed.hasSuffix("]]") ? length - 2 : length
        let whole = NSRange(location: 0, length: (editor.string as NSString).length)
        guard editor.shouldChangeText(in: whole, replacementString: completed) else { return }
        editor.replaceCharacters(in: whole, with: completed)
        editor.didChangeText()
        editor.setSelectedRange(NSRange(location: caret, length: 0))
    }

    /// What the field holds once row `index` is picked. A block without an id gets one first.
    private func value(at index: Int) -> String? {
        // Rows found for an earlier query could belong to another kind of link than the one typed now.
        guard let context, list.context == context, list.suggestions.indices.contains(index),
              let vault = finder.vault, let settings = finder.settings else { return nil }
        let suggestion = list.suggestions[index]
        var blockID: String?
        if case .block(let block, let file) = suggestion.kind, block.id == nil {
            guard let id = addID(to: block, in: file) else { return nil }
            blockID = id
        }
        let formatter = LinkFormatter(resolver: vault.resolver, format: settings.newLinkFormat)
        return context.propertyValue(of: suggestion, in: text, formatter: formatter, notePath: finder.notePath, blockID: blockID)
    }

    /// Gives `block` an id and returns it. A block in this note gets it through the note, so its editor can undo it. A
    /// block anywhere else gets it in its file.
    private func addID(to block: NoteBlock, in file: VaultItem) -> String? {
        guard let vault = finder.vault else { return nil }
        if isSamePath(file.path, finder.notePath), let note {
            // The text may have changed since the blocks were listed.
            guard let current = NoteBlocks.locate(block, in: note.text) else { return nil }
            if let id = current.id {
                return id
            }
            let id = NoteBlocks.newID(avoiding: NoteBlocks.ids(in: note.text))
            note.replace([NoteBlocks.edit(adding: id, to: current, in: note.text)], actionName: "Add Block ID")
            return id
        }
        do {
            let id = try NoteBlocks.addID(to: block, inNoteAt: file.url)
            vault.didWriteFile()
            return id
        } catch NoteBlockError.notFound {
            vault.errorMessage = "“\(file.name)” changed, and the block isn't there anymore."
        } catch {
            vault.errorMessage = "Couldn't add a block id to “\(file.name)”: \(error.localizedDescription)"
        }
        close()
        return nil
    }
}

// MARK: - Fields

extension View {
    /// Obsidian's link or tag suggestions for a property's field that holds `text`, while `isFocused`. Return, Tab and
    /// Escape reach the list here. The field's own Up and Down handlers pass those keys to `PropertySuggester` first.
    func propertySuggestions(
        _ kind: PropertySuggestionField.Kind?,
        key: String,
        text: String,
        isFocused: Bool,
        items: [String] = [],
        model: PropertiesPanelModel,
        accept: @escaping (String) -> Void
    ) -> some View {
        modifier(PropertySuggestions(kind: kind, key: key, text: text, isFocused: isFocused, items: items, model: model, accept: accept))
    }
}

private struct PropertySuggestions: ViewModifier {
    let kind: PropertySuggestionField.Kind?
    let key: String
    let text: String
    let isFocused: Bool
    let items: [String]
    let model: PropertiesPanelModel
    let accept: (String) -> Void
    @State private var anchor = FieldAnchor.Holder()

    @ViewBuilder
    func body(content: Content) -> some View {
        if let kind {
            let field = PropertySuggestionField(key: key, kind: kind, anchor: anchor.view, items: items, accept: accept)
            content
                .background(FieldAnchor(holder: anchor))
                .onChange(of: text) {
                    if isFocused { model.suggester?.textDidChange(text, in: field) }
                }
                .onChange(of: isFocused) {
                    if !isFocused { model.suggester?.fieldDidEnd(key) }
                }
                .onDisappear { model.suggester?.fieldDidEnd(key) }
                .onKeyPress(keys: [.return, .tab, .escape]) { press in
                    guard let suggester = model.suggester, let listKey = LinkSuggestionList.Key(press.key) else { return .ignored }
                    // Shift-Tab moves to the field before, as it does without the list.
                    if press.key == .tab, press.modifiers.contains(.shift) {
                        return .ignored
                    }
                    if press.key == .return, press.modifiers.contains(.shift) {
                        return suggester.acceptTyped(inFieldOf: key) ? .handled : .ignored
                    }
                    return suggester.handle(listKey, inFieldOf: key) ? .handled : .ignored
                }
        } else {
            content
        }
    }
}

/// An empty view behind a field, so the suggestions find the field in its window. Clicks go through it.
private struct FieldAnchor: NSViewRepresentable {
    @MainActor
    final class Holder {
        weak var view: NSView?
    }

    let holder: Holder

    func makeNSView(context: Context) -> NSView {
        let view = PassThroughView()
        holder.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        holder.view = view
    }

    private final class PassThroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

#if DEBUG
extension PropertySuggester {
    /// Whether the rows on show belong to what's typed now.
    var isUpToDate: Bool {
        context == nil || list.context == context
    }

    /// Development only: does what the pointer coming over row `index` does, for `EditorDriver`.
    func debugHover(over index: Int, moved: Bool) {
        list.debugHover(over: index, moved: moved)
    }

    /// Development only: the list as the panel shows it, and the field it's for, for `EditorDriver`.
    var debugSummary: String {
        "field=\(field?.key ?? "none") " + list.debugSummary(for: context)
    }
}
#endif
