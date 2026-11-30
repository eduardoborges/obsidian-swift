import Foundation

/// A row of the quick switcher: a file to open, or a note to create under the name typed.
public enum QuickOpenRow: Identifiable, Hashable, Sendable {
    case file(QuickOpenFile)
    /// The name as typed, when no file has it.
    case create(NewNoteName)

    public enum ID: Hashable, Sendable {
        case file(path: String)
        case create
    }

    public var id: ID {
        switch self {
        case .file(let file): .file(path: file.item.path)
        case .create: .create
        }
    }
}

public struct QuickOpenFile: Hashable, Sendable {
    public let item: VaultItem
    /// The alias the query matched, which the row shows in place of the name.
    public let alias: String?
    /// The characters of `title` that matched the query, as offsets in `Character`s.
    public let highlights: [Int]
    /// The file is in Obsidian's Excluded files, so it comes after the others and shows dimmed.
    public var isExcluded = false

    /// The alias the query matched, or else the file's name.
    public var title: String { alias ?? item.name }
}

/// Every file in a vault, ready to rank against what is typed into the quick switcher.
public struct QuickOpenCatalog: Sendable {
    private struct Entry: Sendable {
        let item: VaultItem
        let name: FuzzyText
        /// The folders and the name, as in `Projetos/Roteiro do app`, for a query that names a folder too.
        let path: FuzzyText
        /// Where the name starts in `path`.
        let nameOffset: Int
        /// A base's or canvas's name and path with its extension, for a query that types its file name.
        let withExtension: (name: FuzzyText, path: FuzzyText)?
        let aliases: [(text: String, fuzzy: FuzzyText)]
        let isExcluded: Bool
    }

    /// How a file matched. When two files score the same, a name match comes before an alias match, and
    /// both come before a file found only through its folders.
    private enum Field: Comparable {
        case name, alias, path
    }

    private struct Candidate {
        let file: QuickOpenFile
        let score: Int
        /// The query is the whole name, alias or path.
        let isExact: Bool
        let field: Field
        let recency: Int
        let nameLength: Int
    }

    /// Sorted by name in Finder's order. An empty query lists them this way, after the recent files.
    private let entries: [Entry]
    /// Every file's name, path and aliases, folded as links compare them, to tell when a name is taken.
    private let takenNames: Set<String>

    /// `aliases` are the notes' aliases, by path. Folders are left out, as Obsidian's quick switcher does. Files
    /// in `excluded` come after the rest, as Obsidian makes them less noticeable.
    public init(files: [VaultItem], aliases: [String: [String]] = [:], excluded: ExcludedFiles = ExcludedFiles([])) {
        var entries: [Entry] = []
        var takenNames: Set<String> = []
        for item in files where item.kind != .folder {
            let folder = item.path.split(separator: "/").dropLast().joined(separator: "/")
            // Without `.md`, as a link writes it.
            let path = folder.isEmpty ? item.name : "\(folder)/\(item.name)"
            let aliases = aliases[item.path] ?? []
            entries.append(Entry(
                item: item,
                name: FuzzyText(item.name),
                path: FuzzyText(path),
                nameOffset: path.count - item.name.count,
                withExtension: item.kind == .base || item.kind == .canvas
                    ? (FuzzyText(item.url.lastPathComponent), FuzzyText(item.path)) : nil,
                aliases: aliases.map { ($0, FuzzyText($0)) },
                isExcluded: excluded.contains(item.path)
            ))
            takenNames.formUnion(([item.name, path, item.path] + aliases).map(LinkResolver.normalized))
        }
        // Sorting by Finder's rules is slow, so it happens once here rather than on every empty query.
        self.entries = entries.sorted { $0.item.name.localizedStandardCompare($1.item.name) == .orderedAscending }
        self.takenNames = takenNames
    }

    /// The files that match `query`, best first, at most `limit` of them, plus any excluded file the query names
    /// in full that the limit left out. When no file has the name typed, as its name, path or an alias, a last row
    /// offers to create a note with it.
    ///
    /// `recent` holds paths of files opened lately, newest first. An empty query lists those first and
    /// then every other file by name, with excluded files after all of them. Otherwise a recent file wins over
    /// another that matches as well.
    public func rows(for query: String, recent: [String], limit: Int) -> [QuickOpenRow] {
        let recency = Dictionary(recent.enumerated().map { ($1, $0) }) { first, _ in first }
        // `Treino.md` finds `Treino`, since the names leave `.md` out.
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = FuzzyPattern(trimmed.lowercased().hasSuffix(".md") ? String(trimmed.dropLast(3)) : trimmed)

        guard !pattern.characters.isEmpty else {
            let recentEntries = entries.filter { recency[$0.item.path] != nil }
                .sorted { recency[$0.item.path]! < recency[$1.item.path]! }
            let listed = recentEntries + entries.filter { recency[$0.item.path] == nil }
            return (listed.filter { !$0.isExcluded } + listed.filter(\.isExcluded)).prefix(limit).map { entry in
                .file(QuickOpenFile(item: entry.item, alias: nil, highlights: [], isExcluded: entry.isExcluded))
            }
        }

        let ranked = entries.compactMap { candidate(for: $0, matching: pattern, recency: recency) }.sorted(by: Self.ranksHigher)
        // An excluded file whose whole name was typed stays reachable, after the rest, when the limit would cut it.
        let shown = ranked.prefix(limit) + ranked.dropFirst(limit).filter { $0.file.isExcluded && $0.isExact }
        var rows = shown.map { QuickOpenRow.file($0.file) }
        if let name = try? NewNoteName(query), !isTaken(name) {
            rows.append(.create(name))
        }
        return rows
    }

    private func candidate(for entry: Entry, matching pattern: FuzzyPattern, recency: [String: Int]) -> Candidate? {
        var best: (match: FuzzyMatch, isExact: Bool, field: Field, alias: String?)?
        func consider(_ text: FuzzyText, _ field: Field, alias: String? = nil) {
            guard let match = FuzzyMatch(pattern, in: text) else { return }
            let isExact = match.positions.count == text.matchableCount
            // The fields come in `Field`'s order, so on a tie the one already kept stays.
            if let current = best, current.isExact == isExact ? current.match.score >= match.score : current.isExact {
                return
            }
            best = (match, isExact, field, alias)
        }

        consider(entry.name, .name)
        if let withExtension = entry.withExtension {
            consider(withExtension.name, .name)
        }
        for alias in entry.aliases {
            consider(alias.fuzzy, .alias, alias: alias.text)
        }
        consider(entry.path, .path)
        if let withExtension = entry.withExtension {
            consider(withExtension.path, .path)
        }
        guard let best else { return nil }

        // The row shows the name or alias without folders or `.base`, so only the letters found there count.
        let title = best.alias ?? entry.item.name
        let offset = best.field == .path ? entry.nameOffset : 0
        let highlights = best.match.positions.map { $0 - offset }.filter { (0..<title.count).contains($0) }
        return Candidate(
            file: QuickOpenFile(item: entry.item, alias: best.alias, highlights: highlights, isExcluded: entry.isExcluded),
            score: best.match.score,
            isExact: best.isExact,
            field: best.field,
            recency: recency[entry.item.path] ?? .max,
            nameLength: entry.item.name.count
        )
    }

    /// Excluded files last. Then the query typed in full first, then the best score. Among equal scores, a match
    /// in the name, then a file opened lately, then the shorter name, then the path.
    private static func ranksHigher(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.file.isExcluded != rhs.file.isExcluded { return rhs.file.isExcluded }
        if lhs.isExact != rhs.isExact { return lhs.isExact }
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        if lhs.field != rhs.field { return lhs.field < rhs.field }
        if lhs.recency != rhs.recency { return lhs.recency < rhs.recency }
        if lhs.nameLength != rhs.nameLength { return lhs.nameLength < rhs.nameLength }
        return lhs.file.item.path.localizedStandardCompare(rhs.file.item.path) == .orderedAscending
    }

    /// Whether a file already goes by the name typed, or by the path when it names folders. Case doesn't count.
    private func isTaken(_ name: NewNoteName) -> Bool {
        takenNames.contains(LinkResolver.normalized(name.components.joined(separator: "/")))
    }
}
