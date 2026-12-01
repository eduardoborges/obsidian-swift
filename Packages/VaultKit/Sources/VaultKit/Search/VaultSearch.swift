import Foundation

/// What a search found, like Obsidian's search pane.
public struct SearchResults: Equatable, Sendable {
    /// Files the query matches by their name or path alone, notes and other files alike, by name.
    public let nameMatches: [SearchResult]
    /// Notes and canvases the query matches through their text, properties or tags, or only through what they
    /// lack, as `-work` does. Sorted by name.
    public let contentMatches: [SearchResult]

    public static let none = SearchResults(nameMatches: [], contentMatches: [])

    public var isEmpty: Bool {
        nameMatches.isEmpty && contentMatches.isEmpty
    }
}

/// A file the query matches, with the lines of its text where it matched.
public struct SearchResult: Identifiable, Hashable, Sendable {
    public let item: VaultItem
    /// In order, and for a canvas card by card. Only the first few are kept when many lines match.
    public let lines: [SearchLine]
    /// Every line that matched, including the ones `lines` leaves out.
    public let lineCount: Int
    /// Every match in the text.
    public let matchCount: Int

    public var id: String { item.path }
}

/// A line of a note, or of a canvas's text card, where the query matched.
public struct SearchLine: Identifiable, Hashable, Sendable {
    public struct ID: Hashable, Sendable {
        public let card: String?
        public let line: Int
    }

    /// The id of the canvas text card the line is in. `nil` in a note.
    public let card: String?
    /// Zero-based, in the note or the card.
    public let line: Int
    /// The line trimmed. A long line is cut around its first match, with `…` where text was left out.
    public let text: String
    /// Where the matches are in `text`.
    public let highlights: [Range<String.Index>]
    /// The line's first match in the note or the card, in UTF-16 units, the way `NSTextView` counts.
    public let range: NSRange

    public var id: ID { ID(card: card, line: line) }

    /// A line longer than this many characters shows only the part around its first match.
    static let maxLength = 160
    /// How much of the line comes before the first match when it is cut.
    private static let leadingContext = 40

    /// `content` is the line in `text`, and `matches` the ranges on it, sorted.
    init(card: String? = nil, line: Int, content: Range<String.Index>, matches: some Collection<Range<String.Index>>, in text: String) {
        self.card = card
        self.line = line
        let first = matches.first!
        range = NSRange(first, in: text)

        var start = content.lowerBound
        while start < content.upperBound, text[start].isWhitespace {
            start = text.index(after: start)
        }
        var end = content.upperBound
        while end > start, text[text.index(before: end)].isWhitespace {
            end = text.index(before: end)
        }
        if text[start..<end].count > Self.maxLength {
            let anchor = min(max(first.lowerBound, start), end)
            start = text.index(anchor, offsetBy: -Self.leadingContext, limitedBy: start) ?? start
            end = text.index(start, offsetBy: Self.maxLength, limitedBy: end) ?? end
        }
        let prefix = start > content.lowerBound && !text[content.lowerBound..<start].allSatisfy(\.isWhitespace) ? "…" : ""
        let suffix = end < content.upperBound && !text[end..<content.upperBound].allSatisfy(\.isWhitespace) ? "…" : ""
        let snippet = prefix + text[start..<end] + suffix
        self.text = snippet

        // The snippet holds the same bytes as the line from `start`, after the prefix.
        func index(_ position: String.Index) -> String.Index {
            snippet.utf8.index(snippet.startIndex, offsetBy: prefix.utf8.count + text.utf8.distance(from: start, to: position))
        }
        highlights = matches.compactMap { match in
            let lower = max(match.lowerBound, start)
            let upper = min(match.upperBound, end)
            guard lower < upper else { return nil }
            return index(lower)..<index(upper)
        }
    }
}

public enum VaultSearch {
    /// Lines kept for each file. A common word can match thousands.
    static let maxLinesPerFile = 30

    /// Searches every file in `entries`. Stops when the task is cancelled, as when the query changes.
    public static func run(_ query: SearchQuery, in entries: [String: VaultIndex.Entry]) throws(CancellationError) -> SearchResults {
        try run(query, in: entries.values.map(SearchDocument.init(entry:)))
    }

    static func run(_ query: SearchQuery, in documents: [SearchDocument]) throws(CancellationError) -> SearchResults {
        let patterns = SearchPatterns(query)
        var nameMatches: [SearchResult] = []
        var contentMatches: [SearchResult] = []
        for document in documents {
            guard !Task.isCancelled else { throw CancellationError() }
            guard let result = match(query, in: document, patterns: patterns) else { continue }
            if DocumentMatcher(document.nameOnly, patterns: patterns).matchesByName(query) {
                nameMatches.append(result)
            } else if document.item.kind == .note || document.item.kind == .canvas {
                contentMatches.append(result)
            }
            // Other files have no text, so only their name or path can bring them in.
        }
        // A regular expression stops partway when the search is cancelled, so the last file may be incomplete.
        guard !Task.isCancelled else { throw CancellationError() }
        return SearchResults(nameMatches: nameMatches.sorted(by: SearchResult.byName), contentMatches: contentMatches.sorted(by: SearchResult.byName))
    }

    /// What `query` finds in `document`, or `nil` when it doesn't match. As in Obsidian, a canvas matches when
    /// one of its text cards does on its own, or when its name does with no text at all.
    private static func match(_ query: SearchQuery, in document: SearchDocument, patterns: SearchPatterns) -> SearchResult? {
        guard document.item.kind == .canvas else {
            let matcher = DocumentMatcher(document, patterns: patterns)
            return matcher.matches(query) ? matcher.result(for: query, keepingLines: maxLinesPerFile) : nil
        }
        let cards = document.cards.map { DocumentMatcher($0, patterns: patterns) }.filter { $0.matches(query) }
        guard !cards.isEmpty || DocumentMatcher(document.nameOnly, patterns: patterns).matches(query) else { return nil }
        let results = cards.map { $0.result(for: query, keepingLines: maxLinesPerFile) }
        return SearchResult(
            item: document.item,
            lines: Array(results.flatMap(\.lines).prefix(maxLinesPerFile)),
            lineCount: results.reduce(0) { $0 + $1.lineCount },
            matchCount: results.reduce(0) { $0 + $1.matchCount }
        )
    }
}

extension VaultIndex {
    /// Searches every file the index holds, on the index's actor rather than the caller's.
    public func search(_ query: SearchQuery) throws(CancellationError) -> SearchResults {
        try VaultSearch.run(query, in: allEntries)
    }
}

extension SearchResult {
    /// By file name, the way the sidebar sorts them.
    static func byName(_ lhs: SearchResult, _ rhs: SearchResult) -> Bool {
        switch lhs.item.name.localizedStandardCompare(rhs.item.name) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs.item.path < rhs.item.path
        }
    }
}
