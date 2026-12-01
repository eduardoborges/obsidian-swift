import Foundation

/// A row of the link suggester.
public struct LinkSuggestion: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case file(VaultItem)
        /// An alias of a note, which a pick writes as `[[Real name|Alias]]`.
        case alias(String, file: VaultItem)
        case heading(NoteMetadata.Heading, file: VaultItem)
        case block(NoteBlock, file: VaultItem)
        /// A tag, without `#`, and how many notes have it.
        case tag(String, count: Int)
    }

    public let kind: Kind
    /// The characters of `title` that matched the query, as offsets in `Character`s.
    public let highlights: [Int]
    /// Excluded files are listed last, as Obsidian's link suggestions do.
    public let isExcluded: Bool

    public init(kind: Kind, highlights: [Int] = [], isExcluded: Bool = false) {
        self.kind = kind
        self.highlights = highlights
        self.isExcluded = isExcluded
    }

    /// What the row shows: a note's name, any other file's name with its extension, an alias, a heading, a block's
    /// text or `#tag`.
    public var title: String {
        switch kind {
        case .file(let file): Self.title(of: file)
        case .alias(let alias, _): alias
        case .heading(let heading, _): heading.text
        case .block(let block, _): block.text
        case .tag(let tag, _): "#" + tag
        }
    }

    /// The file the row links to. Nil for a tag.
    public var file: VaultItem? {
        switch kind {
        case .file(let file), .alias(_, let file), .heading(_, let file), .block(_, let file): file
        case .tag: nil
        }
    }

    /// A link to an attachment, base or canvas names it with its extension, so the row does too.
    static func title(of file: VaultItem) -> String {
        file.kind == .note ? file.name : file.url.lastPathComponent
    }
}

/// The vault's files, aliases, headings and tags, ready to rank against what is typed after `[[` or `#`. Files
/// and aliases match like the quick switcher, by letters in order in the name or path, with excluded files last.
public struct LinkCompletionCatalog: Sendable {
    private struct FileEntry: Sendable {
        let item: VaultItem
        let title: FuzzyText
        /// The folders and the title, as in `Projetos/Roteiro do app`, for a query that names a folder too.
        let path: FuzzyText
        let titleOffset: Int
        let titleLength: Int
        let isExcluded: Bool
    }

    private struct AliasEntry: Sendable {
        let alias: String
        let text: FuzzyText
        let file: FileEntry
    }

    private struct HeadingEntry: Sendable {
        let heading: NoteMetadata.Heading
        let text: FuzzyText
        let file: FileEntry
    }

    private struct Tag: Sendable {
        /// As first written in the vault.
        let name: String
        let text: FuzzyText
        let count: Int
    }

    /// Sorted by title in Finder's order, which an empty query lists them in.
    private let files: [FileEntry]
    private let aliases: [AliasEntry]
    private let headings: [HeadingEntry]
    /// Most used first.
    private let tags: [Tag]
    /// Each note's tags with their parents, folded, so the note being edited can leave its own out.
    private let tagsByNote: [String: [String]]

    /// `metadata` holds what the index read from each note, by path. Folders are left out.
    public init(files: [VaultItem], metadata: [String: NoteMetadata], excluded: ExcludedFiles = ExcludedFiles([])) {
        var entries: [FileEntry] = []
        var entriesByPath: [String: FileEntry] = [:]
        for item in files where item.kind != .folder {
            let title = LinkSuggestion.title(of: item)
            let folder = item.path.split(separator: "/").dropLast().joined(separator: "/")
            let path = folder.isEmpty ? title : "\(folder)/\(title)"
            let entry = FileEntry(
                item: item,
                title: FuzzyText(title),
                path: FuzzyText(path),
                titleOffset: path.count - title.count,
                titleLength: title.count,
                isExcluded: excluded.contains(item.path)
            )
            entries.append(entry)
            entriesByPath[item.path] = entry
        }
        self.files = entries.sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }

        var aliases: [AliasEntry] = []
        var headings: [HeadingEntry] = []
        var counts: [String: (name: String, count: Int)] = [:]
        var tagsByNote: [String: [String]] = [:]
        for (path, note) in metadata.sorted(by: { $0.key < $1.key }) {
            guard let file = entriesByPath[path] else { continue }
            aliases += note.aliases.map { AliasEntry(alias: $0, text: FuzzyText($0), file: file) }
            headings += note.headings.map { HeadingEntry(heading: $0, text: FuzzyText($0.text), file: file) }
            let tags = note.nestedTags
            tagsByNote[path] = tags.map { $0.lowercased() }
            for tag in tags {
                counts[tag.lowercased(), default: (tag, 0)].count += 1
            }
        }
        self.aliases = aliases
        self.headings = headings
        self.tags = counts.values
            .map { Tag(name: $0.name, text: FuzzyText($0.name), count: $0.count) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        self.tagsByNote = tagsByNote
    }

    // MARK: Files

    private enum Field: Comparable {
        case title, alias, path
    }

    private struct Candidate {
        let suggestion: LinkSuggestion
        let score: Int
        let isExact: Bool
        let field: Field
        let recency: Int
        let titleLength: Int
        let path: String
    }

    /// The files and aliases that match `query`, best first, excluded files last. An empty query lists the files
    /// in `recent`, the paths opened lately with the newest first, then every other file by name.
    public func files(matching query: String, recent: [String] = [], limit: Int) -> [LinkSuggestion] {
        let recency = Dictionary(recent.enumerated().map { ($1, $0) }) { first, _ in first }
        let pattern = FuzzyPattern(query)
        guard !pattern.characters.isEmpty else {
            let recentFiles = files.filter { recency[$0.item.path] != nil }.sorted { recency[$0.item.path]! < recency[$1.item.path]! }
            let others = files.filter { recency[$0.item.path] == nil }
            let ordered = (recentFiles + others).filter { !$0.isExcluded } + (recentFiles + others).filter(\.isExcluded)
            return ordered.prefix(limit).map { LinkSuggestion(kind: .file($0.item), isExcluded: $0.isExcluded) }
        }

        var candidates: [Candidate] = []
        for file in files {
            var best: (match: FuzzyMatch, isExact: Bool, field: Field)?
            for (text, field) in [(file.title, Field.title), (file.path, .path)] {
                guard let match = FuzzyMatch(pattern, in: text) else { continue }
                let isExact = match.positions.count == text.matchableCount
                if let current = best, current.isExact == isExact ? current.match.score >= match.score : current.isExact { continue }
                best = (match, isExact, field)
            }
            guard let best else { continue }
            let offset = best.field == .path ? file.titleOffset : 0
            let highlights = best.match.positions.map { $0 - offset }.filter { (0..<file.titleLength).contains($0) }
            candidates.append(candidate(.file(file.item), file: file, match: best.match, isExact: best.isExact, field: best.field, highlights: highlights, recency: recency))
        }
        for alias in aliases {
            guard let match = FuzzyMatch(pattern, in: alias.text) else { continue }
            let isExact = match.positions.count == alias.text.matchableCount
            candidates.append(candidate(.alias(alias.alias, file: alias.file.item), file: alias.file, match: match, isExact: isExact, field: .alias, highlights: match.positions, recency: recency))
        }
        return candidates.sorted(by: Self.ranksHigher).prefix(limit).map(\.suggestion)
    }

    private func candidate(
        _ kind: LinkSuggestion.Kind, file: FileEntry, match: FuzzyMatch, isExact: Bool, field: Field, highlights: [Int], recency: [String: Int]
    ) -> Candidate {
        Candidate(
            suggestion: LinkSuggestion(kind: kind, highlights: highlights, isExcluded: file.isExcluded),
            score: match.score,
            isExact: isExact,
            field: field,
            recency: recency[file.item.path] ?? .max,
            titleLength: file.titleLength,
            path: file.item.path
        )
    }

    /// Excluded files last. Then the query typed in full, then the best score. Among equal scores, a file's name
    /// before an alias before a match through the folders, then a file opened lately, then the shorter name.
    private static func ranksHigher(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.suggestion.isExcluded != rhs.suggestion.isExcluded { return rhs.suggestion.isExcluded }
        if lhs.isExact != rhs.isExact { return lhs.isExact }
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.field != rhs.field { return lhs.field < rhs.field }
        if lhs.recency != rhs.recency { return lhs.recency < rhs.recency }
        if lhs.titleLength != rhs.titleLength { return lhs.titleLength < rhs.titleLength }
        return lhs.path.localizedStandardCompare(rhs.path) == .orderedAscending
    }

    // MARK: Headings and blocks

    /// Headings in every note that match `query`, for `[[##`. An empty query lists none, since a vault has too many
    /// to read through.
    public func headings(matching query: String, limit: Int) -> [LinkSuggestion] {
        let pattern = FuzzyPattern(query)
        guard !pattern.characters.isEmpty else { return [] }
        let matches = headings.compactMap { entry -> (entry: HeadingEntry, match: FuzzyMatch)? in
            FuzzyMatch(pattern, in: entry.text).map { (entry, $0) }
        }
        return matches
            .sorted { lhs, rhs in
                if lhs.entry.file.isExcluded != rhs.entry.file.isExcluded { return rhs.entry.file.isExcluded }
                if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
                return lhs.entry.text.characters.count < rhs.entry.text.characters.count
            }
            .prefix(limit)
            .map { LinkSuggestion(
                kind: .heading($0.entry.heading, file: $0.entry.file.item),
                highlights: $0.match.positions,
                isExcluded: $0.entry.file.isExcluded
            ) }
    }

    /// One note's headings that match `query`, best first, or all of them in order for an empty query.
    public static func headings(_ headings: [NoteMetadata.Heading], in file: VaultItem, matching query: String, limit: Int) -> [LinkSuggestion] {
        ranked(headings, text: \.text, matching: query, limit: limit) { heading, highlights in
            LinkSuggestion(kind: .heading(heading, file: file), highlights: highlights)
        }
    }

    /// One note's blocks that match `query`, best first, or all of them in order for an empty query.
    public static func blocks(_ blocks: [NoteBlock], in file: VaultItem, matching query: String, limit: Int) -> [LinkSuggestion] {
        ranked(blocks, text: \.text, matching: query, limit: limit) { block, highlights in
            LinkSuggestion(kind: .block(block, file: file), highlights: highlights)
        }
    }

    /// The items whose text matches `query`, best first and in their order on a tie, or every item in order for an
    /// empty query.
    private static func ranked<Item>(
        _ items: [Item], text: (Item) -> String, matching query: String, limit: Int,
        suggestion: (Item, [Int]) -> LinkSuggestion
    ) -> [LinkSuggestion] {
        let pattern = FuzzyPattern(query)
        guard !pattern.characters.isEmpty else {
            return items.prefix(limit).map { suggestion($0, []) }
        }
        let matches = items.enumerated().compactMap { index, item -> (index: Int, item: Item, match: FuzzyMatch)? in
            FuzzyMatch(pattern, in: FuzzyText(text(item))).map { (index, item, $0) }
        }
        return matches
            .sorted { $0.match.score != $1.match.score ? $0.match.score > $1.match.score : $0.index < $1.index }
            .prefix(limit)
            .map { suggestion($0.item, $0.match.positions) }
    }

    // MARK: Tags

    /// The tags that match `query`, most used first. The tag typed in full comes first of all, so Return keeps it.
    /// Then come tags that start with the query, or have a nested part that does, as `ideia/visual` for `vis`, and
    /// last the tags that only hold its letters in order. The note at
    /// `notePath` doesn't count, so a tag typed halfway there and saved doesn't come back as a suggestion.
    public func tags(matching query: String, excludingNote notePath: String? = nil, limit: Int) -> [LinkSuggestion] {
        let pattern = FuzzyPattern(query)
        guard !pattern.characters.isEmpty else { return [] }
        let own = Set(notePath.flatMap { tagsByNote[$0] } ?? [])
        let folded = String(pattern.characters)
        var exactMatches: [LinkSuggestion] = []
        var startMatches: [LinkSuggestion] = []
        var otherMatches: [LinkSuggestion] = []
        for tag in tags {
            let count = tag.count - (own.contains(tag.name.lowercased()) ? 1 : 0)
            guard count > 0, let match = FuzzyMatch(pattern, in: tag.text) else { continue }
            let suggestion = LinkSuggestion(kind: .tag(tag.name, count: count), highlights: match.positions.map { $0 + 1 })
            let parts = String(tag.text.characters).split(separator: "/")
            if tag.text.characters == pattern.characters {
                exactMatches.append(suggestion)
            } else if parts.indices.contains(where: { parts[$0...].joined(separator: "/").hasPrefix(folded) }) {
                startMatches.append(suggestion)
            } else {
                otherMatches.append(suggestion)
            }
        }
        // Leaving out the note's own uses can change the order by count.
        let byCount: (LinkSuggestion, LinkSuggestion) -> Bool = { lhs, rhs in
            guard case .tag(let leftName, let left) = lhs.kind, case .tag(let rightName, let right) = rhs.kind else { return false }
            return left != right ? left > right : leftName.localizedStandardCompare(rightName) == .orderedAscending
        }
        return Array((exactMatches.sorted(by: byCount) + startMatches.sorted(by: byCount) + otherMatches.sorted(by: byCount)).prefix(limit))
    }
}

/// Every note's blocks, ready to rank against what is typed after `[[^^`. A vault holds thousands of blocks, so
/// each note's are read once into a `Note`, which can be kept while the note's text stays the same.
public struct VaultBlockCatalog: Sendable {
    public struct Note: Sendable {
        public let file: VaultItem
        fileprivate let blocks: [(block: NoteBlock, text: FuzzyText)]

        public init(file: VaultItem, text: String) {
            self.init(file: file, blocks: NoteBlocks.blocks(in: text))
        }

        fileprivate init(file: VaultItem, blocks: [NoteBlock]) {
            self.file = file
            self.blocks = blocks.map { ($0, FuzzyText($0.text)) }
        }

        /// Reads many notes on every core, since a few hundred take a few hundred milliseconds one after another.
        public static func read(_ notes: [(file: VaultItem, text: String)]) -> [Note] {
            notes.concurrentMap { Note(file: $0.file, text: $0.text) }
        }
    }

    private var notes: [(note: Note, isExcluded: Bool)]
    private let excluded: ExcludedFiles

    public init(notes: [Note], excluded: ExcludedFiles = ExcludedFiles([])) {
        self.notes = notes
            .sorted { $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending }
            .map { ($0, excluded.contains($0.file.path)) }
        self.excluded = excluded
    }

    /// The catalog as it reads while `file` is open in the editor. Its blocks come from `text`, which can be ahead of
    /// the saved file, and the block holding `caret` is left out, since a link can't usefully point at the block it
    /// sits in.
    public func editing(_ file: VaultItem, text: String, caret: Int) -> VaultBlockCatalog {
        let blocks = NoteBlocks.blocks(in: text).filter { !NSLocationInRange(caret, $0.range) }
        let note = Note(file: file, blocks: blocks)
        var catalog = self
        if let index = notes.firstIndex(where: { $0.note.file.path == file.path }) {
            catalog.notes[index].note = note
        } else {
            let index = notes.firstIndex { file.path.localizedStandardCompare($0.note.file.path) == .orderedAscending }
            catalog.notes.insert((note, excluded.contains(file.path)), at: index ?? notes.endIndex)
        }
        return catalog
    }

    /// The blocks that match `query`, best first, excluded files last. An empty query lists none, since a vault has
    /// too many to read through.
    public func blocks(matching query: String, limit: Int) -> [LinkSuggestion] {
        let pattern = FuzzyPattern(query)
        guard !pattern.characters.isEmpty else { return [] }
        var matches: [(suggestion: LinkSuggestion, score: Int)] = []
        for (note, isExcluded) in notes {
            for (block, text) in note.blocks {
                guard let match = FuzzyMatch(pattern, in: text) else { continue }
                matches.append((LinkSuggestion(kind: .block(block, file: note.file), highlights: match.positions, isExcluded: isExcluded), match.score))
            }
        }
        // `sorted` keeps the order of equal rows, so ties stay in path order.
        return matches
            .sorted { lhs, rhs in
                if lhs.suggestion.isExcluded != rhs.suggestion.isExcluded { return rhs.suggestion.isExcluded }
                return lhs.score > rhs.score
            }
            .prefix(limit)
            .map(\.suggestion)
    }
}
