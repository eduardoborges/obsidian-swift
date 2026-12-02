import Foundation

/// How a piece of reading view's text matches the find bar's query.
public enum FindMark: Equatable, Sendable {
    case match
    /// The match Find Next and Find Previous reached last, which shows apart from the others.
    case current
}

/// A match in text that shows as it's written, like a code block's, in UTF-16 offsets.
public struct FindRange: Equatable, Sendable {
    public let range: NSRange
    public let mark: FindMark

    public init(range: NSRange, mark: FindMark) {
        self.range = range
        self.mark = mark
    }
}

/// Edit › Find in reading view, which searches the text the note shows rather than its Markdown, as Obsidian's
/// does: `**bold**` is found as `bold`, and a match can run across formatting but not from one block to the next.
/// Embedded notes are searched too, as they show, and the properties above the note before its text.
public enum ReadingFind {
    /// Where a match is, for scrolling to it and opening the folds that hide it.
    public struct Match: Equatable, Sendable {
        /// The top-level block that holds it, which a folded heading can hide. Nil in a property.
        public let block: Int?
        /// The lines of the list items and callouts whose fold hides it, outermost first.
        public let folds: [Int]
    }

    /// What an embed of a note shows: the title in its header and the blocks of the part it embeds.
    public struct EmbeddedNote: Sendable {
        public let path: String
        public let subpath: LinkSubpath?
        public let title: String
        public let blocks: [Block]

        public init(path: String, subpath: LinkSubpath?, title: String, blocks: [Block]) {
            self.path = path
            self.subpath = subpath
            self.title = title
            self.blocks = blocks
        }
    }

    /// The note an embed in the note at `notePath` shows, or nil for an embed of anything else.
    public typealias EmbeddedNotes = (_ embed: Embed, _ notePath: String) -> EmbeddedNote?

    /// A property as the properties panel shows it: its name, and the text of its value, one per item of a list.
    public struct ShownProperty: Equatable, Sendable {
        public let key: String
        public let texts: [String]

        public init(key: String, texts: [String]) {
            self.key = key
            self.texts = texts
        }
    }

    /// The blocks and properties with the matches marked, and the matches in the order the note shows them.
    public struct Marked: Equatable, Sendable {
        public let blocks: [Block]
        /// The matches in each text of a property, by the property's name, for the properties that have any.
        public let properties: [String: [[FindRange]]]
        public let matches: [Match]
    }

    /// `blocks` with every match of `query` marked, the one at `current` as the current match, and the matches in
    /// the order the note shows them. Code blocks in `renderedLanguages` show as something else, like a base's table,
    /// so their code isn't searched. The notes `embeddedNotes` gives for the note at `notePath` are searched where
    /// they're embedded, except one that already shows around its embed or sits too deep, which doesn't show.
    /// `properties` come first, as they show above the note.
    public static func mark(
        _ blocks: [Block], query: String, current: Int?, renderedLanguages: Set<String> = [],
        notePath: String = "", embeddedNotes: EmbeddedNotes? = nil, properties: [ShownProperty] = []
    ) -> Marked {
        guard !query.isEmpty else { return Marked(blocks: blocks, properties: [:], matches: []) }
        var marker = Marker(query: query, current: current, renderedLanguages: renderedLanguages, notePath: notePath, embeddedNotes: embeddedNotes)
        var markedProperties: [String: [[FindRange]]] = [:]
        for property in properties {
            let ranges = property.texts.map { marker.found(in: $0) }
            if ranges.contains(where: { !$0.isEmpty }) {
                markedProperties[property.key] = ranges
            }
        }
        let marked = blocks.enumerated().map { index, block in
            marker.block = index
            return marker.mark(block)
        }
        return Marked(blocks: marked, properties: markedProperties, matches: marker.matches)
    }

    /// Where `query` shows in `text`, ignoring case, without overlaps. As in Obsidian, which lowercases both and
    /// compares them as written, `strasse` doesn't find `Straße` and `é` doesn't find an `e` with a combining accent.
    public static func ranges(of query: String, in text: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let text = text as NSString
        let lowercasedQuery = Array(query.lowercased().utf16)
        var found: [NSRange] = []
        var start = 0
        while start < text.length {
            let range = text.range(of: query, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
            guard range.location != NSNotFound, range.length > 0 else { break }
            // Foundation's case folding also matches `ß` to `ss` and the two ways to write an accent.
            if text.substring(with: range).lowercased().utf16.elementsEqual(lowercasedQuery) {
                found.append(range)
                start = NSMaxRange(range)
            } else {
                start = NSMaxRange(text.rangeOfComposedCharacterSequence(at: range.location))
            }
        }
        return found
    }

    /// The text a run shows. An embed shows a picture or a file, and a formula is drawn, so neither has text to find.
    static func shownText(of run: InlineRun) -> String {
        switch run.kind {
        case .embed, .math: ""
        default: run.text
        }
    }
}

extension [InlineRun] {
    /// Whether any run is a match of the find bar's query.
    public var hasFindMarks: Bool {
        contains { $0.findMark != nil }
    }
}

extension [Block] {
    /// Whether the find bar's current match is in these blocks, at any depth.
    public var holdsCurrentFindMatch: Bool {
        contains { $0.holdsCurrentFindMatch }
    }
}

extension Block {
    var holdsCurrentFindMatch: Bool {
        func holds(_ runs: [InlineRun]) -> Bool {
            runs.contains { $0.findMark == .current }
        }
        switch self {
        case .heading(_, let runs), .paragraph(let runs): return holds(runs)
        case .list(let list): return list.items.contains { $0.blocks.holdsCurrentFindMatch }
        case .quote(let blocks): return blocks.holdsCurrentFindMatch
        case .callout(let callout): return holds(callout.title) || callout.blocks.holdsCurrentFindMatch
        case .table(let table): return (table.header + table.rows.flatMap { $0 }).contains(where: holds)
        case .anchored(_, let block): return block.holdsCurrentFindMatch
        case .footnotes(let footnotes): return footnotes.contains { $0.blocks.holdsCurrentFindMatch }
        case .details(let summary, let blocks, _): return holds(summary) || blocks.holdsCurrentFindMatch
        case .found(_, let ranges): return ranges.contains { $0.mark == .current }
        case .foundInEmbed(_, let title, let blocks): return title.contains { $0.mark == .current } || blocks.holdsCurrentFindMatch
        case .embed, .code, .rule, .html, .math: return false
        }
    }
}

/// Walks the blocks in the order reading view shows them, counting matches as it marks them.
private struct Marker {
    let query: String
    let current: Int?
    let renderedLanguages: Set<String>
    let embeddedNotes: ReadingFind.EmbeddedNotes?
    var matches: [ReadingFind.Match] = []
    /// The top-level block being marked, or nil for the properties.
    var block: Int?
    private var folds: [Int] = []
    /// The note whose blocks are being marked, and the notes embedded around them.
    private var notePath: String
    private var chain: EmbedChain
    /// An embedded note's lines aren't the open note's, so nothing in it folds.
    private var isInEmbed = false

    init(query: String, current: Int?, renderedLanguages: Set<String>, notePath: String, embeddedNotes: ReadingFind.EmbeddedNotes?) {
        self.query = query
        self.current = current
        self.renderedLanguages = renderedLanguages
        self.notePath = notePath
        self.embeddedNotes = embeddedNotes
        chain = EmbedChain(root: notePath)
    }

    mutating func mark(_ block: Block) -> Block {
        switch block {
        case .heading(let level, let runs):
            return .heading(level: level, runs: mark(runs))
        case .paragraph(let runs):
            return .paragraph(mark(runs))
        case .list(let list):
            let items = list.items.map { item in
                // A folded item still shows its first block.
                let blocks = item.blocks.enumerated().map { index, child in
                    folded(under: index == 0 ? nil : item.line) { $0.mark(child) }
                }
                return ListBlock.Item(isDone: item.isDone, blocks: blocks, blockID: item.blockID, line: item.line)
            }
            return .list(ListBlock(isOrdered: list.isOrdered, start: list.start, items: items))
        case .quote(let blocks):
            return .quote(blocks.map { mark($0) })
        case .callout(var callout):
            // A callout with no title shows its type in its place, which can match too.
            let title = mark(callout.title.isEmpty ? [InlineRun(text: callout.kind.capitalized)] : callout.title)
            if !callout.title.isEmpty || title.hasFindMarks {
                callout = Callout(kind: callout.kind, title: title, blocks: callout.blocks, fold: callout.fold, line: callout.line)
            }
            // Only a callout with `+` or `-` after its type folds.
            let body = callout.blocks
            callout.blocks = folded(under: callout.fold == nil ? nil : callout.line) { marker in
                body.map { marker.mark($0) }
            }
            return .callout(callout)
        case .code(let language, let code):
            if let language, renderedLanguages.contains(language) { return block }
            return found(in: code, block)
        case .html(let html):
            return found(in: html, block)
        case .table(let table):
            let header = table.header.map { mark($0) }
            let rows = table.rows.map { row in row.map { mark($0) } }
            return .table(TableBlock(alignments: table.alignments, header: header, rows: rows))
        case .anchored(let id, let block):
            return .anchored(id: id, block: mark(block))
        case .footnotes(let footnotes):
            return .footnotes(footnotes.map { footnote in
                Footnote(number: footnote.number, label: footnote.label, blocks: footnote.blocks.map { mark($0) },
                         referenceBlock: footnote.referenceBlock)
            })
        case .details(let summary, let blocks, let isOpen):
            return .details(summary: mark(summary), blocks: blocks.map { mark($0) }, isOpen: isOpen)
        case .embed(let embed):
            return found(in: embed, block)
        case .rule, .math, .found, .foundInEmbed:
            return block
        }
    }

    /// The embed with the matches in the note it shows, or as it was when it shows no note or nothing matches there.
    private mutating func found(in embed: Embed, _ block: Block) -> Block {
        guard let note = embeddedNotes?(embed, notePath), case .show(let inner) = chain.entering(note.path, subpath: note.subpath) else {
            return block
        }
        let outer = (notePath, chain, isInEmbed)
        (notePath, chain, isInEmbed) = (note.path, inner, true)
        defer { (notePath, chain, isInEmbed) = outer }
        let before = matches.count
        let title = found(in: note.title)
        let blocks = note.blocks.map { mark($0) }
        guard matches.count > before else { return block }
        return .foundInEmbed(embed, title: title, blocks: blocks)
    }

    /// The runs, split where a match starts or ends, with each piece of a match marked.
    private mutating func mark(_ runs: [InlineRun]) -> [InlineRun] {
        let ranges = ReadingFind.ranges(of: query, in: runs.map(ReadingFind.shownText).joined())
        guard !ranges.isEmpty else { return runs }
        let marks = ranges.map { _ in record() }
        var marked: [InlineRun] = []
        var offset = 0
        for run in runs {
            let text = ReadingFind.shownText(of: run) as NSString
            let end = offset + text.length
            var start = offset
            guard text.length > 0 else {
                marked.append(run)
                continue
            }
            func append(upTo position: Int, _ mark: FindMark?) {
                guard position > start else { return }
                var piece = run
                piece.text = text.substring(with: NSRange(location: start - offset, length: position - start))
                piece.findMark = mark
                marked.append(piece)
                start = position
            }
            for (range, mark) in zip(ranges, marks) where range.location < end && NSMaxRange(range) > offset {
                append(upTo: max(range.location, offset), nil)
                append(upTo: min(NSMaxRange(range), end), mark)
            }
            append(upTo: end, nil)
            offset = end
        }
        return marked
    }

    /// The block, or the block wrapped with its matches when its text has any.
    private mutating func found(in text: String, _ block: Block) -> Block {
        let ranges = found(in: text)
        return ranges.isEmpty ? block : .found(block, ranges: ranges)
    }

    /// The matches in text that shows as it's written, counted.
    mutating func found(in text: String) -> [FindRange] {
        ReadingFind.ranges(of: query, in: text).map { FindRange(range: $0, mark: record()) }
    }

    /// Counts a match and tells whether it's the current one.
    private mutating func record() -> FindMark {
        let mark: FindMark = matches.count == current ? .current : .match
        matches.append(ReadingFind.Match(block: block, folds: folds))
        return mark
    }

    /// Marks what a fold on `line` hides, so a match there knows to open it.
    private mutating func folded<Result>(under line: Int?, _ body: (inout Marker) -> Result) -> Result {
        guard let line, !isInEmbed else { return body(&self) }
        folds.append(line)
        defer { folds.removeLast() }
        return body(&self)
    }
}
