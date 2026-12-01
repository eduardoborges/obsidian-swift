import Foundation

/// A file as search sees it. A canvas is searched one text card at a time, as in Obsidian.
struct SearchDocument {
    let item: VaultItem
    /// Empty for files that aren't notes, and for a canvas, whose text is in `cards`.
    let text: String
    /// `text` in lowercase NFC, to rule a file out before the slower search that ignores case.
    let foldedText: String
    let properties: [String: BaseValue]
    /// As written, without `#`.
    let tags: [String]
    /// The id of the canvas text card this document holds. A plain word in the query looks only at the card's
    /// text, not at the canvas's name.
    let card: String?
    /// A canvas's text cards, in the order their matches show.
    let cards: [SearchDocument]

    init(entry: VaultIndex.Entry) {
        self.init(
            item: entry.item, text: entry.text, foldedText: entry.scan?.foldedText ?? LinkResolver.normalized(entry.text),
            properties: entry.record.properties, tags: entry.metadata?.tags ?? [],
            cards: entry.canvas.map { Self.cards(in: $0, of: entry.item) } ?? []
        )
    }

    /// A note or a canvas read from `text` instead of the index.
    init(item: VaultItem, text: String) {
        guard item.kind != .canvas else {
            self.init(item: item, text: "", foldedText: "", properties: [:], tags: [], cards: Self.cards(in: CanvasContents(text: text, of: item), of: item))
            return
        }
        let properties = BaseRecord.properties(in: text).values
        self.init(
            item: item, text: text, foldedText: LinkResolver.normalized(text), properties: properties,
            tags: NoteMetadata(text: text, properties: properties).tags
        )
    }

    private init(
        item: VaultItem, text: String, foldedText: String, properties: [String: BaseValue], tags: [String],
        card: String? = nil, cards: [SearchDocument] = []
    ) {
        self.item = item
        self.text = text
        self.foldedText = foldedText
        self.properties = properties
        self.tags = tags
        self.card = card
        self.cards = cards
    }

    private static func cards(in canvas: CanvasContents, of item: VaultItem) -> [SearchDocument] {
        canvas.textCards.map { card in
            SearchDocument(
                item: item, text: card.scan.text, foldedText: card.scan.foldedText, properties: card.properties,
                tags: card.tags, card: card.id
            )
        }
    }

    /// The same file without its text, properties or tags, to tell whether a query matches it by name.
    var nameOnly: SearchDocument {
        SearchDocument(item: item, text: "", foldedText: "", properties: [:], tags: [])
    }
}

/// The query's regular expressions, compiled once for a whole search. One that doesn't compile matches nothing.
struct SearchPatterns {
    private struct Key: Hashable {
        let pattern: String
        let matchesCase: Bool
    }

    private var regexes: [Key: NSRegularExpression] = [:]

    init(_ query: SearchQuery) {
        collect(query)
    }

    func regex(_ pattern: String, matchesCase: Bool) -> NSRegularExpression? {
        regexes[Key(pattern: pattern, matchesCase: matchesCase)]
    }

    private mutating func collect(_ query: SearchQuery) {
        switch query {
        case .term(let term):
            guard case .regex(let pattern) = term.pattern else { return }
            // `^` and `$` match at every line, so `/^- \[ \]/` finds open tasks anywhere in a note.
            var options: NSRegularExpression.Options = [.anchorsMatchLines]
            if !term.matchesCase {
                options.insert(.caseInsensitive)
            }
            regexes[Key(pattern: pattern, matchesCase: term.matchesCase)] = try? NSRegularExpression(pattern: pattern, options: options)
        case .and(let queries), .or(let queries):
            queries.forEach { collect($0) }
        case .not(let query), .within(_, let query):
            collect(query)
        case .property(_, let value):
            value.map { collect($0) }
        case .tag, .emptyValue, .compare:
            break
        }
    }
}

/// Matches queries against one document. It searches for each term once and keeps what it found.
final class DocumentMatcher {
    private let document: SearchDocument
    private let patterns: SearchPatterns
    private var termRanges: [SearchTerm: [Range<String.Index>]] = [:]
    private var inlineTags: [(name: String, range: Range<String.Index>)]?
    private lazy var map = SourceMap(text: document.text)
    private lazy var outline = SearchOutline(text: document.text, map: map)
    /// The values as the frontmatter writes them. YAML reads `"[[Note]]"` as a link to `Note`.
    private lazy var writtenProperties = Frontmatter.properties(in: document.text)

    init(_ document: SearchDocument, patterns: SearchPatterns) {
        self.document = document
        self.patterns = patterns
    }

    /// Whether `query` matches the file, or the part of its text in `scope`.
    func matches(_ query: SearchQuery, in scope: Range<String.Index>? = nil) -> Bool {
        switch query {
        case .term(let term):
            return matches(term, in: scope)
        case .and(let queries):
            return queries.allSatisfy { matches($0, in: scope) }
        case .or(let queries):
            return queries.contains { matches($0, in: scope) }
        case .not(let query):
            return !matches(query, in: scope)
        case .tag(let tag):
            guard let scope else { return document.tags.contains { Self.tag($0, isWithin: tag) } }
            return tagRanges(tag).contains { scope.encloses($0) }
        case .within(let unit, let query):
            // Most files can't match even as a whole, and finding their lines and blocks takes longer.
            if query.isMonotone, !matches(query, in: scope) { return false }
            return units(unit, in: scope).contains { matches(query, in: $0) }
        case .property(let key, let value):
            return property(key, matches: value)
        case .emptyValue, .compare:
            // These only mean something inside a property's value.
            return false
        }
    }

    /// Where `query` matched in a file it matches: the text each term found, and the lines or blocks that
    /// matched only by what they lack. What the query excludes has no place to show.
    func ranges(of query: SearchQuery, in scope: Range<String.Index>? = nil) -> [Range<String.Index>] {
        switch query {
        case .term(let term):
            guard term.field == .nameOrContent || term.field == .content else { return [] }
            return contentRanges(term).inside(scope)
        case .and(let queries):
            return queries.flatMap { ranges(of: $0, in: scope) }
        case .or(let queries):
            return queries.filter { matches($0, in: scope) }.flatMap { ranges(of: $0, in: scope) }
        case .not, .emptyValue, .compare:
            return []
        case .tag(let tag):
            let found = tagRanges(tag).inside(scope)
            guard found.isEmpty, scope == nil else { return found }
            // A tag listed in the frontmatter has no `#` to point at, so its property stands in.
            return propertyKeyRanges("tags") + propertyKeyRanges("tag")
        case .within(let unit, let query):
            return units(unit, in: scope).filter { matches(query, in: $0) }.flatMap { unit in
                let found = ranges(of: query, in: unit)
                return found.isEmpty ? [unit.lowerBound..<unit.lowerBound] : found
            }
        case .property(let key, _):
            return scope == nil ? propertyKeyRanges(key) : []
        }
    }

    /// Whether `query` matches the file through its name or path, and not only through what the file lacks:
    /// `-work` matches a note named Plan, but not by its name. Call it on the file's `nameOnly` document.
    func matchesByName(_ query: SearchQuery) -> Bool {
        matches(query) && hasNameMatch(in: query)
    }

    /// Whether a name or path term is among the parts of `query` that match. `query` has to match.
    private func hasNameMatch(in query: SearchQuery) -> Bool {
        switch query {
        case .term(let term): nameMatches(term)
        case .and(let queries): queries.contains { hasNameMatch(in: $0) }
        case .or(let queries): queries.contains { matches($0) && hasNameMatch(in: $0) }
        case .not, .tag, .within, .property, .emptyValue, .compare: false
        }
    }

    // MARK: Terms

    private func matches(_ term: SearchTerm, in scope: Range<String.Index>?) -> Bool {
        switch term.field {
        case .fileName, .path:
            nameMatches(term)
        case .nameOrContent where scope == nil && nameMatches(term):
            true
        case .nameOrContent, .content:
            !contentRanges(term).inside(scope).isEmpty
        }
    }

    /// Whether `term` is in the file's name or path. A `content:` term never is.
    private func nameMatches(_ term: SearchTerm) -> Bool {
        switch term.field {
        case .fileName: name(document.item.url.lastPathComponent, matches: term)
        case .path: name(document.item.path, matches: term)
        case .nameOrContent: document.card == nil && name(wordTarget, matches: term)
        case .content: false
        }
    }

    /// Where a plain word looks besides the text: a note's path without `.md`, as in Obsidian, a base's
    /// name, and any other file's whole file name, so `canvas` finds canvases.
    private var wordTarget: String {
        let item = document.item
        guard item.kind == .note else { return item.kind == .base ? item.name : item.url.lastPathComponent }
        return String(item.path.dropLast(item.url.lastPathComponent.count)) + item.name
    }

    private func name(_ name: String, matches term: SearchTerm) -> Bool {
        switch term.pattern {
        case .text(let needle):
            // Names ignore accents as well as case, so `diario` finds `Diário`.
            term.matchesCase ? name.contains(needle) : name.localizedStandardContains(needle)
        case .regex(let pattern):
            patterns.regex(pattern, matchesCase: term.matchesCase)?.findsText(in: name) ?? false
        }
    }

    /// Where `term` is in the text, in order.
    private func contentRanges(_ term: SearchTerm) -> [Range<String.Index>] {
        if let found = termRanges[term] { return found }
        let found = find(term)
        termRanges[term] = found
        return found
    }

    private func find(_ term: SearchTerm) -> [Range<String.Index>] {
        let text = document.text
        switch term.pattern {
        case .text(let needle):
            // A byte search in the folded text rules out most files before the slower search that ignores case.
            guard !needle.isEmpty, NoteScan.bytes(of: document.foldedText, contain: LinkResolver.normalized(needle)) else { return [] }
            var found: [Range<String.Index>] = []
            var start = text.startIndex
            while let range = text.range(of: needle, options: term.matchesCase ? [] : .caseInsensitive, range: start..<text.endIndex) {
                found.append(range)
                start = range.upperBound
            }
            return found
        case .regex(let pattern):
            guard let regex = patterns.regex(pattern, matchesCase: term.matchesCase) else { return [] }
            var found: [Range<String.Index>] = []
            // A pattern like `/(a+)+$/` can take seconds on one note, so it stops partway when the search is cancelled.
            regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
                if let match, match.range.length > 0, let range = Range(match.range, in: text) {
                    found.append(range)
                }
                if Task.isCancelled {
                    stop.pointee = true
                }
            }
            return found
        }
    }

    // MARK: Tags

    /// `idea/visual` is within `idea`, ignoring case, but not within `visual`.
    static func tag(_ name: String, isWithin query: String) -> Bool {
        let name = LinkResolver.normalized(name)
        let query = LinkResolver.normalized(query)
        return !query.isEmpty && (name == query || name.hasPrefix(query + "/"))
    }

    /// The `#tags` in the text that are within `tag`.
    private func tagRanges(_ tag: String) -> [Range<String.Index>] {
        if inlineTags == nil {
            inlineTags = InlineScanner.matches(in: document.text).compactMap { match in
                if case .tag(let name) = match.kind { (name, match.range) } else { nil }
            }
        }
        return inlineTags!.filter { Self.tag($0.name, isWithin: tag) }.map(\.range)
    }

    // MARK: Properties

    private func property(_ key: String, matches query: SearchQuery?) -> Bool {
        let key = LinkResolver.normalized(key)
        guard let value = document.properties.first(where: { LinkResolver.normalized($0.key) == key })?.value else { return false }
        guard let query else { return true }
        let written = writtenProperties.first { LinkResolver.normalized($0.key) == key }?.values ?? []
        return propertyValue(value, written: written, matches: query)
    }

    /// A list matches when one of its items does. A term can match an item as YAML reads it, like a link's
    /// target, or as `written` in the frontmatter, like `[[Note|alias]]`.
    private func propertyValue(_ value: BaseValue, written: [String], matches query: SearchQuery) -> Bool {
        switch query {
        case .and(let queries):
            queries.allSatisfy { propertyValue(value, written: written, matches: $0) }
        case .or(let queries):
            queries.contains { propertyValue(value, written: written, matches: $0) }
        case .not(let query):
            !propertyValue(value, written: written, matches: query)
        case .emptyValue:
            value == .null
        case .compare(let comparison, let operand):
            Self.items(of: value).contains { Self.compare($0, comparison, operand) }
        case .term(let term):
            Self.items(of: value).contains { text($0.text, matches: term) } || written.contains { text($0, matches: term) }
        case .tag, .within, .property:
            false
        }
    }

    private static func items(of value: BaseValue) -> [BaseValue] {
        if case .list(let items) = value { items } else { [value] }
    }

    private func text(_ text: String, matches term: SearchTerm) -> Bool {
        switch term.pattern {
        case .text(let needle):
            text.range(of: needle, options: term.matchesCase ? [] : .caseInsensitive) != nil
        case .regex(let pattern):
            patterns.regex(pattern, matchesCase: term.matchesCase)?.findsText(in: text) ?? false
        }
    }

    private static func compare(_ value: BaseValue, _ comparison: SearchComparison, _ operand: String) -> Bool {
        guard value != .null else { return false }
        let order: ComparisonResult
        if case .number(let number) = value, let bound = Double(operand) {
            order = number < bound ? .orderedAscending : number > bound ? .orderedDescending : .orderedSame
        } else {
            // A date reads as `2026-11-29`, which sorts the same way as text.
            order = value.text.compare(operand, options: [.numeric, .caseInsensitive])
        }
        return comparison == .lessThan ? order == .orderedAscending : order == .orderedDescending
    }

    /// Where `key` starts a line of the frontmatter, so the results can show the property's line.
    private func propertyKeyRanges(_ key: String) -> [Range<String.Index>] {
        let text = document.text
        guard let frontmatter = Frontmatter.find(in: text) else { return [] }
        return text[frontmatter.yamlRange].split(whereSeparator: \.isLineBreak).compactMap { line in
            guard let range = line.range(of: key, options: [.caseInsensitive, .anchored]),
                  line[range.upperBound...].drop(while: { $0 == " " }).first == ":" else { return nil }
            return range
        }
    }

    // MARK: Lines, blocks, sections and tasks

    private func units(_ unit: SearchUnit, in scope: Range<String.Index>?) -> [Range<String.Index>] {
        let units = switch unit {
        case .line: outline.lines
        case .block: outline.blocks
        case .section: outline.sections
        case .task: outline.tasks.map(\.range)
        case .openTask: outline.tasks.filter { !$0.isDone }.map(\.range)
        case .doneTask: outline.tasks.filter(\.isDone).map(\.range)
        }
        return units.inside(scope)
    }

    // MARK: Results

    /// The lines where `query` matched. Call it only for a file the query matches.
    func result(for query: SearchQuery, keepingLines maxLines: Int) -> SearchResult {
        let found = Self.merged(ranges(of: query))
        var lines: [SearchLine] = []
        var lineCount = 0
        var start = 0
        while start < found.count {
            let line = map.line(of: found[start].lowerBound)
            var end = start + 1
            while end < found.count, map.line(of: found[end].lowerBound) == line {
                end += 1
            }
            lineCount += 1
            if lines.count < maxLines {
                lines.append(SearchLine(
                    card: document.card, line: line, content: map.contentRange(ofLine: line), matches: found[start..<end], in: document.text
                ))
            }
            start = end
        }
        return SearchResult(item: document.item, lines: lines, lineCount: lineCount, matchCount: found.count)
    }

    /// Sorted, with overlapping ranges merged into one. An empty range, which marks a line, merges into a range it touches.
    private static func merged(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        var merged: [Range<String.Index>] = []
        for range in ranges.sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) }) {
            if let last = merged.last,
               range.lowerBound < last.upperBound || range.lowerBound == last.lowerBound
                || (range.isEmpty && range.lowerBound == last.upperBound) {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }
}

/// A note's lines, blocks, sections and tasks, found line by line. Parsing the Markdown of every note on
/// each keystroke would take seconds in a large vault.
struct SearchOutline {
    private(set) var lines: [Range<String.Index>]
    /// A paragraph, a list item, a heading, a code block, a table, a quote or the frontmatter.
    private(set) var blocks: [Range<String.Index>] = []
    /// From a heading to the next one. The first section holds what comes before the first heading.
    private(set) var sections: [Range<String.Index>] = []
    /// From the text after each task's box to the end of its list item, which can run over several lines.
    private(set) var tasks: [(range: Range<String.Index>, isDone: Bool)] = []

    init(text: String, map: SourceMap) {
        let lines = (0..<map.lineCount).map(map.contentRange(ofLine:))
        self.lines = lines
        func span(_ first: Int, _ last: Int) -> Range<String.Index> {
            lines[first].lowerBound..<lines[last].upperBound
        }

        let bodyStart = min(Frontmatter.find(in: text)?.lineCount ?? 0, lines.count)
        if bodyStart > 0 {
            blocks.append(span(0, bodyStart - 1))
        }
        var blockStart: Int?
        var sectionStart = 0
        var fence: Substring?
        var finishedBlocks: [Range<String.Index>] = []
        var tasks: [(range: Range<String.Index>, isDone: Bool)] = []
        // The task whose list item is the block being read.
        var blockTask: Int?
        func endBlock(before number: Int) {
            if let start = blockStart, start < number {
                finishedBlocks.append(span(start, number - 1))
                if let task = blockTask {
                    tasks[task].range = tasks[task].range.lowerBound..<lines[number - 1].upperBound
                }
            }
            blockStart = nil
            blockTask = nil
        }

        for number in bodyStart..<lines.count {
            let line = text[lines[number]].drop(while: { $0 == " " || $0 == "\t" })
            if let opening = fence {
                if line.hasPrefix(opening) {
                    fence = nil
                    endBlock(before: number + 1)
                }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                endBlock(before: number)
                blockStart = number
                fence = line.prefix(3)
            } else if line.isEmpty {
                endBlock(before: number)
            } else if Self.isHeading(line) {
                endBlock(before: number)
                finishedBlocks.append(lines[number])
                if number > sectionStart {
                    sections.append(span(sectionStart, number - 1))
                }
                sectionStart = number
            } else if let item = Self.listItemContent(line) {
                endBlock(before: number)
                blockStart = number
                if let task = Self.task(in: item) {
                    tasks.append((task.text.startIndex..<lines[number].upperBound, task.isDone))
                    blockTask = tasks.count - 1
                }
            } else if blockStart == nil {
                blockStart = number
            }
        }
        endBlock(before: lines.count)
        blocks += finishedBlocks
        self.tasks = tasks
        sections.append(span(sectionStart, lines.count - 1))
    }

    /// `# Title` through `###### Title`.
    private static func isHeading(_ line: Substring) -> Bool {
        let marks = line.prefix { $0 == "#" }.count
        guard (1...6).contains(marks) else { return false }
        return line.dropFirst(marks).first.map(\.isWhitespace) ?? true
    }

    /// What follows `- `, `* `, `+ `, `1. ` or `1) `, also inside a quote or callout.
    private static func listItemContent(_ line: Substring) -> Substring? {
        var line = line
        while line.first == ">" {
            line = line.dropFirst().drop(while: { $0 == " " || $0 == "\t" })
        }
        let marker: Substring
        if let first = line.first, "-*+".contains(first) {
            marker = line.prefix(1)
        } else {
            let digits = line.prefix(while: \.isASCIIDigit)
            guard (1...9).contains(digits.count), let delimiter = line.dropFirst(digits.count).first,
                  delimiter == "." || delimiter == ")" else { return nil }
            marker = line.prefix(digits.count + 1)
        }
        let rest = line.dropFirst(marker.count)
        guard rest.isEmpty || rest.first!.isWhitespace else { return nil }
        return rest.drop(while: \.isWhitespace)
    }

    /// `[ ] call` or `[x] call`: the text after the box, and whether the box holds anything.
    private static func task(in item: Substring) -> (text: Substring, isDone: Bool)? {
        let characters = Array(item.prefix(3))
        guard characters.count == 3, characters[0] == "[", characters[2] == "]" else { return nil }
        let rest = item.dropFirst(3)
        guard rest.isEmpty || rest.first!.isWhitespace else { return nil }
        return (rest.drop(while: \.isWhitespace), characters[1] != " ")
    }
}

extension Range where Bound == String.Index {
    func encloses(_ other: Range<String.Index>) -> Bool {
        lowerBound <= other.lowerBound && other.upperBound <= upperBound
    }
}

extension Array where Element == Range<String.Index> {
    /// The ranges that lie inside `scope`, or all of them without one.
    func inside(_ scope: Range<String.Index>?) -> [Range<String.Index>] {
        guard let scope else { return self }
        return filter { scope.encloses($0) }
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}

private extension NSRegularExpression {
    /// Whether the pattern matches at least one character of `text`. `/a*/` also matches the empty text
    /// between other letters, and an empty match has nothing to show, so the search ignores it. Like the match
    /// listing, a slow pattern stops partway when the search is cancelled.
    func findsText(in text: String) -> Bool {
        var found = false
        enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            if let match, match.range.length > 0 {
                found = true
                stop.pointee = true
            }
            if Task.isCancelled {
                stop.pointee = true
            }
        }
        return found
    }
}
