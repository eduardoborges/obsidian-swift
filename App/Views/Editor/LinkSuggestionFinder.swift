import AppKit
import VaultKit

/// Finds what Obsidian's link and tag suggestions list for one note: files and aliases after `[[`, a note's headings
/// and blocks after `[[Note#` and `[[Note#^`, headings and blocks in every note after `[[##` and `[[^^`, and the
/// vault's tags. The note editors and the properties panel ask it for the rows they show.
@MainActor
final class LinkSuggestionFinder {
    weak var vault: VaultModel?
    var notePath = ""
    /// Runs once a catalog for a newer index is ready, since rows found with the one before could be out of date.
    var onCatalogUpdate: () -> Void = {}
    /// Whether this note's own uses of a tag count. The editor leaves them out, so a tag typed halfway and saved doesn't
    /// come back as a suggestion. A property's tags field lists the vault's tags as they are.
    var countsNoteTags = false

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

    /// The vault's Files and links settings as the catalog last read them, which a pick writes its link by.
    var settings: AppSettings? {
        source?.settings
    }

    /// Lets the next `[[Note#` read the note again, as once the list closes.
    func forgetNote() {
        noteItems = nil
    }

    /// The rows for `context`, or nil while there's no vault to look in. `noteText` is the note's text as it is
    /// now, which can be ahead of the index. `caret` is where the link is typed in that text, so a block link leaves
    /// out the block it sits in, or nil when the link is typed elsewhere, as in a property. `taken` holds tags, in
    /// lowercase and without `#`, to leave out, like the ones a tags property holds already.
    func suggestions(for context: LinkCompletionContext, noteText: String, caret: Int?, leavingOut taken: Set<String> = []) async -> [LinkSuggestion]? {
        guard let vault, let source = await currentSource() else { return nil }
        let limit = Self.limit
        switch context.kind {
        case .file(let query):
            let recent = vault.recentFiles.paths
            return await Task.detached { source.catalog.files(matching: query, recent: recent, limit: limit) }.value
        case .tag(let query):
            let found = source.catalog.tags(matching: query, excludingNote: countsNoteTags ? nil : notePath, limit: limit + taken.count)
            let rows = found.filter { suggestion in
                guard case .tag(let tag, _) = suggestion.kind else { return true }
                return !taken.contains(tag.lowercased())
            }
            return Array(rows.prefix(limit))
        case .vaultHeading(let query):
            return await Task.detached { source.catalog.headings(matching: query, limit: limit) }.value
        case .vaultBlock(let query):
            guard let saved = await vaultBlockCatalog(excluded: source.settings.excludedFiles) else { return nil }
            // The note being edited can be ahead of the index, so its blocks come from its text.
            let file = vault.tree.item(atPath: notePath)
            return await Task.detached {
                let catalog = if let file { saved.editing(file, text: noteText, caret: caret ?? NSNotFound) } else { saved }
                return catalog.blocks(matching: query, limit: limit)
            }.value
        case .heading(let target, let query):
            guard let items = await noteItems(target: target, for: context, noteText: noteText) else { return [] }
            return LinkCompletionCatalog.headings(items.headings, in: items.file, matching: query, limit: limit)
        case .block(let target, let query):
            guard let items = await noteItems(target: target, for: context, noteText: noteText) else { return [] }
            // A link can't usefully point at the block it sits in.
            let isThisNote = isSamePath(items.file.path, notePath)
            let blocks = items.blocks.filter { block in !isThisNote || caret.map { !NSLocationInRange($0, block.range) } ?? true }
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
                    self.onCatalogUpdate()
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

    /// The note a `[[Note#` names, with its headings and blocks. The note being edited reads from `noteText`, which
    /// may not be saved yet, and any other from the index.
    private func noteItems(target: String, for context: LinkCompletionContext, noteText: String) async -> (file: VaultItem, headings: [NoteMetadata.Heading], blocks: [NoteBlock])? {
        guard let vault else { return nil }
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
            text = noteText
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
}

/// Paths compare the way links match them: ignoring case and Unicode normalization.
func isSamePath(_ lhs: String, _ rhs: String) -> Bool {
    lhs.precomposedStringWithCanonicalMapping.lowercased() == rhs.precomposedStringWithCanonicalMapping.lowercased()
}
