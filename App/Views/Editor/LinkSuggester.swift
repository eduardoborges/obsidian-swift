import AppKit
import SwiftUI
import VaultKit

/// Obsidian's link and tag suggestions in the visual editor: typing `[[` lists files and aliases, `[[Note#` the
/// note's headings, `[[Note#^` its blocks, `[[##` and `[[^^` headings and blocks in every note, and a word that
/// starts with `#` the vault's tags. The editor keeps the keyboard. Up and Down move through the rows, Return or Tab
/// picks one, and Escape closes the list and keeps what was typed.
@MainActor
final class LinkSuggester {
    private weak var textView: NSTextView?
    weak var vault: VaultModel?
    var notePath = ""

    private let list = SuggestionListModel()
    private lazy var panel = SuggestionPanel(model: list)
    /// What the rows were found for. Nil while the list is closed.
    private(set) var context: LinkCompletionContext?
    private var suggestions: [LinkSuggestion] = []
    /// The context the rows on show were found for, which lags behind `context` while a search runs.
    private var shownContext: LinkCompletionContext?
    private var search: Task<Void, Never>?
    /// Set while a pick changes the text, so the edits it makes don't open the list again.
    private var isPicking = false
    /// Tells VoiceOver about the rows once typing pauses.
    private var announcement: Task<Void, Never>?
    /// What VoiceOver was last told, so the same rows found again aren't read twice.
    private var lastAnnouncement = ""
    private var observers: [NSObjectProtocol] = []

    /// The vault's files, aliases, headings and tags, built again after the index changes.
    private var source: Source?
    private var building: Task<Source?, Never>?
    private var vaultBlocks: (generation: Int, catalog: VaultBlockCatalog)?
    /// Each note's blocks, kept while its text stays the same, so `[[^^` after an edit reads only that note again.
    private var blockNotes: [String: (text: String, note: VaultBlockCatalog.Note)] = [:]
    /// The headings or blocks of the note a `[[Note#` or `[[Note#^` names, read once while the list stays on it.
    private var noteItems: (key: String, file: VaultItem, headings: [NoteMetadata.Heading], blocks: [NoteBlock])?

    private struct Source {
        let generation: Int
        let catalog: LinkCompletionCatalog
        let settings: AppSettings
    }

    static let limit = 10

    func attach(_ textView: NSTextView) {
        self.textView = textView
        list.onPick = { [weak self] index in self?.pick(index) }
    }

    // MARK: Following the text

    /// After an edit: opens, updates or closes the list for what's now before the caret.
    func textDidChange(isInCode: (Int) -> Bool) {
        guard !isPicking else { return }
        update(isInCode: isInCode, opening: true)
    }

    /// After the caret moved: follows it while the list is open, and closes it once the caret leaves the link or tag.
    /// Moving the caret into a link doesn't open the list, as in Obsidian.
    func selectionDidChange(isInCode: (Int) -> Bool) {
        guard !isPicking, context != nil else { return }
        update(isInCode: isInCode, opening: false)
    }

    private func update(isInCode: (Int) -> Bool, opening: Bool) {
        guard let textView, !textView.hasMarkedText() else {
            close()
            return
        }
        let selection = textView.selectedRange()
        let found = selection.length == 0
            ? LinkCompletion.context(in: textView.string, caret: selection.location, isInCode: isInCode)
            : nil
        guard let found, opening || context != nil else {
            close()
            return
        }
        guard found != context else { return }
        context = found
        refresh()
    }

    /// Finds the rows for `context` again. The index is an actor and the vault's blocks take a moment, so the rows
    /// come back later, and the list drops rows found for a context that has changed since.
    private func refresh() {
        guard let context else { return }
        search?.cancel()
        search = Task { [weak self] in
            guard let self, let rows = await self.suggestions(for: context), !Task.isCancelled, self.context == context else { return }
            self.show(rows, for: context)
        }
    }

    // MARK: Finding suggestions

    private func suggestions(for context: LinkCompletionContext) async -> [LinkSuggestion]? {
        guard let vault, let source = await currentSource() else { return nil }
        let limit = Self.limit
        switch context.kind {
        case .file(let query):
            let recent = vault.recentFiles.paths
            return await Task.detached { source.catalog.files(matching: query, recent: recent, limit: limit) }.value
        case .tag(let query):
            return source.catalog.tags(matching: query, excludingNote: notePath, limit: limit)
        case .vaultHeading(let query):
            return await Task.detached { source.catalog.headings(matching: query, limit: limit) }.value
        case .vaultBlock(let query):
            guard let saved = await vaultBlockCatalog(excluded: source.settings.excludedFiles) else { return nil }
            // The note being edited can be ahead of the index, so its blocks come from the editor.
            let file = vault.tree.item(atPath: notePath)
            let text = textView?.string
            return await Task.detached {
                let catalog = if let file, let text { saved.editing(file, text: text, caret: context.range.location) } else { saved }
                return catalog.blocks(matching: query, limit: limit)
            }.value
        case .heading(let target, let query):
            guard let items = await noteItems(target: target, for: context) else { return [] }
            return LinkCompletionCatalog.headings(items.headings, in: items.file, matching: query, limit: limit)
        case .block(let target, let query):
            guard let items = await noteItems(target: target, for: context) else { return [] }
            // A link can't usefully point at the block it sits in.
            let isThisNote = isSamePath(items.file.path, notePath)
            let blocks = items.blocks.filter { !isThisNote || !NSLocationInRange(context.range.location, $0.range) }
            return LinkCompletionCatalog.blocks(blocks, in: items.file, matching: query, limit: limit)
        }
    }

    /// The catalog for the index as it is now. While a newer one builds, the old one answers, and the rows update
    /// once the new one is ready.
    private func currentSource() async -> Source? {
        guard let vault else { return nil }
        if let source, source.generation == vault.indexGeneration {
            return source
        }
        if building == nil {
            building = Task { [weak self] in
                guard let self else { return nil }
                let built = await self.buildSource()
                self.building = nil
                if let built {
                    self.source = built
                    // Rows found with the catalog before this one could be out of date.
                    self.refresh()
                }
                return built
            }
        }
        if let source {
            return source
        }
        return await building?.value
    }

    private func buildSource() async -> Source? {
        guard let vault, let root = vault.root else { return nil }
        let generation = vault.indexGeneration
        let files = vault.tree.allFiles
        let entries = await vault.index.allEntries
        return await Task.detached {
            let settings = AppSettings(vault: root)
            let catalog = LinkCompletionCatalog(
                files: files,
                metadata: entries.compactMapValues(\.metadata),
                excluded: settings.excludedFiles
            )
            return Source(generation: generation, catalog: catalog, settings: settings)
        }.value
    }

    /// Every note's blocks, read from the index's text. Only the notes that changed since the last time are read again.
    private func vaultBlockCatalog(excluded: ExcludedFiles) async -> VaultBlockCatalog? {
        guard let vault else { return nil }
        let generation = vault.indexGeneration
        if let vaultBlocks, vaultBlocks.generation == generation {
            return vaultBlocks.catalog
        }
        let notes = await vault.index.allEntries.values.filter { $0.item.kind == .note }
        let cached = blockNotes
        let (catalog, updated) = await Task.detached {
            let changed = notes.filter { cached[$0.item.path]?.text != $0.text }
            let read = VaultBlockCatalog.Note.read(changed.map { ($0.item, $0.text) })
            var updated: [String: (text: String, note: VaultBlockCatalog.Note)] = [:]
            for entry in notes {
                updated[entry.item.path] = cached[entry.item.path].flatMap { $0.text == entry.text ? $0 : nil }
            }
            for (entry, note) in zip(changed, read) {
                updated[entry.item.path] = (entry.text, note)
            }
            return (VaultBlockCatalog(notes: updated.values.map(\.note), excluded: excluded), updated)
        }.value
        blockNotes = updated
        vaultBlocks = (generation, catalog)
        return catalog
    }

    /// The note a `[[Note#` names, with its headings and blocks. The note being edited reads from the editor's
    /// text, which may not be saved yet, and any other from the index.
    private func noteItems(target: String, for context: LinkCompletionContext) async -> (file: VaultItem, headings: [NoteMetadata.Heading], blocks: [NoteBlock])? {
        guard let vault, let textView else { return nil }
        let key = "\(context.range.location)|\(target)"
        if let noteItems, noteItems.key == key {
            return (noteItems.file, noteItems.headings, noteItems.blocks)
        }
        let file = target.isEmpty
            ? vault.tree.item(atPath: notePath)
            : vault.resolver.resolve(WikiLink(target: target), from: notePath)
        let text: String?
        if let file, isSamePath(file.path, notePath) {
            // `[[#` and a link to this note by its name.
            text = textView.string
        } else if let file, file.kind == .note {
            text = await vault.index.entry(atPath: file.path)?.text
        } else {
            text = nil
        }
        guard let file, let text else { return nil }
        let (headings, blocks) = await Task.detached {
            (NoteMetadata(text: text).headings, NoteBlocks.blocks(in: text))
        }.value
        noteItems = (key, file, headings, blocks)
        return (file, headings, blocks)
    }

    // MARK: Showing

    private func show(_ found: [LinkSuggestion], for context: LinkCompletionContext) {
        // Rows found again for the same text, as once a newer catalog is ready, keep the row the keyboard is on.
        let selected = shownContext == context && suggestions.indices.contains(list.selection) ? suggestions[list.selection] : nil
        suggestions = found
        shownContext = context
        list.rows = found.enumerated().map { row(for: $1, at: $0) }
        list.selection = selected.flatMap(found.firstIndex(of:)) ?? 0
        list.hints = hints(for: context)
        list.message = message(for: context)
        // A tag nobody uses yet isn't worth a list.
        guard !found.isEmpty || !context.isTag, let textView, let window = textView.window else {
            hidePanel()
            return
        }
        let anchor = textView.firstRect(forCharacterRange: NSRange(location: context.range.location, length: 0), actualRange: nil)
        let wasShowing = panel.isVisible
        panel.show(below: anchor, attachedTo: window)
        startObserving(window)
        announceRows(waiting: wasShowing)
    }

    /// Tells VoiceOver how many rows there are and which one Return picks: right away when the list opens, and
    /// after a pause in typing while it filters, as Quick Open does.
    private func announceRows(waiting: Bool) {
        let message = suggestions.indices.contains(list.selection)
            ? "\(suggestions.count) suggestions. \(spokenLabel(suggestions[list.selection]))"
            : list.message ?? ""
        announcement?.cancel()
        guard message != lastAnnouncement else { return }
        guard waiting else {
            announce(message)
            return
        }
        announcement = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.announce(message)
        }
    }

    /// Moves the list along with the text when the editor scrolls, and hides it while the link is out of view.
    private func reposition() {
        guard let context, let textView, let window = textView.window, panel.isVisible else { return }
        let visible = textView.visibleRect
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
        let glyphs = layout.glyphRange(forCharacterRange: NSRange(location: context.range.location, length: 0), actualCharacterRange: nil)
        var rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
        rect.origin.x += textView.textContainerOrigin.x
        rect.origin.y += textView.textContainerOrigin.y
        guard visible.intersects(rect.insetBy(dx: 0, dy: -1)) else {
            close()
            return
        }
        let anchor = textView.firstRect(forCharacterRange: NSRange(location: context.range.location, length: 0), actualRange: nil)
        panel.show(below: anchor, attachedTo: window)
    }

    private func startObserving(_ window: NSWindow) {
        guard observers.isEmpty, let clipView = textView?.enclosingScrollView?.contentView else { return }
        clipView.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reposition() }
            },
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            },
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            },
        ]
    }

    /// Also drops a pending announcement, and lets the rows be read again when the panel next shows.
    private func hidePanel() {
        panel.hide()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        announcement?.cancel()
        announcement = nil
        lastAnnouncement = ""
    }

    /// Closes the list and forgets what it was for. The text stays as typed.
    func close() {
        search?.cancel()
        search = nil
        context = nil
        shownContext = nil
        suggestions = []
        noteItems = nil
        hidePanel()
    }

    // MARK: Keys

    /// Up, Down, Return, Tab and Escape while the list shows. Returns false for anything else, which the editor
    /// handles as usual.
    func handle(_ selector: Selector) -> Bool {
        guard context != nil, panel.isVisible else { return false }
        // With only a message on show, the keys that act on rows go to the editor.
        if suggestions.isEmpty, Self.rowKeys.contains(selector) {
            close()
            return false
        }
        switch selector {
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(by: -1)
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(by: 1)
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            pick(list.selection)
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
            close()
        default:
            return false
        }
        return true
    }

    private static let rowKeys: Set<Selector> = [
        #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
        #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)),
    ]

    /// Wraps around at either end, as Obsidian's list does.
    private func moveSelection(by offset: Int) {
        guard !list.rows.isEmpty else { return }
        list.selection = (list.selection + offset + list.rows.count) % list.rows.count
        announcement?.cancel()
        announce(spokenLabel(suggestions[list.selection]))
    }

    // MARK: Picking

    /// Writes the link or tag for the row at `index` in place of what was typed. A block without an id gets one first:
    /// in the editor for the note being edited, so the id and the link are one step for Undo, or else in its file.
    func pick(_ index: Int) {
        // Rows found for an earlier query could belong to another kind of link than the one typed now.
        guard let context, shownContext == context, suggestions.indices.contains(index), let textView, let vault,
              let source = source else {
            NSSound.beep()
            return
        }
        let suggestion = suggestions[index]
        let formatter = LinkFormatter(resolver: vault.resolver, settings: source.settings)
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
                    close()
                    return
                } catch {
                    vault.errorMessage = "Couldn't add a block id to “\(file.name)”: \(error.localizedDescription)"
                    close()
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
        close()
    }

    // MARK: Rows

    private func row(for suggestion: LinkSuggestion, at index: Int) -> SuggestionRow {
        SuggestionRow(
            id: index,
            symbol: symbol(for: suggestion),
            title: highlighted(suggestion.title, at: suggestion.highlights),
            detail: detail(for: suggestion),
            badge: badge(for: suggestion),
            help: help(for: suggestion),
            accessibilityLabel: spokenLabel(suggestion)
        )
    }

    private func help(for suggestion: LinkSuggestion) -> String {
        switch suggestion.kind {
        case .file(let file): file.path
        case .tag: spokenLabel(suggestion)
        default: suggestion.title + (suggestion.file.map { "\n\($0.path)" } ?? "")
        }
    }

    private func symbol(for suggestion: LinkSuggestion) -> String {
        switch suggestion.kind {
        case .file(let file): file.symbolName
        case .alias: "arrow.turn.up.right"
        case .heading: "number"
        case .block: "paragraphsign"
        case .tag: "tag"
        }
    }

    private func detail(for suggestion: LinkSuggestion) -> String? {
        let isVaultWide: Bool = switch context?.kind {
        case .vaultHeading, .vaultBlock: true
        default: false
        }
        switch suggestion.kind {
        case .file(let file):
            return folder(of: file)
        case .alias(_, let file):
            return "Alias of “\(file.name)”"
        case .heading(_, let file), .block(_, let file):
            return isVaultWide ? file.name : nil
        case .tag:
            return nil
        }
    }

    private func badge(for suggestion: LinkSuggestion) -> String? {
        switch suggestion.kind {
        case .heading(let heading, _): "H\(heading.level)"
        case .tag(_, let count): "\(count)"
        default: nil
        }
    }

    /// `Projetos › Ideias`, or nothing for a file in the vault folder.
    private func folder(of file: VaultItem) -> String? {
        let components = file.path.split(separator: "/").dropLast()
        return components.isEmpty ? nil : components.joined(separator: " › ")
    }

    private func highlighted(_ title: String, at highlights: [Int]) -> AttributedString {
        let marked = Set(highlights)
        var result = AttributedString()
        for (offset, character) in title.enumerated() {
            var part = AttributedString(String(character))
            if marked.contains(offset) {
                part.inlinePresentationIntent = .stronglyEmphasized
            }
            result += part
        }
        return result
    }

    private func hints(for context: LinkCompletionContext) -> [SuggestionHint] {
        switch context.kind {
        case .file:
            [
                SuggestionHint(key: "#", text: "to link heading"),
                SuggestionHint(key: "^", text: "to link blocks"),
                SuggestionHint(key: "|", text: "to change display text"),
            ]
        case .heading, .block, .vaultHeading, .vaultBlock:
            [SuggestionHint(key: "|", text: "to change display text")]
        case .tag:
            []
        }
    }

    private func message(for context: LinkCompletionContext) -> String {
        switch context.kind {
        case .vaultHeading(query: ""): "Type to search headings in every note"
        case .vaultBlock(query: ""): "Type to search blocks in every note"
        default: "No match found"
        }
    }

    private func spokenLabel(_ suggestion: LinkSuggestion) -> String {
        switch suggestion.kind {
        case .file(let file):
            let kind = switch file.kind {
            case .note: "note"
            case .base: "base"
            case .canvas: "canvas"
            case .folder: "folder"
            case .attachment: "file"
            }
            return "\(suggestion.title), \(kind)" + (folder(of: file).map { ", in \($0)" } ?? "")
        case .alias(let alias, let file):
            return "\(alias), alias of \(file.name)"
        case .heading(let heading, let file):
            return "\(heading.text), heading level \(heading.level), in \(file.name)"
        case .block(let block, let file):
            return "\(block.text), block in \(file.name)"
        case .tag(let tag, let count):
            return "Tag \(tag), \(count == 1 ? "1 note" : "\(count) notes")"
        }
    }

    /// The editor keeps the keyboard, so VoiceOver wouldn't read the list on its own.
    private func announce(_ message: String) {
        guard !message.isEmpty else { return }
        lastAnnouncement = message
        AccessibilityNotification.Announcement(message).post()
    }
}

/// Paths compare the way links match them: ignoring case and Unicode normalization.
private func isSamePath(_ lhs: String, _ rhs: String) -> Bool {
    lhs.precomposedStringWithCanonicalMapping.lowercased() == rhs.precomposedStringWithCanonicalMapping.lowercased()
}

#if DEBUG
extension LinkSuggester {
    /// Whether the rows on show belong to what's typed now.
    var isUpToDate: Bool {
        context == nil || shownContext == context
    }

    /// Development only: does what the pointer coming over row `index` does, for `EditorDriver`. `moved` passes a
    /// point beside the pointer, as if the mouse had just moved there.
    func debugHover(over index: Int, moved: Bool) {
        var pointer = NSEvent.mouseLocation
        if moved {
            pointer.x += 1
        }
        list.hover(over: index, pointer: pointer)
    }

    /// Development only: the list as the panel shows it, for `EditorDriver`.
    var debugSummary: String {
        guard let context else { return "closed" }
        let rows = list.rows.map { row in
            String(row.title.characters) + (row.detail.map { " (\($0))" } ?? "") + (row.badge.map { " [\($0)]" } ?? "")
        }
        let frame = panel.frame
        return "\(context.kind) shown=\(panel.isVisible) selected=\(list.selection) rows=\(rows.joined(separator: " | "))"
            + " hints=\(list.hints.map(\.key).joined()) message=\(rows.isEmpty ? list.message ?? "" : "")"
            + " spoken=\(lastAnnouncement)"
            + " frame=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
    }
}
#endif
